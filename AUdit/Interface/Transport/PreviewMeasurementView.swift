import SwiftUI

struct PreviewMeasurementView: View {
    typealias Work = @Sendable () async throws -> PreviewMeasurements
    let title: String
    let work: Work
    var close: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var result: PreviewMeasurements?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let result {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("Original duration", value: time(result.original))
                        LabeledContent("Preview duration", value: time(result.processed))
                        if result.original.loudness != nil || result.processed.loudness != nil {
                            LabeledContent("Integrated loudness", value: "Original \(loudness(result.original.loudness)), preview \(loudness(result.processed.loudness))")
                        }
                        ForEach(0..<max(result.original.channels.count, result.processed.channels.count), id: \.self) { index in
                            channel(index, result: result)
                        }
                        ForEach(result.joins) { join in
                            let peak = join.differences.compactMap { $0 }.max()
                            let abrupt = peak.map { $0 >= pow(10, result.joinThreshold / 20) } ?? false
                            VStack(alignment: .leading, spacing: 4) {
                                Text(abrupt ? "Possible abrupt join" : "Join measurement").font(.headline)
                                Text("Preview frame \(join.id.formatted()). Largest change between adjacent samples: \(decibels(peak)).")
                                ForEach(join.differences.indices, id: \.self) { index in
                                    let number = result.channelNumbers.indices.contains(index) ? result.channelNumbers[index] : index + 1
                                    LabeledContent("Channel \(number) jump", value: decibels(join.differences[index]))
                                }
                            }
                        }
                        if !result.joins.isEmpty {
                            Text("A large sample jump can indicate a click. This check measures the join itself.")
                                .foregroundStyle(.secondary)
                        }
                    }.padding(.trailing, 6).textSelection(.enabled)
                }.accessibilityLabel("Preview measurements")
            } else if let error {
                Text(error).textSelection(.enabled)
            } else {
                ProgressView("Measuring audio…")
            }
            HStack {
                Spacer()
                Button("Close") { if let close { close() } else { dismiss() } }
                    .keyboardShortcut(.cancelAction).helpTag("Close the measurements and return to the editor.")
            }
        }.padding(18).frame(minWidth: 420, idealWidth: 510, minHeight: 310, idealHeight: 410)
            .shortcutScope(title)
            .task {
                do { result = try await work() }
                catch is CancellationError {}
                catch { self.error = error.localizedDescription }
            }
    }

    private func channel(_ index: Int, result: PreviewMeasurements) -> some View {
        let a = result.original.channels.indices.contains(index) ? result.original.channels[index] : nil
        let b = result.processed.channels.indices.contains(index) ? result.processed.channels[index] : nil
        let number = result.channelNumbers.indices.contains(index) ? result.channelNumbers[index] : index + 1
        return VStack(alignment: .leading, spacing: 4) {
            Text("Channel \(number)").font(.headline).accessibilityAddTraits(.isHeader)
            LabeledContent("Sample peak", value: change(a?.peak, b?.peak))
            LabeledContent("RMS", value: change(a?.rms, b?.rms))
        }
    }

    private func change(_ a: Double?, _ b: Double?) -> String {
        var value = "Original \(decibels(a)), preview \(decibels(b))"
        if let a, let b, a > 0, b > 0, a.isFinite, b.isFinite {
            let delta = 20 * (log10(b) - log10(a))
            value += ", change \(delta.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))) dB"
        }
        return value
    }

    private func decibels(_ value: Double?) -> String {
        // Distinguish an unavailable measurement from silence. A finite zero amplitude has a
        // valid dBFS representation.
        guard let value, value.isFinite else { return "Unavailable" }
        if value == 0 { return "Silence" }
        return (20 * log10(value)).formatted(.number.precision(.fractionLength(1))) + " dBFS"
    }

    private func loudness(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(1))) + " LUFS" } ?? "Unavailable"
    }

    private func time(_ levels: PreviewMeasurements.Levels) -> String {
        let duration = EditorTime.string(frame: levels.frames, rate: levels.rate)
        return "\(duration), \(levels.frames.formatted()) \(levels.frames == 1 ? "frame" : "frames")"
    }
}
