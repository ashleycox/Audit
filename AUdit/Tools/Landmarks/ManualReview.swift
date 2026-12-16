import Foundation

extension EditorCommand {
    var stagesMarkedAudio: Bool {
        switch self {
        case .stageMarkedCut, .stageMarkedGain, .stageNamedCuts, .stageNamedGain: true
        default: false
        }
    }
}

extension AnalysisSource {
    /// Manual edits use the editor's selection, even if Analysis is currently
    /// scoped to a different microphone or a previous finding.
    func manualEdits(_ command: EditorCommand, gain: Double) -> [StagedEdit] {
        guard ready, let revision, command.stagesMarkedAudio else { return [] }
        let named = command == .stageNamedCuts || command == .stageNamedGain
        let cut = command == .stageMarkedCut || command == .stageNamedCuts
        let ranges: [TimelineNamedRange]
        if named {
            ranges = timeline?.project.namedRanges ?? waveform?.clip.namedRanges ?? []
        } else {
            guard let marked = TimelineNamedRange(name: "Marked audio", frames: selection) else { return [] }
            ranges = [marked]
        }
        let tracks = timeline?.selectedTracks ?? []
        let selected = timeline?.project.tracks.filter { tracks.contains($0.id) } ?? []
        let channels = waveform?.selectedChannels ?? []
        let target: String
        if let timeline {
            guard !selected.isEmpty, !selected.contains(where: \.locked) else { return [] }
            let omitted = timeline.project.tracks.filter { !tracks.contains($0.id) }
            target = selected.map(\.name).joined(separator: ", ") +
                (omitted.isEmpty ? "" : " · Unchanged " + omitted.map(\.name).joined(separator: ", "))
        } else {
            guard !channels.isEmpty else { return [] }
            target = "Channels " + channels.map { String($0 + 1) }.joined(separator: ", ")
        }
        guard ranges.allSatisfy({ $0.frames.upperBound <= duration && (!cut || $0.frames.count < duration) }) else { return [] }
        return ranges.map { range in
            StagedEdit(findingID: range.id, title: range.name, revision: revision,
                       range: range.frames, track: selected.first?.id, target: target, channels: channels,
                       clip: nil, action: cut ? .cut : .gain(gain), linkedTracks: tracks, originalRange: range.frames)
        }
    }
}

extension AnalysisWorkspace {
    func collectMarkedAudio(_ command: EditorCommand) {
        guard !busy else { return }
        let additions = source.manualEdits(command, gain: stagedEdits.gainDB)
        guard !additions.isEmpty else { return }
        stagedEdits.entries += additions
        stagedEdits.selectedID = additions.first?.id
        let count = stagedEdits.entries.count
        status = "Staged " + String(additions.count) + ". " + String(count) + " in review. " + additions[0].target
        saveReview()
        (source.waveform?.speech ?? source.timeline?.speech)?.speak(status)
    }
}

extension TimelineProject {
    /// Split spans retain source handles, inherited fade slopes and the original
    /// media. Gain edits never bake a new copy of the recording into the package.
    mutating func adjustGain(_ level: Double, in range: Range<Int>, tracks selected: Set<UUID>) throws {
        guard TimelineRegion.gainRange.contains(level) else { throw AudioEditError.invalidParameter }
        for index in tracks.indices where selected.contains(tracks[index].id) {
            var output = [TimelineRegion]()
            for region in tracks[index].regions {
                guard var middle = region.intersecting(range) else { output.append(region); continue }
                let sum = middle.gainDB + level
                guard TimelineRegion.gainRange.contains(sum) else {
                    throw TimelineFailure.invalid("The combined gain exceeds the clip gain range on " + tracks[index].name + ".")
                }
                if let before = region.intersecting(0..<range.lowerBound) {
                    output.append(before)
                    middle.id = UUID()
                }
                middle.gainDB = sum
                output.append(middle)
                if region.end > range.upperBound, var after = region.intersecting(range.upperBound..<region.end) {
                    after.id = UUID()
                    output.append(after)
                }
            }
            tracks[index].regions = output
        }
    }
}

extension StagedEdit {
    /// Keep the first bracket positions so a roll or nudge can always be reset.
    mutating func nudge(start: Bool, by delta: Int, limit: Int) -> Bool {
        guard adjustable, delta != 0 else { return false }
        let (value, overflow) = (start ? range.lowerBound : range.upperBound).addingReportingOverflow(delta)
        guard !overflow, value >= 0, value <= limit,
              start ? value < range.upperBound : value > range.lowerBound else { return false }
        if originalRange == nil { originalRange = range }
        range = start ? value..<range.upperBound : range.lowerBound..<value
        return true
    }
}

extension StagedEditRender {
    /// Translate a source join through preceding ripples on its own microphone.
    /// A cut on an independent bed must not move a dialogue audition.
    static func joinFrame(_ edit: StagedEdit, among entries: [StagedEdit]) -> Int {
        let removed = entries.lazy.filter { earlier in
            guard earlier.shiftsAudio, earlier.range.upperBound <= edit.range.lowerBound else { return false }
            if let track = edit.track { return earlier.tracks.contains(track) }
            return !Set(earlier.channels).isDisjoint(with: edit.channels)
        }.reduce(0) { $0 + $1.range.count }
        return max(0, edit.range.lowerBound - removed)
    }

    /// Listen to the edited inputs through their complete output routes.
    /// The bus itself may have its own clips or receive unrelated tracks.
    /// Use the same isolated returns as a stem, keeping silent handles when
    /// a marked passage extends beyond one of the microphone recordings.
    private static func isolatedPassage(_ source: EditComparison.Candidate, edit: StagedEdit,
                                        unavailable: Set<PluginDescriptor>) async throws -> AudioClip {
        switch source {
        case .waveform(let clip):
            let selected = Set(edit.channels)
            let width = clip.channelCount
            let interval = clip.sliced(edit.range)
            if selected.count == width { return interval }
            return try interval.processing { values, _ in
                for index in values.indices where !selected.contains(index % width) { values[index] = 0 }
            }
        case .project(var project):
            let targets = edit.tracks
            project.tracks = project.routedTracks(targets, honourAudibility: false)
            guard !project.tracks.isEmpty else { throw AudioEditError.invalidRange }
            for i in project.tracks.indices where targets.contains(project.tracks[i].id) {
                project.tracks[i].muted = false
                project.tracks[i].solo = false
            }
            project.tracks[0].retainedEnd = max(project.tracks[0].retainedEnd, edit.range.upperBound)
            return try await audition(.project(project), range: edit.range, unavailable: unavailable)
        }
    }

    /// Render only the short windows around the joins. Long silences between
    /// decisions never enter the playback queue or a temporary mix file.
    @concurrent static func sequence(original: EditComparison.Candidate, proposed: EditComparison.Candidate,
                                     edits: [StagedEdit], removed: Bool, padding: Int,
                                     unavailable: Set<PluginDescriptor>) async throws -> AudioClip {
        let edits = edits.filter(\.included)
        var clips = [AudioClip]()
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            try Task.checkCancellation()
            let join = min(proposed.duration, joinFrame(edit, among: edits))
            if removed {
                let before = try await isolatedPassage(original, edit: edit, unavailable: unavailable)
                if edit.shiftsAudio {
                    clips.append(before)
                } else {
                    // Compare on the original clock. A previous cut may
                    // shift one microphone without moving another. Mixing
                    // the full programme at shifted times leaks independent
                    // tracks into the difference and can hide the repair.
                    let single = edits.count == 1 ? proposed : try await build(original, applying: [edit])
                    let after = try await isolatedPassage(single, edit: edit, unavailable: unavailable)
                    clips.append(try SpatialAudioMix.difference(original: before, mixed: after))
                }
            } else {
                let lower = join - min(padding, join)
                let end = join + (edit.shiftsAudio ? 0 : min(edit.range.count, proposed.duration - join))
                let upper = end + min(padding, proposed.duration - end)
                guard lower < upper else { continue }
                clips.append(try await audition(proposed, range: lower..<upper, unavailable: unavailable))
            }
        }
        guard let first = clips.first else { throw AudioEditError.invalidRange }
        return try AudioClip.joining(clips, sampleRate: first.sampleRate, channels: first.channelCount)
    }
}

extension AnalysisWorkspace {
    /// Restore once per revision. A missing donor or unresolved media must
    /// never be silently discarded by a partial re-save of the remaining rows.
    func restoreReview() {
        guard let timeline = source.timeline, stagedEdits.loadedRevision != timeline.revision else { return }
        stagedEdits.loadedRevision = timeline.revision
        stagedEdits.failedRevision = nil
        guard let review = timeline.project.review else {
            stagedEdits.entries = []
            stagedEdits.selectedID = nil
            return
        }
        do {
            let entries = try review.resolved(in: timeline.project, revision: timeline.revision)
            stagedEdits.entries = entries
            stagedEdits.selectedID = review.selected ?? entries.first?.id
            stagedEdits.receipts = []
        } catch {
            stagedEdits.entries = []
            stagedEdits.selectedID = nil
            stagedEdits.failedRevision = timeline.revision
            status = "Unable to restore the edit list. Check the project media. " + error.localizedDescription
        }
    }

    func saveReview() {
        guard let timeline = source.timeline,
              stagedEdits.failedRevision != timeline.revision,
              stagedEdits.entries.allSatisfy({ $0.revision == timeline.revision }) else { return }
        do {
            let review = stagedEdits.entries.isEmpty ? nil :
                try ProjectEditReview(stagedEdits.entries, selected: stagedEdits.selectedID)
            timeline.storeReview(review, versions: timeline.project.reviewVersions)
        } catch {
            status = "Unable to save the edit list. " + error.localizedDescription
        }
    }

    func checkpoint(_ title: String) {
        guard let timeline = source.timeline, timeline.canManageVersions, !busy else { return }
        let project = timeline.project
        let version = ProjectEditReview.Version(title, project: project, named: true)
        timeline.storeReview(project.review, versions: project.reviewVersions + [version])
    }

    func restoreVersion(_ id: UUID) throws {
        guard let timeline = source.timeline, timeline.canManageVersions, !busy,
              let version = timeline.project.reviewVersions.first(where: { $0.id == id }) else {
            throw AudioEditError.invalidRange
        }
        var project = try version.restored(in: timeline.project)
        // Retain the current mix as a return point even after closing the document.
        project.reviewVersions.append(.init("Before restoring " + version.name, project: timeline.project))
        project.review?.id = UUID()
        guard timeline.commit(project, action: "Restore " + version.name) else {
            throw TimelineFailure.invalid(timeline.errorMessage ?? "The project version could not be restored.")
        }
        synchronize()
    }
}

extension AnalysisWorkspace {
    /// Move the review with its document into the single-track presentation.
    /// Keep the existing waveform undo stack and let the document's normal
    /// undo handling return to the waveform on undo of this transition.
    var canKeepEditable: Bool {
        guard let editor = source.waveform, source.ready, !busy, !stagedEdits.entries.isEmpty,
              editor.clip.channelCount <= 2, !StereoDownmix.needsStereoRemap(editor.clip) else { return false }
        return stagedEdits.entries.allSatisfy {
            $0.revision == source.revision && (!$0.adjustable || Set($0.channels) == Set(0..<editor.clip.channelCount))
        }
    }

    func keepEditable() throws {
        guard canKeepEditable, let document = source.document as? SoundDocument,
              let timeline = document.presentTimeline(), let track = timeline.project.tracks.first else {
            throw ToolFailure.problem("Stage cuts and gains on every channel of a mono or stereo waveform.")
        }
        var project = timeline.project
        let rows = stagedEdits.entries.map { entry in
            StagedEdit(id: entry.id, findingID: entry.findingID, title: entry.title, revision: timeline.revision,
                       range: entry.range, track: track.id, target: track.name, channels: entry.channels,
                       clip: nil, action: entry.action, linkedTracks: [track.id], originalRange: entry.originalRange,
                       donor: entry.donor, crossfade: entry.crossfade, included: entry.included)
        }
        do {
            project.review = try ProjectEditReview(rows, selected: stagedEdits.selectedID)
            _ = try project.review?.resolved(in: project, revision: timeline.revision)
            guard timeline.commit(project, action: "Keep Edits Editable") else { throw AudioEditError.invalidRange }
            synchronize()
        } catch {
            timeline.finishTrackPresentation?()
            throw error
        }
    }

    func reopenEdits() throws {
        guard let timeline = source.timeline, timeline.editingAvailable, !busy else { throw AudioEditError.invalidRange }
        let draft = try timeline.project.reopeningEdits()
        guard timeline.commit(draft, action: "Reopen Applied Edits") else { throw AudioEditError.invalidRange }
        synchronize()
    }
}

extension StagedEdit {
    mutating func move(_ command: ReviewNudge, limit: Int) -> Bool {
        if !command.rolls { return nudge(start: command.start, by: command.delta, limit: limit) }
        guard adjustable, command.delta < 0 ? range.lowerBound > 0 : range.upperBound < limit else { return false }
        if originalRange == nil { originalRange = range }
        range = (range.lowerBound + command.delta)..<(range.upperBound + command.delta)
        return true
    }
}
