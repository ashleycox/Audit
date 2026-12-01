import SwiftUI

/// The scan uses document frame numbers so the readout agrees with the playhead and cues.
struct SelectionPeakReadout: View {
    let editor: EditorSession
    @State private var reading = ""
    @State private var rows: [PeakRow] = []

    private struct PeakRow: Identifiable {
        let id: Int
        let time: String
        let level: String
    }
    @State private var completed: Request?

    private struct Request: Hashable {
        let revision: UInt64
        let range: Range<Int>
        let channels: [Int]
    }

    var body: some View {
        let request = Request(revision: editor.waveformRevision, range: editor.selection, channels: editor.selectedChannels)
        VStack(alignment: .leading) {
            LabeledContent("Highest sample peak", value: completed == request ? reading : "Measuring…")
                .accessibilityElement(children: .combine)
                .textSelection(.enabled)
            if completed == request && !rows.isEmpty {
                DisclosureGroup("Peak ranking by channel") {
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { rank, row in
                                Text("\(rank + 1). Channel \(row.id + 1), \(row.level) at \(row.time)")
                                    .textSelection(.enabled)
                                    .contextMenu {
                                        Button("Copy Time") { copy(row.time) }.accessibilityIdentifier("effectPeak.channel.\(row.id).copyTime")
                                        Button("Copy Maximum") { copy(row.level) }.accessibilityIdentifier("effectPeak.channel.\(row.id).copyMaximum")
                                    }
                            }
                        }
                    }.frame(maxHeight: 90)
                }.accessibilityIdentifier("effectPeak.channels")
            }
        }
            .task(id: request) {
                let clip = editor.clip
                do {
                    let statistics = try await SoundAnalysis.statistics(clip, range: request.range)
                    try Task.checkCancellation()
                    reading = Self.describe(statistics, channels: request.channels, rate: clip.sampleRate)
                    rows = request.channels.filter { statistics.indices.contains($0) && statistics[$0].valid > 0 }.sorted {
                        let a = statistics[$0], b = statistics[$1]
                        return a.peak != b.peak ? a.peak > b.peak : $0 < $1
                    }.map { ch in
                        let item = statistics[ch], db = item.peak > 0 ? (20 * log10(item.peak)).formatted(.number.precision(.fractionLength(2))) : "−∞"
                        return PeakRow(id: ch, time: EditorTime.string(frame: item.peakFrame, rate: clip.sampleRate), level: db + " dBFS")
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    rows = []
                    reading = error.localizedDescription
                }
                completed = request
            }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // For equal peaks, choose the earliest peak frame and then the lowest document channel
    // number. Preserve document frame positions in the reading.
    static func describe(_ statistics: [ChannelStatistics], channels: [Int], rate: Double) -> String {
        let available = channels.filter { statistics.indices.contains($0) && statistics[$0].valid > 0 }
        let channel = available.min { lhs, rhs in
            let first = statistics[lhs], second = statistics[rhs]
            if first.peak != second.peak { return first.peak > second.peak }
            if first.peakFrame != second.peakFrame { return first.peakFrame < second.peakFrame }
            return lhs < rhs
        }
        guard let channel else { return "No finite samples" }
        let result = statistics[channel]
        guard result.peak > 0 else { return "Silence (−∞ dBFS)" }
        let decibels = (20 * log10(result.peak)).formatted(.number.precision(.fractionLength(2)))
        let position = EditorTime.string(frame: result.peakFrame, rate: rate)
        return "\(decibels) dBFS at \(position), frame \(result.peakFrame.formatted()), channel \(channel + 1)"
    }
}
