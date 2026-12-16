import SwiftUI

/// Setup and arm are separate controls, including for saved shortcuts.
/// Address the row by ID without selecting it or changing the other inputs.
struct TrackInputButton: View {
    let session: TimelineSession
    let track: TimelineTrack
    let id: String
    var header = false
    var mixerChannel: String?

    var body: some View {
        let name = session.trackNames[track]
        Button {
            session.performTrackMenuCommand(.setupRecording, trackID: track.id)
        } label: {
            if header {
                Image(systemName: "mic.badge.plus")
            } else {
                // Leave the M and S buttons visible even at minimum width.
                ViewThatFits(in: .horizontal) {
                    Text("Set Up Input…")
                    Text("Input…")
                }
            }
        }
        .accessibilityIdentifier(id)
        .accessibilityLabel("Set Up Input for " + (mixerChannel ?? name))
        .hoverHelpTag("Choose a recording input for " + name + ".")
        .disabled(!session.canPerformTrackMenuCommand(.setupRecording, trackID: track.id))
    }
}
