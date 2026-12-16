import Foundation

extension TimelineSession {
    func canPerformTrackMenuCommand(_ command: EditorCommand, trackID: UUID) -> Bool {
        guard let track = project.tracks.first(where: { $0.id == trackID }) else { return false }
        switch command {
        case .toggleFocusedTrack:
            return canChangeTrackSelection(trackID)
        case .selectOnlyFocusedTrack:
            return canChangeTrackSelection(trackID) && selectedTracks != [trackID]
        case .splitAtPlayhead:
            // Use the same track scope when evaluating the context menu as when running its split
            // action.
            return canSplit(at: currentPosition(), on: splitTargets(for: trackID))
        case .muteTracks, .soloTracks, .armTracks:
            return timelineNavigationAvailable && canToggle(command, tracks: [track])
        case .setupRecording:
            return timelineNavigationAvailable && canSetUpRecording && !track.locked
                && !hasRecordingInput(track, available: availableInputs)
        case .trackSettings:
            return timelineNavigationAvailable && editingAvailable
        case .renameTrack, .trackEffects:
            return timelineNavigationAvailable && editingAvailable && !track.locked
        case .increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight:
            return timelineNavigationAvailable && canChangeTrackHeight(trackID, command: command)
        default:
            return false
        }
    }

    @discardableResult
    func performTrackMenuCommand(_ command: EditorCommand, trackID: UUID) -> Bool {
        guard canPerformTrackMenuCommand(command, trackID: trackID) else { return false }
        switch command {
        case .toggleFocusedTrack: selectTrackFromHeader(trackID)
        case .selectOnlyFocusedTrack: selectOnlyTrackFromHeader(trackID)
        case .splitAtPlayhead: return split(at: currentPosition(), on: splitTargets(for: trackID))
        case .muteTracks, .soloTracks, .armTracks: toggle(command, tracks: project.tracks.filter { $0.id == trackID })
        case .setupRecording: return showRecordingSetup(for: trackID)
        case .trackSettings: trackDialog = .settings(trackID)
        case .renameTrack: trackDialog = .rename(trackID)
        case .trackEffects: editTrackEffects(trackID)
        case .increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight:
            changeTrackHeight(trackID, command: command)
        default: return false
        }
        return true
    }

    private func splitTargets(for trackID: UUID) -> Set<UUID> {
        selectedTracks.contains(trackID) ? selectedTracks : [trackID]
    }

    func canPerformFolderMenuCommand(_ command: EditorCommand, folderID: UUID) -> Bool {
        guard timelineNavigationAvailable, documentAllowsEdits(), project.folders.contains(where: { $0.id == folderID }) else { return false }
        switch command {
        case .selectFolderTracks:
            return canSelectFolder(folderID)
        case .newTrackSubfolder, .renameTrackFolder, .moveTrackFolder:
            return editingAvailable
        default:
            return false
        }
    }

    @discardableResult
    func performFolderMenuCommand(_ command: EditorCommand, folderID: UUID) -> Bool {
        guard canPerformFolderMenuCommand(command, folderID: folderID) else { return false }
        switch command {
        case .selectFolderTracks: selectFolder(folderID)
        case .newTrackSubfolder: trackDialog = .newSubfolder(folderID)
        case .renameTrackFolder: trackDialog = .renameFolder(folderID)
        case .moveTrackFolder: trackDialog = .moveFolder(folderID)
        default: return false
        }
        return true
    }
}
