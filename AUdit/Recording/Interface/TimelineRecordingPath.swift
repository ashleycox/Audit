import SwiftUI

struct TimelineRecordingPath: View {
    let session: TimelineSession

    var body: some View {
        let project = session.captureProject
        let monitored = Set(project.monitoredTracks.map(\.id))
        let targets = project.tracks.filter(\.armed).map {
            RecordingPathSummary.Target(name: $0.name, route: $0.input, monitor: monitored.contains($0.id),
                                        numberedName: session.trackNames[$0])
        }
        if !targets.isEmpty {
            let readings = session.playbackPeakHold.input.current
            let plan = session.recording ? nil : session.displayedRecordingPlan
            RecordingPathView(targets: targets, rate: session.rate, defaults: session.defaults,
                              session: session, plan: plan, active: session.recording || session.checkingInputs ? readings : nil,
                              preview: session.recordingInventory)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: plan) { _, plan in
                    // Do not announce device changes in other projects or
                    // repeat a setup-sheet reading in the editor below it.
                    guard let plan, plan.skipsTracks || plan.problem != nil,
                          !session.captureStarting else { return }
                    session.speech.warning(plan.summary, in: session.analysisDocument)
                }
        }
    }
}
