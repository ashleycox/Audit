import SwiftUI

struct TimelineCommandMenuItem: View {
    let command: EditorCommand
    let enabled: Bool
    var title: String? = nil
    let action: () -> Void

    var body: some View {
        Button(title ?? command.title, action: action)
            .disabled(!enabled)
            .accessibilityIdentifier(command.contextMenuIdentifier)
            .help(command.helpTagText)
    }
}

struct TimelineTrackMenuItems: View {
    let session: TimelineSession
    let trackID: UUID

    var body: some View {
        // Resolve the track by ID when presenting the menu. Its previous row index may refer to a
        // different track after a reorder.
        if let track = session.project.tracks.first(where: { $0.id == trackID }) {
            item(.toggleFocusedTrack, title: session.selectedTracks.contains(trackID) ? "Remove from Track Selection" : "Add to Track Selection")
            item(.selectOnlyFocusedTrack, title: "Select Only This Track")
            Divider()
            item(.muteTracks, title: track.muted ? "Unmute" : "Mute")
            item(.soloTracks, title: track.solo ? "Unsolo" : "Solo")
            let hasInput = session.hasRecordingInput(track, available: session.availableInputs)
            if !hasInput { item(.setupRecording, title: "Set Up Input…") }
            if hasInput || track.armed {
                item(.armTracks, title: track.armed ? "Disarm for recording" : "Arm for recording")
            }
            Button(session.panels.envelopes.contains(trackID) ? "Hide Automation Lane" : "Show Automation Lane") {
                session.toggleAutomationLane(trackID)
            }.disabled(!session.timelineNavigationAvailable)
            item(.trackSettings)
            item(.renameTrack)
            item(.trackEffects)
            Divider()
            TimelineCommandMenuItem(command: .configureTimelineTrackHeaders,
                                    enabled: session.canPerform(.configureTimelineTrackHeaders)) {
                session.perform(.configureTimelineTrackHeaders)
            }
        }
    }

    private func item(_ command: EditorCommand, title: String? = nil) -> some View {
        TimelineCommandMenuItem(command: command, enabled: session.canPerformTrackMenuCommand(command, trackID: trackID), title: title) {
            session.performTrackMenuCommand(command, trackID: trackID)
        }
    }
}

struct TimelineFolderMenuItems: View {
    let session: TimelineSession
    let folderID: UUID

    var body: some View {
        ForEach([EditorCommand.selectFolderTracks, .newTrackSubfolder, .renameTrackFolder, .moveTrackFolder]) { command in
            TimelineCommandMenuItem(command: command, enabled: session.canPerformFolderMenuCommand(command, folderID: folderID)) {
                session.performFolderMenuCommand(command, folderID: folderID)
            }
        }
    }
}

struct TimelineTrackHeightMenuItems: View {
    let session: TimelineSession
    let trackID: UUID

    var body: some View {
        ForEach([EditorCommand.increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight]) { command in
            TimelineCommandMenuItem(command: command, enabled: session.canPerformTrackMenuCommand(command, trackID: trackID)) {
                session.performTrackMenuCommand(command, trackID: trackID)
            }
        }
    }
}
