import SwiftUI

struct OffsetScanButton: View {
    let editor: EditorSession
    @Binding var settings: [String: Double]
    @State private var scanning = false
    @State private var result = ""

    var body: some View {
        HStack {
            Button("Scan Offset") { scanning = true }
                .accessibilityIdentifier("effectOffset.scan").disabled(scanning)
            Text(scanning ? "Measuring…" : result)
        }.task(id: scanning) {
            guard scanning else { return }
            do {
                let reading = try await SoundAnalysis.statistics(editor.clip, range: editor.selection)
                try Task.checkCancellation()
                var next = settings
                for (slot, ch) in editor.selectedChannels.enumerated() {
                    guard reading.indices.contains(ch), reading[ch].valid > 0 else { throw AudioEditError.unreadableAudio }
                    next["offset.\(slot)"] = -100 * reading[ch].mean
                }
                next["separateOffsets"] = 1
                settings = next
                result = "Channel corrections measured."
            } catch {
                guard !Task.isCancelled else { return }
                result = error.localizedDescription
            }
            scanning = false
        }
    }
}

struct StereoBalanceInspector: View {
    let editor: EditorSession
    @State private var expanded = false
    @State private var pair = 0
    @State private var position = 0.0
    @State private var balance: [Double] = []
    @State private var error: String?
    private struct Request: Hashable {
        let revision: UInt64
        let range: Range<Int>
        let left: Int
        let right: Int
    }

    var body: some View {
        DisclosureGroup("Show Input Balance", isExpanded: $expanded) {
            if expanded && editor.selectedChannels.count >= 2 {
                let channels = editor.selectedChannels, selected = min(pair, channels.count / 2 - 1)
                let request = Request(revision: editor.waveformRevision, range: editor.selection,
                                      left: channels[2 * selected], right: channels[2 * selected + 1])
                VStack(alignment: .leading) {
                    if channels.count > 2 {
                        Picker("Stereo pair", selection: $pair) {
                            ForEach(0..<(channels.count / 2), id: \.self) { Text("Channels \(channels[$0 * 2] + 1) and \(channels[$0 * 2 + 1] + 1)").tag($0) }
                        }.accessibilityIdentifier("effectBalance.pair")
                    }
                    if !balance.isEmpty {
                        Canvas { context, size in
                            var line = Path()
                            for (i, b) in balance.enumerated() {
                                let p = CGPoint(x: size.width * Double(i) / Double(max(1, balance.count - 1)), y: size.height * (1 + b) / 2)
                                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                            }
                            context.stroke(line, with: .color(.accentColor), lineWidth: 1.5)
                        }.frame(height: 60).background(.quaternary).accessibilityHidden(true)
                        Slider(value: $position, in: 0...100).accessibilityLabel("Measure balance at position").accessibilityIdentifier("effectBalance.position")
                        let i = Int((position / 100 * Double(balance.count - 1)).rounded()), b = balance[i]
                        Text("\(position.formatted(.number.precision(.fractionLength(1))))% of selection, \((abs(b) * 100).formatted(.number.precision(.fractionLength(1))))% \(b < 0 ? "left" : b > 0 ? "right" : "centre")")
                            .accessibilityIdentifier("effectBalance.reading")
                    } else if let error { Text(error).foregroundStyle(.red) }
                }.task(id: request) {
                    do {
                        let result = try await Self.measure(editor.clip, request: request)
                        try Task.checkCancellation()
                        balance = result; error = nil
                    } catch {
                        guard !Task.isCancelled else { return }
                        balance = []; self.error = error.localizedDescription
                    }
                }
            }
        }.accessibilityIdentifier("effectBalance.show")
    }

    // Read around the requested position on the captured selection. The stereo inspector
    // measures adjacent channels as a pair.
    @concurrent private static func measure(_ clip: AudioClip, request: Request) async throws -> [Double] {
        let count = min(256, request.range.count)
        guard count > 0 else { return [] }
        var left = [Double](repeating: 0, count: count), right = left
        for start in stride(from: request.range.lowerBound, to: request.range.upperBound, by: 8192) {
            try Task.checkCancellation()
            let range = start..<(start + min(8192, request.range.upperBound - start))
            let samples = clip.interleaved(range)
            for j in 0..<range.count {
                let bin = min(count - 1, Int(Double(start + j - request.range.lowerBound) / Double(request.range.count) * Double(count)))
                let l = samples[j * clip.channelCount + request.left], r = samples[j * clip.channelCount + request.right]
                left[bin] += l * l; right[bin] += r * r
            }
        }
        return zip(left, right).map { l, r in
            let a = sqrt(l), b = sqrt(r)
            return a + b > 0 ? (b - a) / (a + b) : 0
        }
    }
}
