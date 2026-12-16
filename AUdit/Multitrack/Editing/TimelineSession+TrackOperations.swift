import Foundation

extension TimelineSession {
    private var singleTrack: TimelineTrack? { selectedTracks.count == 1 ? selectedTrack : nil }

    var canCombineSelectedTracks: Bool {
        editingAvailable && selectedTracks.count > 1 && project.routesContained(in: selectedTracks) &&
        !project.tracks.contains { selectedTracks.contains($0.id) && $0.locked } &&
        project.audibleTracks.contains { selectedTracks.contains($0.id) && !$0.regions.isEmpty }
    }

    var canRestoreCombinedTracks: Bool {
        editingAvailable && singleTrack?.locked == false && singleTrack?.combinedSources?.isEmpty == false &&
        project.busIDs.isDisjoint(with: selectedTracks)
    }

    var canSplitSelectedTrack: Bool {
        guard editingAvailable, let track = singleTrack else { return false }
        return !track.locked && !project.busIDs.contains(track.id) && !track.regions.isEmpty && project.format(of: track) == .stereo
    }

    func canConvertSelectedTrack(to format: TrackFormat) -> Bool {
        guard editingAvailable, let track = singleTrack else { return false }
        return !track.locked && project.format(of: track) != format
    }

    var canMoveSelectionToNewTrack: Bool {
        guard editingAvailable, passageChannel == .both, !selection.isEmpty, let track = singleTrack, !track.locked else { return false }
        // A region touching a bracket contributes no samples to the half-open selection. Require a
        // true overlap.
        return track.regions.contains { $0.start < selection.upperBound && $0.end > selection.lowerBound }
    }

    var canExportSelectedTracks: Bool {
        guard !busy, !captureStarting, !recording, !checkingInputs, documentAllowsEdits() else { return false }
        return ExportSource.timeline(project, selectedTracks).canChooseRange(in: .stems)
    }

    func addTrack(format: TrackFormat) {
        guard editingAvailable else { return }
        var next = project
        let track = freshTrack(TimelineTrack(name: "", folderID: singleTrack?.folderID, format: format),
                               index: next.tracks.count, group: singleTrack?.editGroup, automaticName: true)
        next.tracks.append(track)
        installTrackEdit(next, selecting: [track.id], action: "Add Track")
    }

    @discardableResult private func installTrackEdit(_ next: TimelineProject, selecting ids: Set<UUID>, action: String) -> Bool {
        guard commit(next, action: action) else { return false }
        selectedTracks = ids
        selectedRegion = nil
        requestTrackFocus(next.tracks.first { ids.contains($0.id) }?.id)
        return true
    }

    /// Use one cancellation boundary for the operation in the document and
    /// in Activity. A render reports success only after the caller has
    /// installed its result or published the final files.
    func runTimelineJob(_ title: String, kind: DocumentActivity.Kind = .render, destination: URL? = nil,
                        retry: (() -> Bool)? = nil, retryFromSound: (() -> Bool)? = nil,
                        _ work: @escaping @MainActor (DocumentActivity) async throws -> [URL]) {
        guard !busy else { return }
        busy = true
        let row = ActivityLedger.shared.begin(kind, title, document: analysisDocument, destination: destination) { [weak self] in
            self?.operation?.cancel()
        }
        operation = WorkingFolders.task(in: defaults) { [weak self] in
            defer {
                self?.busy = false
                self?.operation = nil
                // Only a split started from a waveform owns this return.
                // A concurrent panel or unrelated export cannot dismiss it.
                if retryFromSound != nil { self?.finishTrackPresentation?() }
            }
            do {
                try Task.checkCancellation()
                let files = try await work(row)
                row.finish(.completed, files.isEmpty ? "Finished." : "Saved.", outputs: files)
            } catch {
                let help = kind == .export ? "Check the destination, then export from the project again." :
                    "Check the project media and selected tracks before trying again."
                row.failed(error, recovery: help, retry: retryFromSound ?? retry)
                if row.state == .failed { self?.errorMessage = row.message + " " + row.recovery }
            }
        }
    }

    private func renderTrackEdit(_ name: String, needsPlugins: Bool, createsTracks: Bool = false,
                                 retryFromSound: (() -> Bool)? = nil,
                                 edit: @escaping @Sendable (TimelineProject, Set<PluginDescriptor>) async throws -> (TimelineProject, Set<UUID>)) {
        if needsPlugins { checkPlugins(force: true) }
        let availability = needsPlugins ? pluginCheck : nil
        let snapshot = project
        let token = revision, target = selectedTracks
        runTimelineJob(name, retry: { [weak self] in
            guard let self, editingAvailable, revision == token, selectedTracks == target else { return false }
            renderTrackEdit(name, needsPlugins: needsPlugins, createsTracks: createsTracks, edit: edit)
            return busy
        }, retryFromSound: retryFromSound) { [weak self] row in
            if availability != nil { row.update("Checking plug-ins") }
            let missing = try await availability?.value ?? []
            try Task.checkCancellation()
            row.update("Rendering tracks")
            let (next, ids) = try await edit(snapshot, missing)
            try Task.checkCancellation()
            guard let self, self.revision == token else { throw CancellationError() }
            var updated = next
            if createsTracks {
                for index in updated.tracks.indices where ids.contains(updated.tracks[index].id) {
                    RecordingPreferences.applyDefault(to: &updated.tracks[index], defaults: defaults)
                }
            }
            guard installTrackEdit(updated, selecting: ids, action: name) else { throw CancellationError() }
            return []
        }
    }

    func combineSelectedTracks() {
        guard canCombineSelectedTracks else { return }
        let ids = selectedTracks
        renderTrackEdit("Combine Tracks", needsPlugins: true, createsTracks: true) { snapshot, missing in
            let (project, id) = try await snapshot.combining(ids, unavailable: missing)
            return (project, [id])
        }
    }

    func splitSelectedTrack(into format: TrackFormat) {
        guard canSplitSelectedTrack, let id = singleTrack?.id else { return }
        let retry = (analysisDocument as? SoundDocument)?.retryInitialSplit(in: self, into: format)
        renderTrackEdit("Split Stereo Track", needsPlugins: true, createsTracks: true, retryFromSound: retry) { snapshot, missing in
            try await snapshot.splitting(id, into: format, unavailable: missing)
        }
    }

    func convertSelectedTrack(to format: TrackFormat) {
        guard canConvertSelectedTrack(to: format), let id = singleTrack?.id else { return }
        renderTrackEdit("Convert Track", needsPlugins: false) { snapshot, _ in
            let converted = try await snapshot.convertTrack(id, to: format)
            return (converted, [id])
        }
    }

    func restoreCombinedTracks() {
        guard canRestoreCombinedTracks, let id = singleTrack?.id else { return }
        do {
            let (next, ids) = try project.restoringSources(of: id)
            installTrackEdit(next, selecting: ids, action: "Restore Source Tracks")
        } catch { errorMessage = error.localizedDescription }
    }

    func moveSelectionToNewTrack(closeGap: Bool) {
        guard canMoveSelectionToNewTrack, let id = singleTrack?.id else { return }
        do {
            let (moved, destination) = try project.movingPassage(selection, from: id, closeGap: closeGap)
            var next = moved
            if let index = next.tracks.firstIndex(where: { $0.id == destination }) {
                RecordingPreferences.applyDefault(to: &next.tracks[index], defaults: defaults)
            }
            installTrackEdit(next, selecting: [destination], action: "Move Selection to New Track")
        } catch { errorMessage = error.localizedDescription }
    }

    func exportSelectedTrack(to url: URL, codec: AudioEncoding) {
        guard canExportSelectedTracks, let track = singleTrack else { return }
        exportTracks([track.id], url: url, directory: false, codec: codec)
    }

    func exportSelectedTracks(in directory: URL, codec: AudioEncoding) {
        guard canExportSelectedTracks else { return }
        exportTracks(selectedTracks, url: directory, directory: true, codec: codec)
    }

    private func exportTracks(_ ids: Set<UUID>, url: URL, directory: Bool, codec: AudioEncoding) {
        checkPlugins(force: true)
        let availability = pluginCheck
        let snapshot = project
        runTimelineJob("Export Selected Tracks", kind: .export, destination: url) { row in
            row.update("Checking plug-ins")
            let missing = try await availability?.value ?? []
            try Task.checkCancellation()
            return try await TimelineMixer.exportTracks(ids, in: snapshot, destination: url, directory: directory,
                                                        codec: codec, unavailable: missing) { label, done, total in
                row.update(label, completed: done, total: total)
            }
        }
    }
}
