import SwiftUI

struct EqualizerBandInspector: View {
    let editor: EditorSession
    let effect: CatalogEffect
    let settings: [String: Double]

    @State private var expanded = false
    @State private var channel: Int?
    @State private var position = 0.0
    @State private var result: EqualizerBandMeasurement?
    @State private var error: String?

    private struct Request: Equatable {
        let channel: Int
        let position: Double
        let settings: [String: Double]
        let range: Range<Int>
        let revision: UInt64
    }

    var body: some View {
        DisclosureGroup("Compare EQ Bands in Audio", isExpanded: $expanded) {
            if expanded {
                let channels = editor.selectedChannels
                let selected = channel.flatMap { channels.contains($0) ? $0 : nil } ?? channels.first ?? 0
                // Include the source revision as well as the range and settings. Replacing
                // audio at the same frame positions must force a new measurement.
                let request = Request(channel: selected, position: position, settings: settings,
                                      range: editor.selection, revision: editor.waveformRevision)
                VStack(alignment: .leading, spacing: 8) {
                    if channels.count > 1 {
                        Picker("Comparison channel", selection: Binding(get: { selected }, set: { channel = $0 })) {
                            ForEach(channels, id: \.self) { Text("Channel \($0 + 1)").tag($0) }
                        }.accessibilityIdentifier("effect.bands.channel")
                    }
                    LabeledContent("Window position in selection (%)") {
                        TextField("Window position in selection (%)", value: $position, format: .number)
                            .frame(width: 78).accessibilityIdentifier("effect.bands.position")
                    }
                    if let result {
                        Text("Measured change in band energy").font(.headline).accessibilityIdentifier("effect.bands.result")
                        let start = EditorTime.string(frame: result.frames.lowerBound, rate: editor.clip.sampleRate)
                        let end = EditorTime.string(frame: result.frames.upperBound, rate: editor.clip.sampleRate)
                        Text("Channel \(selected + 1), \(start) to \(end).")
                        ForEach(result.bands) { band in
                            let label = "\(band.lowerHz.formatted())–\(band.upperHz.formatted()) Hz"
                            let reading = band.changeDB.map { $0.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + " dB" }
                                ?? "Below measurement floor"
                            LabeledContent(label, value: reading).accessibilityElement(children: .combine)
                        }
                        Text("A band needs an input or output FFT bin at or above −90 dBFS.").font(.caption)
                    } else if let error { Text(error) } else { ProgressView("Measuring audio") }
                }
                .task(id: request) {
                    result = nil
                    error = nil
                    do {
                        let measurement = try await EqualizerBandMeasurement.measure(editor.clip, selection: request.range, channel: selected,
                                                                                     position: request.position, effect: effect, settings: settings)
                        try Task.checkCancellation()
                        result = measurement
                    } catch {
                        guard !Task.isCancelled else { return }
                        self.error = error.localizedDescription
                    }
                }
            }
        }.accessibilityIdentifier("effect.bands.disclosure")
    }
}
