import SwiftUI

struct LoudnessReadout: View {
    let editor: EditorSession
    let loudness: Bool
    let settings: [String: Double]
    @State private var measurement: Task<Void, Never>?
    @State private var reading = ""
    @State private var measuring = false
    @State private var channelLevels: [(channel: Int, level: String, peak: Double)] = []
    @State private var input: (level: Double, peak: Double)?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button(loudness ? "Measure Loudness and Range" : "Measure RMS") {
                    measurement?.cancel()
                    measuring = true
                    let source = editor.clip.sliced(editor.selection), channels = editor.selectedChannels
                    measurement = Task {
                        do {
                            let result = try await Self.inspect(source, channels: channels, loudness: loudness, gatedRMS: settings["rmsGate"] == 1)
                            try Task.checkCancellation()
                            reading = result.summary
                            input = result.input
                            channelLevels = result.channels
                        } catch {
                            guard !Task.isCancelled else { return }
                            reading = error.localizedDescription
                            channelLevels = []; input = nil
                        }
                        measuring = false
                    }
                }.disabled(measuring).accessibilityIdentifier("effect.measureLevel")
                Text(measuring ? "Measuring…" : reading).textSelection(.enabled)
            }
            if let input, !channelLevels.isEmpty {
                // The cached input level and peak are enough to update predictions while the
                // controls are edited. The clipping policy determines whether the target
                // gain is capped at the ceiling.
                let targetGain = (settings["target"] ?? (loudness ? -23 : -18)) - input.level
                let ceilingGain = (settings["ceiling"] ?? 0) - 20 * log10(max(input.peak, 1e-15))
                let change = (settings["clipping"] ?? 0) == 0 ? min(ceilingGain, targetGain) : targetGain
                DisclosureGroup("Channel readings and predicted peaks") {
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(channelLevels, id: \.channel) { row in
                                let projected = row.peak > 0 ? (20 * log10(row.peak) + change).formatted(.number.precision(.fractionLength(2))) : "−∞"
                                Text("Channel \(row.channel + 1), \(row.level), predicted peak \(projected) dBFS").textSelection(.enabled)
                            }
                            if settings["clipping"] == 2 && targetGain > ceilingGain { Text("This target exceeds the peak ceiling.") }
                        }
                    }.frame(maxHeight: 90)
                }.accessibilityIdentifier("effectLevel.channels")
            }
        }
        .onChange(of: settings["rmsGate"]) {
            // A prediction made with a different gate no longer describes Apply.
            measurement?.cancel()
            measuring = false
            reading = ""
            input = nil
            channelLevels = []
        }
        .onDisappear { measurement?.cancel() }
    }

    @concurrent private static func inspect(_ source: AudioClip, channels: [Int], loudness: Bool, gatedRMS: Bool) async throws -> (summary: String, input: (level: Double, peak: Double)?, channels: [(channel: Int, level: String, peak: Double)]) {
        let readings = try LevelAnalysis.readings(source, channels: channels, loudness: loudness, includeRange: loudness, gatedRMS: gatedRMS)
        let result = readings.combined
        guard let level = result.level else { return ("No qualifying signal", nil, []) }
        let units = loudness ? " LUFS" : " dBFS"
        let range = result.range.map { ", range " + $0.formatted(.number.precision(.fractionLength(1))) + " LU" }
        let summary = level.formatted(.number.precision(.fractionLength(1))) + units + (range ?? (loudness ? ", range unavailable" : ""))
        let rows = zip(channels, readings.channels).map { channel, m -> (channel: Int, level: String, peak: Double) in
            let text = m.level.map { $0.formatted(.number.precision(.fractionLength(1))) + units } ?? "Below measurement gate"
            let channelRange = m.range.map { ", range " + $0.formatted(.number.precision(.fractionLength(1))) + " LU" } ?? ""
            return (channel, text + channelRange, m.peak)
        }
        return (summary, (level, result.peak), rows)
    }
}
