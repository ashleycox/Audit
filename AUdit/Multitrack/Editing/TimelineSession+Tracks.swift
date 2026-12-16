import AppKit

enum TrackDialog: Hashable, Identifiable {
    case settings(UUID), rename(UUID), previewMono(UUID), combineAudible, newFolder, moveToFolder, renameFolder(UUID), newSubfolder(UUID), moveFolder(UUID)
    case clipSettings(track: UUID, region: TimelineRegion)
    case moveClipToTrack(source: UUID, clip: TimelineRegion)
    case crossfade(TimelineCrossfadeDraft)
    case headerControls
    var id: Self { self }
}

extension TimelineSession {
    var orderedSelection: [TimelineTrack] {
        project.tracks.filter { selectedTracks.contains($0.id) }
    }

    struct FolderRow: Identifiable {
        let folder: TrackFolder
        let depth: Int
        var id: UUID { folder.id }
    }

    func folderRows(visibleOnly: Bool) -> [FolderRow] {
        var result: [FolderRow] = []
        let children = Dictionary(grouping: project.folders, by: \.parentID)
        var pending = Array((children[nil] ?? []).reversed().map { FolderRow(folder: $0, depth: 0) })
        // Walk folders in display order and omit collapsed descendants only when building the
        // visible rows.
        while let row = pending.popLast() {
            result.append(row)
            if !visibleOnly || !collapsedFolders.contains(row.id) {
                pending.append(contentsOf: (children[row.id] ?? []).reversed().map { FolderRow(folder: $0, depth: row.depth + 1) })
            }
        }
        return result
    }

    func descendantFolderIDs(_ root: UUID) -> Set<UUID> {
        let children = Dictionary(grouping: project.folders, by: \.parentID)
        var pending = [root], ids: Set<UUID> = []
        // Record each descendant once as the hierarchy is walked. The set also bounds traversal if
        // a folder has already been visited.
        while let id = pending.popLast(), ids.insert(id).inserted {
            pending.append(contentsOf: (children[id] ?? []).map(\.id))
        }
        return ids
    }

    func folderPath(_ id: UUID) -> String {
        var names: [String] = []
        var next = project.folders.first { $0.id == id }
        while let folder = next {
            names.append(folder.name)
            next = project.folders.first { $0.id == folder.parentID }
        }
        return names.reversed().joined(separator: " / ")
    }

    func revealFolder(_ id: UUID?) {
        var parent = id
        while let current = parent {
            collapsedFolders.remove(current)
            parent = project.folders.first { $0.id == current }?.parentID
        }
    }

    var visibleTrackIDs: [UUID] {
        if project.tracks.count == 1 { return project.tracks.map(\.id) }
        let folders = folderRows(visibleOnly: true).map(\.id).filter { !collapsedFolders.contains($0) }
        return ([nil] + folders.map(Optional.some)).flatMap { folder in
            project.tracks.filter { $0.folderID == folder }.map(\.id)
        }
    }

    func selectTrack(_ id: UUID, extending: Bool = false) {
        guard project.tracks.contains(where: { $0.id == id }) else { return }
        updateTrackSelection(id, extending: extending, toggling: false)
        requestTrackFocus(id, preservingSelectionAnchor: true)
    }

    func canChangeTrackSelection(_ id: UUID) -> Bool {
        project.tracks.count > 1 && trackSelectionAvailable && visibleTrackIDs.contains(id)
    }

    func selectTrackFromHeader(_ id: UUID, extending: Bool = false) {
        guard canChangeTrackSelection(id) else { return }
        updateTrackSelection(id, extending: extending, toggling: !extending)
        setTrackCommandTarget(id)
    }

    func selectOnlyTrackFromHeader(_ id: UUID) {
        guard canChangeTrackSelection(id) else { return }
        updateTrackSelection(id, extending: false, toggling: false)
        setTrackCommandTarget(id)
    }

    private func updateTrackSelection(_ id: UUID, extending: Bool, toggling: Bool) {
        if extending, let anchor = trackSelectionAnchor ?? keyboardFocusTrack, let range = trackRange(from: anchor, through: id) {
            trackSelectionAnchor = anchor
            selectedTracks = Set(range)
        } else if toggling {
            if selectedTracks.contains(id) { selectedTracks.remove(id) }
            else { selectedTracks.insert(id) }
            trackSelectionAnchor = id
        } else {
            selectedTracks = [id]
            trackSelectionAnchor = id
        }
        selectedRegion = nil
    }

    // Range selection follows the order of visible lanes. Hidden rows in collapsed folders have no
    // position in this keyboard range.
    private func trackRange(from anchor: UUID, through end: UUID) -> ArraySlice<UUID>? {
        let ids = visibleTrackIDs
        guard let a = ids.firstIndex(of: anchor), let b = ids.firstIndex(of: end) else { return nil }
        return ids[min(a, b)...max(a, b)]
    }

    private func adjacentTrack(_ offset: Int) -> UUID? {
        let ids = visibleTrackIDs
        guard !ids.isEmpty else { return nil }
        guard let focus = keyboardFocusTrack ?? selectedTrack?.id, let index = ids.firstIndex(of: focus) else {
            return offset > 0 ? ids.first : ids.last
        }
        let destination = index + offset
        return ids.indices.contains(destination) ? ids[destination] : nil
    }

    private var trackSelectionAvailable: Bool {
        // Selection also determines which levels can be read during an input check or recording.
        !busy && !captureStarting && trackDialog == nil && navigationDialog == nil && documentAllowsEdits()
    }

    private func tracks(inFolder id: UUID) -> [TimelineTrack] {
        let folders = descendantFolderIDs(id)
        return project.tracks.filter { $0.folderID.map(folders.contains) == true }
    }

    func canSelectFolder(_ id: UUID) -> Bool {
        timelineNavigationAvailable && documentAllowsEdits() && !tracks(inFolder: id).isEmpty
    }

    func selectFolder(_ id: UUID) {
        guard timelineNavigationAvailable, documentAllowsEdits() else { return }
        let tracks = tracks(inFolder: id)
        guard let first = tracks.first else { return }
        selectedTracks = Set(tracks.map(\.id))
        selectedRegion = nil
        let visibleMember = visibleTrackIDs.first(where: selectedTracks.contains)
        trackSelectionAnchor = visibleMember ?? first.id
        setTrackCommandTarget(visibleMember ?? keyboardFocusTrack)
    }

    func moveSelectedTracks(to folder: UUID?) {
        guard editingAvailable, !selectedTracks.isEmpty, orderedSelection.allSatisfy({ !$0.locked }),
              folder == nil || project.folders.contains(where: { $0.id == folder }) else { return }
        var next = project
        for index in next.tracks.indices where selectedTracks.contains(next.tracks[index].id) {
            next.tracks[index].folderID = folder
        }
        revealFolder(folder)
        commit(next, action: "Move Tracks to Folder")
    }

    func createFolder(named name: String, inside parent: UUID? = nil, movingSelection: Bool = true) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard editingAvailable, !name.isEmpty, !movingSelection || orderedSelection.allSatisfy({ !$0.locked }),
              parent == nil || project.folders.contains(where: { $0.id == parent }) else { return }
        var next = project
        let folder = TrackFolder(name: name, parentID: parent)
        next.folders.append(folder)
        revealFolder(parent)
        for index in next.tracks.indices where movingSelection && selectedTracks.contains(next.tracks[index].id) {
            next.tracks[index].folderID = folder.id
        }
        commit(next, action: "New Track Folder")
    }

    func moveFolder(_ id: UUID, into parent: UUID?) {
        guard editingAvailable, let index = project.folders.firstIndex(where: { $0.id == id }),
              project.folders[index].parentID != parent else { return }
        if let parent, !project.folders.contains(where: { $0.id == parent }) || descendantFolderIDs(id).contains(parent) { return }
        var next = project
        next.folders[index].parentID = parent
        revealFolder(parent)
        commit(next, action: "Move Folder")
    }

    func renameFolder(_ id: UUID, to text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard editingAvailable, !name.isEmpty, let index = project.folders.firstIndex(where: { $0.id == id }) else { return }
        var next = project
        next.folders[index].name = name
        commit(next, action: "Rename Folder")
    }

    /// Before the first hardware scan an assigned route is provisionally
    /// usable. After a scan, a disconnected device, missing role or changed
    /// channel count takes the user to setup, never to a substitute source.
    func hasRecordingInput(_ track: TimelineTrack, available: [InputChoice]) -> Bool {
        canUseRecordingRoute(track.input, available: available)
    }

    func canUseRecordingRoute(_ input: RecordingRoute?, available: [InputChoice]) -> Bool {
        guard let input, let route = try? EquipmentRole.resolved(input, defaults: defaults),
              route.validProjectConfiguration else { return false }
        if available.isEmpty { return discoveredInputs == nil }
        return available.contains { route.isAvailable(in: $0) }
    }

    func canToggle(_ command: EditorCommand, tracks: [TimelineTrack]) -> Bool {
        guard editingAvailable, timelineNavigationAvailable, !tracks.isEmpty else { return false }
        switch command {
        case .muteTracks, .soloTracks: return true
        case .armTracks:
            // Let the user disarm an unavailable device. Arming a mixed
            // selection requires valid routes for the entire group.
            guard !tracks.contains(where: \.locked) else { return false }
            return tracks.allSatisfy(\.armed) || tracks.allSatisfy { hasRecordingInput($0, available: availableInputs) }
        default: return false
        }
    }

    func toggle(_ command: EditorCommand, tracks: [TimelineTrack]) {
        guard canToggle(command, tracks: tracks) else { return }
        let key: WritableKeyPath<TimelineTrack, Bool>
        switch command {
        case .muteTracks: key = \.muted
        case .soloTracks: key = \.solo
        case .armTracks: key = \.armed
        default: return
        }
        // A mixed selection turns the requested flag on for every applicable track. Turning it off
        // requires all targets to have it enabled.
        let value = !tracks.allSatisfy { $0[keyPath: key] }
        let ids = Set(tracks.map(\.id))
        var next = project
        for index in next.tracks.indices where ids.contains(next.tracks[index].id) {
            next.tracks[index][keyPath: key] = value
        }
        commit(next, action: command.title)
    }

    func readEditTarget() {
        let start = EditorTime.string(frame: selection.lowerBound, rate: rate)
        let end = EditorTime.string(frame: selection.upperBound, rate: rate)
        speech.speak("\(passageTargetSummary), \(start) to \(end)")
    }

    var selectedFolderID: UUID? {
        guard let folder = selectedTrack?.folderID, orderedSelection.allSatisfy({ $0.folderID == folder }) else { return nil }
        return folder
    }

    var selectionExcludedFromMix: [TimelineTrack] {
        let audible = Set(project.audibleTracks.map(\.id))
        return orderedSelection.filter { !audible.contains($0.id) }
    }

    func canPerformTrackCommand(_ command: EditorCommand) -> Bool? {
        switch command {
        case .addDefaultTrack, .addMonoTrack, .addStereoTrack, .importCreate: return true
        case .newTrackFolder: return orderedSelection.allSatisfy { !$0.locked }
        case .previousTrack, .extendTrackUp: return adjacentTrack(-1) != nil
        case .nextTrack, .extendTrackDown: return adjacentTrack(1) != nil
        case .selectAllTracks: return !project.tracks.isEmpty
        case .moveTracksToFolder: return !selectedTracks.isEmpty && !project.folders.isEmpty && orderedSelection.allSatisfy { !$0.locked }
        case .selectFolderTracks: return selectedFolderID.map(canSelectFolder) == true
        case .newTrackSubfolder, .renameTrackFolder, .moveTrackFolder: return selectedFolderID != nil
        case .renameTrack, .trackEffects, .importReplace: return selectedTracks.count == 1 && selectedTrack?.locked == false
        case .trackSettings: return preferredTimelineLane.map { canPerformTrackMenuCommand(command, trackID: $0) } == true
        case .muteTracks, .soloTracks, .armTracks: return canToggle(command, tracks: orderedSelection)
        case .convertTrackToMono: return canConvertSelectedTrack(to: .mono)
        case .convertTrackToStereo: return canConvertSelectedTrack(to: .stereo)
        case .splitTrackToMono, .splitTrackToStereo: return canSplitSelectedTrack
        case .combineTracks: return canCombineSelectedTracks
        case .restoreCombinedTracks: return canRestoreCombinedTracks
        case .exportTracks: return canExportSelectedTracks
        case .moveSelectionCloseGap, .moveSelectionLeaveSilence: return passageChannel == .both && canMoveSelectionToNewTrack
        default: return nil
        }
    }

    func performTrackCommand(_ command: EditorCommand) -> Bool {
        switch command {
        case .addDefaultTrack: addTrack()
        case .addMonoTrack: addTrack(format: .mono)
        case .addStereoTrack: addTrack(format: .stereo)
        case .previousTrack, .nextTrack, .extendTrackUp, .extendTrackDown:
            let step = command == .previousTrack || command == .extendTrackUp ? -1 : 1
            if let id = adjacentTrack(step) { selectTrack(id, extending: command == .extendTrackUp || command == .extendTrackDown) }
        case .selectAllTracks:
            selectedTracks = Set(project.tracks.map(\.id))
            selectedRegion = nil
            setTrackCommandTarget(keyboardFocusTrack)
        case .newTrackFolder: trackDialog = .newFolder
        case .moveTracksToFolder: trackDialog = .moveToFolder
        case .renameTrack: if let track = selectedTrack { trackDialog = .rename(track.id) }
        case .trackSettings:
            return preferredTimelineLane.map { performTrackMenuCommand(command, trackID: $0) } == true
        case .selectFolderTracks: if let folder = selectedFolderID { selectFolder(folder) }
        case .newTrackSubfolder: if let folder = selectedFolderID { trackDialog = .newSubfolder(folder) }
        case .renameTrackFolder: if let folder = selectedFolderID { trackDialog = .renameFolder(folder) }
        case .moveTrackFolder: if let folder = selectedFolderID { trackDialog = .moveFolder(folder) }
        case .trackEffects, .editPluginChain: editSelectedTrackEffects()
        case .muteTracks, .soloTracks, .armTracks: toggle(command, tracks: orderedSelection)
        case .convertTrackToMono:
            if let track = selectedTrack { trackDialog = .previewMono(track.id) }
        case .convertTrackToStereo: convertSelectedTrack(to: .stereo)
        case .splitTrackToMono: splitSelectedTrack(into: .mono)
        case .splitTrackToStereo: splitSelectedTrack(into: .stereo)
        case .moveSelectionCloseGap, .moveSelectionLeaveSilence: moveSelectionToNewTrack(closeGap: command == .moveSelectionCloseGap)
        case .combineTracks:
            if selectionExcludedFromMix.isEmpty { combineSelectedTracks() }
            else { trackDialog = .combineAudible }
        case .restoreCombinedTracks: restoreCombinedTracks()
        case .exportTracks: exportSelectedTracksPanel()
        case .importCreate, .importReplace: TimelineFileCommands.chooseImport(session: self, replacing: command == .importReplace)
        default: return false
        }
        return true
    }
}
