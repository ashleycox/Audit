import SwiftUI

struct TimelineRecordingPath: View {
    let session: TimelineSession

    var body: some View {
        let targets = session.project.tracks.filter(\.armed)
        if !targets.isEmpty {
            Text("Armed · " + targets.map(\.name).joined(separator: ", "))
                .lineLimit(1)
        }
    }
}
