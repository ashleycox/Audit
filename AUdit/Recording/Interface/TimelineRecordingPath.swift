import SwiftUI

struct TimelineRecordingPath: View {
    let session: TimelineSession

    var body: some View {
        let monitored = Set(session.project.monitoredTracks.map(\.id))
        let targets = session.project.tracks.filter(\.armed).map {
            RecordingPathSummary.Target(name: $0.name, route: $0.input, monitor: monitored.contains($0.id))
        }
        if !targets.isEmpty {
            let readings = session.playbackPeakHold.input.current
            RecordingPathView(targets: targets, rate: session.rate, defaults: session.defaults,
                              session: session, active: session.recording || session.checkingInputs ? readings : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
