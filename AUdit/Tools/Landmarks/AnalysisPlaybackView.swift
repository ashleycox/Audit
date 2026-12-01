import SwiftUI

struct AnalysisPlaybackView: View {
    @Bindable var model: AnalysisWorkspace
    @State private var selectedID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.playbackEvents.isEmpty {
                Text("Prepare a playback review to follow speech, sound events and recording problems as the document plays.")
                Button("Prepare Playback Review") { model.run(.review) }
                    .disabled(model.busy || !model.current).accessibilityIdentifier("analysis.playback.prepare")
            } else {
                let events = model.playbackEvents
                let position = model.captionPosition
                let latest = events.partitioningIndex { $0.range.lowerBound > position }
                // Also show a long caption when short transients have since started.
                let current = model.playbackEventsAt(position, end: latest)
                CaptionDisplay(text: current.isEmpty ? "No event at playhead" : current.map { $0.kind == .speakerTurn ? $0.title : $0.speakerTitle }.joined(separator: " · "))
                ScrollViewReader { proxy in
                    List(events, selection: $selectedID) { row in
                        HStack {
                            Text(EditorTime.string(frame: row.range.lowerBound, rate: model.source.rate)).monospacedDigit()
                            Text(row.speakerTitle).lineLimit(2)
                            Spacer()
                            Text(row.kind.label).foregroundStyle(.secondary)
                        }
                        .tag(row.id).id(row.id)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibleTitle(rate: model.source.rate))
                        .accessibilityValue(row.detail)
                    }.accessibilityLabel("Playback event history")
                    .onChange(of: selectedID) { _, id in if let id { proxy.scrollTo(id) } }
                }
                HStack {
                    Button(current.isEmpty ? "Show Most Recent Event" : "Show Current Event") {
                        // Follow an active event when available. Between events, keep the most
                        // recent row selected to preserve listening context.
                        if let active = current.last { selectedID = active.id }
                        else if latest > 0 { selectedID = events[latest - 1].id }
                    }
                        .disabled(latest == 0).accessibilityIdentifier("analysis.playback.current")
                    Button("Audition Event") {
                        if let row = events.first(where: { $0.id == selectedID }) { model.audition(row) }
                    }.disabled(selectedID == nil || model.busy).accessibilityIdentifier("analysis.playback.audition")
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
