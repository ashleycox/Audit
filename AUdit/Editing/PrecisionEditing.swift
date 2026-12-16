import AppKit
import SwiftUI

/// All these sheets work on an immutable snapshot. A sheet owns its preview
/// transport and stops it on exit, even when its document closes.
@MainActor enum AudioEditSheet {
    static func show<Content: View>(_ title: String, size: CGSize, defaults: UserDefaults,
                                   in parent: NSWindow? = NSApp.mainWindow,
                                   @ViewBuilder content: (@escaping () -> Void) -> Content) {
        guard let parent, parent.attachedSheet == nil else { return }
        let panel = NSPanel(contentRect: .init(origin: .zero, size: size), styleMask: [.titled, .resizable],
                            backing: .buffered, defer: false)
        panel.title = title
        let view = content { [weak panel] in
            guard let panel else { return }
            panel.sheetParent?.endSheet(panel)
        }.defaultAppStorage(defaults).shortcutScope(title)
        panel.contentViewController = ShortcutSurface.hosting(view, sizing: [])
        panel.contentMinSize = size
        panel.setContentSize(size)
        parent.beginSheet(panel)
    }
}

@MainActor @Observable final class EditPreviewPlayer {
    private let player: AudioTransport
    var issue: String?
    init(defaults: UserDefaults) { player = AudioTransport(defaults: defaults) }

    func play(_ audio: AudioClip, range: Range<Int>? = nil) {
        stop()
        do {
            try player.start(audio, at: range?.lowerBound ?? 0, rate: 1, until: range?.upperBound ?? audio.frameCount)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func stop() { player.stop() }
}

/// Key by interleaved offset so drawing on a second channel never replaces
/// pending changes on the first. Keep the original sample precision throughout.
struct SamplePatch: Sendable {
    let source: AudioClip
    var edits: [Int: Double] = [:]
    func value(_ frame: Int, _ channel: Int) -> Double {
        edits[frame * source.channelCount + channel] ?? source.interleaved(frame..<(frame + 1))[channel]
    }

    mutating func set(_ value: Double, at frame: Int, channel: Int) {
        guard value.isFinite, (0..<source.frameCount).contains(frame), (0..<source.channelCount).contains(channel) else { return }
        let index = frame * source.channelCount + channel
        edits[index] = source.interleaved(frame..<(frame + 1))[channel] == value ? nil : value
    }

    mutating func interpolate(_ frames: Range<Int>, channel: Int) {
        guard !frames.isEmpty, frames.lowerBound > 0, frames.upperBound < source.frameCount else { return }
        let first = value(frames.lowerBound - 1, channel), end = value(frames.upperBound, channel)
        for (offset, frame) in frames.enumerated() {
            let fraction = Double(offset + 1) / Double(frames.count + 1)
            set(first * (1 - fraction) + end * fraction, at: frame, channel: channel)
        }
    }

    /// Compare adjacent samples, including the pair straddling a read boundary.
    @concurrent func nextJump(after start: Int, channel: Int, threshold: Double) async throws -> Int? {
        var previous = value(start, channel)
        for base in stride(from: start + 1, to: source.frameCount, by: 8192) {
            try Task.checkCancellation()
            let range = base..<min(source.frameCount, base + 8192)
            let block = source.interleaved(range)
            for frame in range {
                let sample = edits[frame * source.channelCount + channel] ?? block[(frame - base) * source.channelCount + channel]
                if abs(sample - previous) >= threshold { return frame }
                previous = sample
            }
        }
        return nil
    }

    /// Coalesce neighbouring changes. Widely separated fixes share the
    /// untouched pages in between, including on multi-hour recordings.
    @concurrent func render() async throws -> AudioClip {
        let channels = source.channelCount
        let frames = Set(edits.keys.map { $0 / channels }).sorted()
        var result = source
        var i = 0
        while i < frames.count {
            try Task.checkCancellation()
            let lower = frames[i]
            i += 1
            while i < frames.count && frames[i] - frames[i - 1] < 64 && frames[i] - lower < 8192 { i += 1 }
            let range = lower..<(frames[i - 1] + 1)
            var samples = source.interleaved(range)
            for offset in samples.indices {
                if let value = edits[lower * channels + offset] { samples[offset] = value }
            }
            let replacement = try samples.withUnsafeBytes {
                try AudioClip(stored: Data($0), frames: range.count, rate: source.sampleRate, channels: channels)
            }
            result = try result.replacing(range, with: replacement)
        }
        result.sourceFormat = source.sourceFormat
        result.cuePoints = source.cuePoints
        result.namedRanges = source.namedRanges
        return result
    }
}

struct SampleEditor: View {
    let editor: EditorSession
    let dismiss: () -> Void
    @State private var patch: SamplePatch
    @State private var frame: Int
    @State private var channel: Int
    @State private var length = 1
    @State private var threshold = 0.4
    @State private var context = 0.25
    @State private var span = 33
    @State private var lastPoint: (Int, Double)?
    @State private var preview: EditPreviewPlayer
    @State private var job: Task<Void, Never>?
    @State private var message = ""
    @State private var input = ""
    private var last: Int { patch.source.frameCount - 1 }
    private var busy: Bool { job != nil }
    private var interval: Range<Int> {
        let start = max(0, min(frame - span / 2, last + 1 - span))
        return start..<min(last + 1, start + span)
    }

    init(editor: EditorSession, dismiss: @escaping () -> Void) {
        self.editor = editor
        self.dismiss = dismiss
        _patch = State(initialValue: SamplePatch(source: editor.clip))
        _frame = State(initialValue: min(editor.position, max(0, editor.clip.frameCount - 1)))
        _channel = State(initialValue: editor.selectedChannels.first ?? 0)
        _preview = State(initialValue: EditPreviewPlayer(defaults: editor.defaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Sample Editor").font(.title2.bold())
                Spacer()
                Picker("Channel", selection: $channel) {
                    ForEach(0..<patch.source.channelCount, id: \.self) { Text(String($0 + 1)) }
                }.fixedSize()
                Picker("View", selection: $span) {
                    ForEach([17, 33, 65, 129], id: \.self) { Text("\($0) frames") }
                }.fixedSize()
            }
            graph
            Text("Drag to draw. With the graph focused, use Left and Right for frames, Up and Down for channels.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Previous") { frame -= 1 }.disabled(frame == 0)
                Text("Frame")
                TextField("Frame", value: Binding(get: { frame }, set: { frame = min(last, max(0, $0)) }),
                          format: .number.grouping(.never)).frame(width: 118).shortcutField("Frame")
                Button("Next") { frame += 1 }.disabled(frame == last)
                Spacer()
                Text("Sample")
                TextField("Sample", text: $input).frame(width: 175).shortcutField("Sample").onSubmit { enter() }
                Button("Set Value") { enter() }.disabled(Double(input)?.isFinite != true)
            }
            HStack {
                Stepper(length == 1 ? "Repair 1 frame" : "Repair \(length) frames", value: $length, in: 1...8192).accessibilityIdentifier("Repair length")
                Button("Interpolate") {
                    patch.interpolate(frame..<(frame + length), channel: channel)
                    refresh()
                }.disabled(frame == 0 || frame + length > last)
                Spacer()
                Text("Minimum jump")
                TextField("Minimum jump", value: $threshold, format: .number).frame(width: 92).shortcutField("Minimum jump")
                Button("Find Next Jump") { search() }.disabled(threshold <= 0 || !threshold.isFinite || frame == last)
            }
            Divider()
            HStack {
                Picker("Context", selection: $context) {
                    ForEach([0.05, 0.25, 0.5, 1, 2], id: \.self) { Text("\($0.formatted()) s") }
                }.fixedSize()
                Button("Play Original") { listen(patch.source) }
                Button("Play Repair") { process(apply: false) }.disabled(patch.edits.isEmpty)
                Button("Stop") { preview.stop() }
                Spacer()
                Button("Revert All") { patch.edits.removeAll(); refresh() }.disabled(patch.edits.isEmpty)
            }
        }.disabled(busy).padding([.horizontal, .top], 18)
        HStack {
            Text(preview.issue ?? (message.isEmpty ? "\(patch.edits.count) samples changed" : message))
                .foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button("Cancel") { job?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            Button("Apply") { process(apply: true) }.disabled(busy || patch.edits.isEmpty)
        }.padding(18).onAppear { refresh() }.onDisappear { job?.cancel(); preview.stop() }
            .onChange(of: frame) { refresh() }.onChange(of: channel) { refresh() }
    }

    private func refresh() {
        message = ""
        input = String(patch.value(frame, channel))
    }

    private func enter() {
        guard let value = Double(input), value.isFinite else { message = "Enter a finite sample value."; return }
        patch.set(value, at: frame, channel: channel)
        refresh()
    }

    private func search() {
        job = Task {
            defer { job = nil }
            if let next = try? await patch.nextJump(after: frame, channel: channel, threshold: threshold) {
                frame = next
            } else if !Task.isCancelled {
                message = "No further jumps on this channel."
                editor.speech.speak(message)
            }
        }
    }

    private func listen(_ clip: AudioClip) {
        let padding = Int(context * clip.sampleRate)
        preview.play(clip, range: max(0, frame - padding)..<min(last + 1, frame + length + padding))
    }

    private func process(apply: Bool) {
        preview.stop()
        job = Task {
            defer { job = nil }
            do {
                let output = try await patch.render()
                try Task.checkCancellation()
                if !apply { listen(output); return }
                guard editor.clip.sampleIdentity == patch.source.sampleIdentity, !editor.isBusy else {
                    message = "The sound changed. Reopen the Sample Editor."
                    return
                }
                editor.change(to: output, playhead: frame, selected: editor.selection, name: "Edit Samples")
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }

    private var graph: some View {
        let range = interval
        let points = range.map { patch.value($0, channel) }
        let scale = max(1, points.map(abs).max() ?? 1)
        return GeometryReader { geometry in
            let size = geometry.size
            let step = max(1, (size.width - 20) / CGFloat(max(1, range.count - 1)))
            Canvas { context, size in
                let mid = size.height / 2
                var path = Path()
                let cursor = 10 + CGFloat(frame - range.lowerBound) * step
                context.fill(Path(CGRect(x: cursor - 1, y: 0, width: 2, height: size.height)), with: .color(.orange))
                context.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: 1)), with: .color(.secondary))
                for (index, value) in points.enumerated() {
                    let p = CGPoint(x: 10 + CGFloat(index) * step, y: mid - (value / scale) * (mid - 10))
                    if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    let changed = patch.edits[(index + range.lowerBound) * patch.source.channelCount + channel] != nil
                    let dot = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
                    context.fill(changed ? Path(dot) : Path(ellipseIn: dot), with: .color(changed ? .orange : .primary))
                }
                context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let index = max(0, min(range.count - 1, Int(((drag.location.x - 10) / step).rounded())))
                let end = range.lowerBound + index
                let value = scale * max(-1, min(1, (size.height / 2 - drag.location.y) / max(1, size.height / 2 - 10)))
                if let (previous, start) = lastPoint, previous != end {
                    for i in min(previous, end)...max(previous, end) {
                        let fraction = Double(i - previous) / Double(end - previous)
                        patch.set(start * (1 - fraction) + value * fraction, at: i, channel: channel)
                    }
                } else { patch.set(value, at: end, channel: channel) }
                lastPoint = (end, value)
            }.onEnded { _ in frame = lastPoint?.0 ?? frame; lastPoint = nil; refresh() })
        }.frame(minHeight: 140).focusable().accessibilityElement(children: .ignore)
            .accessibilityLabel("Sample graph").accessibilityValue("Frame \(frame), channel \(channel + 1), \(input)")
            .onMoveCommand { direction in
                switch direction {
                case .left: frame = max(0, frame - 1)
                case .right: frame = min(last, frame + 1)
                case .up: channel = max(0, channel - 1)
                case .down: channel = min(patch.source.channelCount - 1, channel + 1)
                default: break
                }
            }
    }
}
