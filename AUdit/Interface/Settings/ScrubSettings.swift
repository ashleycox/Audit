import SwiftUI

struct ScrubSettings: View {
    @AppStorage("scrub.mode") private var mode = ScrubGesture.Mode.standard
    @AppStorage("scrub.duration") private var duration = 0.105
    @AppStorage("scrub.limit") private var limit = 4.0
    @AppStorage("scrub.gain") private var gain = 0.0

    var body: some View {
        Section("Ruler scrubbing") {
            Picker("Drag feedback", selection: $mode) {
                ForEach(ScrubGesture.Mode.allCases, id: \.self) { Text($0.rawValue) }
            }.accessibilityIdentifier("scrub.mode")
            TextField("Snippet length (seconds)", value: $duration, format: .number)
                .accessibilityIdentifier("scrub.duration")
                .onSubmit { duration = min(2, max(0.01, duration)) }
            TextField("Scrub gain (dB)", value: $gain, format: .number)
                .accessibilityIdentifier("scrub.gain")
                .onSubmit { gain = min(0, max(-60, gain)) }
            Picker("Maximum scrub speed", selection: $limit) {
                ForEach([0.25, 0.5, 1, 2, 3, 4], id: \.self) { Text($0.formatted() + "×") }
            }.accessibilityIdentifier("scrub.limit")
            Text("Command-drag the ruler to hear snippets in Standard or Silent mode, or to move silently in either audio mode.")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}
