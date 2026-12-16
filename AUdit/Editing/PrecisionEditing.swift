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
        present(panel, on: parent)
    }

    /// The editor owns its bookmark, including the current insertion
    /// point, and observes the end of every sheet. Let it decide whether a
    /// new focus request supersedes the bookmark. Standalone panels can
    /// only restore a responder that still belongs to the same window.
    static func present(_ panel: NSPanel, on parent: NSWindow, finished: (() -> Void)? = nil) {
        let invoker = parent.firstResponder
        if let editor = parent as? DocumentWindow { _ = editor.focusRoute }
        parent.beginSheet(panel) { [weak parent, weak invoker] _ in
            finished?()
            guard let parent, !(parent is DocumentWindow), parent.isKeyWindow, parent.attachedSheet == nil,
                  parent.firstResponder === parent, let view = invoker as? NSView, view.window === parent else { return }
            parent.makeFirstResponder(view)
        }
    }
}

@MainActor @Observable final class EditPreviewPlayer {
    private let player: AudioTransport
    var issue: String?
    init(defaults: UserDefaults) { player = AudioTransport(defaults: defaults) }

    func play(_ audio: AudioClip, range: Range<Int>? = nil, loop: Bool = false, pause: Double = 0) {
        stop()
        do {
            let bounds = range ?? 0..<audio.frameCount
            let sequence = loop ? try PlaybackSequence.repeating([bounds], count: 0,
                pauseFrames: Int((audio.sampleRate * pause).rounded())) : nil
            try player.start(audio, at: bounds.lowerBound, rate: 1, until: bounds.upperBound, sequence: sequence)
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

    /// A jump is named for its second frame in either direction. Read a
    /// preceding sample with each block to cover pairs across page boundaries.
    @concurrent func previousJump(before start: Int, channel: Int, threshold: Double) async throws -> Int? {
        guard start > 1, start <= source.frameCount else { return nil }
        var end = start
        while end > 1 {
            try Task.checkCancellation()
            let base = max(0, end - 8193)
            let block = source.interleaved(base..<end)
            func sample(_ frame: Int) -> Double {
                edits[frame * source.channelCount + channel] ?? block[(frame - base) * source.channelCount + channel]
            }
            for frame in stride(from: end - 1, through: base + 1, by: -1) {
                if abs(sample(frame) - sample(frame - 1)) >= threshold { return frame }
            }
            end = base + 1
        }
        return nil
    }

    /// Coalesce neighbouring changes. Widely separated fixes share the
    /// untouched pages in between, including on multi-hour recordings.
    @concurrent func render(difference: Bool = false) async throws -> AudioClip {
        let channels = source.channelCount
        let frames = Set(edits.keys.map { $0 / channels }).sorted()
        // A difference audition has the same duration, channel layout and
        // timestamps. Untouched pages are virtual silence even on long files.
        var result = difference ? try AudioClip.silence(frames: source.frameCount, sampleRate: source.sampleRate, channels: channels) : source
        var i = 0
        while i < frames.count {
            try Task.checkCancellation()
            let lower = frames[i]
            i += 1
            while i < frames.count && frames[i] - frames[i - 1] < 64 && frames[i] - lower < 8192 { i += 1 }
            let range = lower..<(frames[i - 1] + 1)
            var samples = source.interleaved(range)
            for offset in samples.indices {
                let proposed = edits[lower * channels + offset] ?? samples[offset]
                if difference {
                    let delta = proposed - samples[offset]
                    guard delta.isFinite else { throw AudioEditError.invalidParameter }
                    samples[offset] = delta
                } else { samples[offset] = proposed }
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

/// Keep the text and the address it describes together. Changing the cursor
/// first would make a pending edit land on the next frame or channel.
struct SampleRepair {
    private(set) var patch: SamplePatch
    private(set) var frame: Int
    private(set) var channel: Int
    var input: String
    private(set) var error: String?

    // An undo entry stores only the samples touched by one gesture. Crossing
    // the same frame twice in a stroke must retain its first pre-drag value.
    private struct Change {
        let before: Double
        var after: Double
    }
    private typealias Stroke = [Int: Change]
    private var stroke: Stroke = [:]
    private var undoStack: [Stroke] = []
    private var redoStack: [Stroke] = []
    var canUndo: Bool { !undoStack.isEmpty || pending }
    var canRedo: Bool { !redoStack.isEmpty && !pending }
    var pending: Bool { parsed != value }
    var hasChanges: Bool { pending || !patch.edits.isEmpty }
    var last: Int { patch.source.frameCount - 1 }
    var original: Double { patch.source.interleaved(frame..<(frame + 1))[channel] }
    var value: Double { patch.value(frame, channel) }
    var changedFrames: Int { Set(patch.edits.keys.map { $0 / patch.source.channelCount }).count }
    var parsed: Double? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if Locale.current.decimalSeparator == "," { text = text.replacingOccurrences(of: ",", with: ".") }
        guard let number = Double(text), number.isFinite else { return nil }
        return number
    }

    init(source: AudioClip, frame: Int, channel: Int) {
        let patch = SamplePatch(source: source)
        self.patch = patch
        self.frame = min(max(frame, 0), max(0, source.frameCount - 1))
        self.channel = min(max(channel, 0), source.channelCount - 1)
        input = String(patch.value(self.frame, self.channel))
    }

    private mutating func refresh() {
        input = String(value)
        error = nil
    }

    @discardableResult mutating func commit() -> Bool {
        guard let proposed = parsed else {
            error = "Enter a finite sample value at frame \(frame), channel \(channel + 1)."
            return false
        }
        set(proposed, at: frame, channel: channel)
        endStroke()
        return true
    }

    @discardableResult mutating func move(frame: Int? = nil, channel: Int? = nil) -> Bool {
        guard commit() else { return false }
        if let frame { self.frame = min(last, max(0, frame)) }
        if let channel { self.channel = min(patch.source.channelCount - 1, max(0, channel)) }
        refresh()
        return true
    }

    private mutating func set(_ proposed: Double, at frame: Int, channel: Int) {
        guard proposed.isFinite else { return }
        let current = patch.value(frame, channel)
        guard proposed != current else { return }
        let key = frame * patch.source.channelCount + channel
        stroke[key, default: Change(before: current, after: proposed)].after = proposed
        patch.set(proposed, at: frame, channel: channel)
    }

    mutating func draw(to frame: Int, value: Double, from previous: (Int, Double)?) {
        guard (0...last).contains(frame) else { return }
        if let (start, first) = previous, start != frame, (0...last).contains(start) {
            for i in min(start, frame)...max(start, frame) {
                let fraction = Double(i - start) / Double(frame - start)
                set(first * (1 - fraction) + value * fraction, at: i, channel: channel)
            }
        } else { set(value, at: frame, channel: channel) }
    }

    mutating func endStroke(at cursor: Int? = nil) {
        let changes = stroke.filter { $0.value.before != $0.value.after }
        if !changes.isEmpty {
            undoStack.append(changes)
            redoStack.removeAll()
        }
        stroke.removeAll()
        if let cursor { frame = min(last, max(0, cursor)) }
        refresh()
    }

    mutating func interpolate(length: Int) {
        guard commit(), frame > 0, length > 0, length <= last - frame else { return }
        let range = frame..<(frame + length)
        let previous = range.map { patch.value($0, channel) }
        patch.interpolate(range, channel: channel)
        for (offset, i) in range.enumerated() {
            stroke[i * patch.source.channelCount + channel] = Change(before: previous[offset], after: patch.value(i, channel))
        }
        endStroke()
    }

    mutating func revert() {
        guard commit() else { return }
        let channels = patch.source.channelCount
        for key in Array(patch.edits.keys) {
            let i = key / channels, c = key % channels
            set(patch.source.interleaved(i..<(i + 1))[c], at: i, channel: c)
        }
        endStroke()
    }

    mutating func undo(redo: Bool = false) {
        guard commit(), let action = redo ? redoStack.popLast() : undoStack.popLast() else { return }
        let channels = patch.source.channelCount
        for (key, change) in action {
            patch.set(redo ? change.after : change.before, at: key / channels, channel: key % channels)
        }
        if redo { undoStack.append(action) } else { redoStack.append(action) }
        refresh()
    }
}

/// Copy defaults once on opening. Reopening Settings cannot change a repair
/// in progress or shorten a span at the end of a file without warning.
struct SampleRepairDefaults {
    static let spans = [17, 33, 65, 129]
    static let durations = [0.05, 0.25, 0.5, 1.0, 2.0]
    let length: Int
    let threshold: Double
    let context: Double
    let span: Int
    let fitted: Bool

    init(_ defaults: UserDefaults) {
        let jump = defaults.double(forKey: "sample.jump")
        let padding = defaults.double(forKey: "sample.context")
        let width = defaults.integer(forKey: "sample.span")
        length = min(8192, max(1, defaults.integer(forKey: "sample.length")))
        threshold = jump.isFinite && jump > 0 ? jump : 0.4
        context = Self.durations.contains(padding) ? padding : 0.25
        span = Self.spans.contains(width) ? width : 33
        fitted = defaults.bool(forKey: "sample.fit")
    }
}

struct SampleEditor: View {
    let editor: EditorSession
    let dismiss: () -> Void
    @State private var repair: SampleRepair
    @State private var length: Int
    @State private var threshold: Double
    @State private var context: Double
    @State private var span: Int
    @State private var fitted: Bool
    @State private var preview: EditPreviewPlayer
    @State private var job: Task<Void, Never>?
    @State private var message = ""
    @FocusState private var editingValue: Bool
    private var busy: Bool { job != nil }
    private var frame: Int { repair.frame }
    private var channel: Int { repair.channel }
    private var canInterpolate: Bool { frame > 0 && length <= repair.last - frame }
    private enum Action { case apply, preview, difference }

    init(editor: EditorSession, dismiss: @escaping () -> Void) {
        self.editor = editor
        self.dismiss = dismiss
        let options = SampleRepairDefaults(editor.defaults)
        _repair = State(initialValue: SampleRepair(source: editor.clip, frame: editor.position, channel: editor.selectedChannels.first ?? 0))
        _length = State(initialValue: options.length)
        _threshold = State(initialValue: options.threshold)
        _context = State(initialValue: AuditionContext(.sample, editor.defaults).source == .standard ? options.context : -1)
        _span = State(initialValue: options.span)
        _fitted = State(initialValue: options.fitted)
        _preview = State(initialValue: EditPreviewPlayer(defaults: editor.defaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                header
                SampleGraph(repair: $repair, span: span, fitted: fitted, validate: validate)
                HStack {
                    Text("Dashed original · Solid repair · Drag to draw")
                    Spacer()
                    Text("← → Frame    ↑ ↓ Channel    − + Adjust sample")
                }.font(.callout).foregroundStyle(.secondary)
                sampleControls
                HStack {
                    Text("Original  \(String(repair.original))")
                    Text("Proposed  \(repair.parsed.map { String($0) } ?? "Invalid")")
                    Spacer()
                    let count = repair.changedFrames
                    Text(count == 1 ? "1 frame changed" : "\(count) frames changed")
                }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                interpolation
                Divider()
                playback
            }.disabled(busy)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(repair.error ?? preview.issue ?? message)
                    .foregroundStyle(repair.error == nil ? Color.secondary : Color.primary).lineLimit(2)
                Spacer()
                Button("Cancel") { job?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { process(.apply) }.disabled(busy || !repair.hasChanges)
            }
        }.padding(18).onDisappear { job?.cancel(); preview.stop() }
    }

    private var header: some View {
        HStack {
            Text("Sample Editor").font(.title2.bold())
            Spacer()
            Picker("Channel", selection: Binding(get: { channel }, set: { next in
                if validate() { repair.move(channel: next) }
            })) {
                ForEach(0..<repair.patch.source.channelCount, id: \.self) { Text(String($0 + 1)) }
            }.fixedSize().accessibilityIdentifier("Channel")
            Picker("View", selection: $span) {
                ForEach(SampleRepairDefaults.spans, id: \.self) { Text("\($0) frames") }
            }.fixedSize().accessibilityIdentifier("View")
            Picker("Scale", selection: $fitted) {
                Text("Full scale").tag(false)
                Text("Fit samples").tag(true)
            }.fixedSize().accessibilityIdentifier("Scale")
        }
    }

    private var sampleControls: some View {
        HStack {
            Button("Previous") { move(frame - 1) }.disabled(frame == 0)
            Text("Frame")
            TextField("Frame", value: Binding(get: { frame }, set: { move($0) }),
                      format: .number.grouping(.never)).frame(width: 118).shortcutField("Frame")
            Button("Next") { move(frame + 1) }.disabled(frame == repair.last)
            Spacer()
            Text("Sample")
            TextField("Sample", text: $repair.input).frame(width: 185).focused($editingValue)
                .shortcutField("Sample").onSubmit { validate() }
            Button("Set Value") { validate() }
        }
    }

    private var interpolation: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Repair frames")
                TextField("Repair frames", value: $length, format: .number.grouping(.never))
                    .frame(width: 56).shortcutField("Repair frames")
                Stepper("Repair length", value: $length, in: 1...8192).labelsHidden().accessibilityIdentifier("Repair length")
                Button("Interpolate") {
                    if validate() { repair.interpolate(length: length) }
                }.disabled(!canInterpolate || !(1...8192).contains(length))
                Spacer()
                Text("Minimum jump")
                TextField("Minimum jump", value: $threshold, format: .number).frame(width: 76).shortcutField("Minimum jump")
                Button("Previous Jump") { search(backwards: true) }.disabled(threshold <= 0 || !threshold.isFinite || frame <= 1)
                Button("Find Next Jump") { search() }.disabled(threshold <= 0 || !threshold.isFinite || frame == repair.last)
            }
            Group {
                if !(1...8192).contains(length) { Text("Enter a length from 1 to 8192 frames.") }
                else if !canInterpolate { Text("Interpolation needs one unchanged frame on each side of the repair.") }
                else { Text("Interpolate frames \(frame) through \(frame + length - 1) between frames \(frame - 1) and \(frame + length).") }
            }.font(.callout).foregroundStyle(.secondary)
        }
    }

    private var playback: some View {
        HStack {
            Picker("Context", selection: $context) {
                Text("Settings").tag(-1.0)
                ForEach(SampleRepairDefaults.durations, id: \.self) { Text("\($0.formatted()) s") }
            }.fixedSize().accessibilityIdentifier("Context")
            Button("Play Original") { if validate() { listen(repair.patch.source) } }
            Button("Play Repair") { process(.preview) }.disabled(!repair.hasChanges)
            Button("Difference") { process(.difference) }.disabled(!repair.hasChanges)
                .helpTag("Hear only the change in the current passage.")
            Button("Stop") { preview.stop() }
            Spacer()
            Button("Undo") { if validate() { repair.undo() } }.disabled(!repair.canUndo)
            Button("Redo") { if validate() { repair.undo(redo: true) } }.disabled(!repair.canRedo)
            Button("Revert All") { if validate() { repair.revert() } }.disabled(!repair.hasChanges)
        }
    }

    @discardableResult private func validate() -> Bool {
        guard !busy else { return false }
        message = ""
        preview.issue = nil
        guard repair.commit() else {
            editingValue = true
            if let error = repair.error { editor.speech.speak(error) }
            return false
        }
        return true
    }

    private func move(_ next: Int) {
        if validate() { repair.move(frame: next) }
    }

    private func search(backwards: Bool = false) {
        guard validate() else { return }
        job = Task {
            defer { job = nil }
            let next = backwards
                ? try? await repair.patch.previousJump(before: frame, channel: channel, threshold: threshold)
                : try? await repair.patch.nextJump(after: frame, channel: channel, threshold: threshold)
            guard !Task.isCancelled else { return }
            if let next { repair.move(frame: next) }
            else {
                message = "No further jumps on this channel."
                editor.speech.speak(message)
            }
        }
    }

    private func listen(_ clip: AudioClip) {
        let settings = AuditionContext(.sample, editor.defaults)
        let finish = frame + min(max(1, min(8192, length)), clip.frameCount - frame)
        let span = settings.span(around: frame..<finish, in: 0..<clip.frameCount, rate: clip.sampleRate,
                                 override: context < 0 ? nil : context)
        preview.play(clip, range: span.range, loop: settings.loop, pause: settings.pause)
        message = span.message ?? ""
    }

    private func process(_ action: Action) {
        guard validate(), !repair.patch.edits.isEmpty else { return }
        preview.stop()
        job = Task {
            defer { job = nil }
            do {
                let output = try await repair.patch.render(difference: action == .difference)
                try Task.checkCancellation()
                if action != .apply { listen(output); return }
                guard editor.clip.sampleIdentity == repair.patch.source.sampleIdentity, !editor.isBusy else {
                    message = "The sound changed. Reopen the Sample Editor."
                    return
                }
                editor.change(to: output, playhead: frame, selected: editor.selection, name: "Edit Samples")
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}

/// Freeze the vertical scale during a stroke. Fitting it on every pointer
/// event would move the amplitude under the user's pencil.
private struct SampleGraph: View {
    @Binding var repair: SampleRepair
    let span: Int
    let fitted: Bool
    let validate: () -> Bool
    @State private var lastPoint: (Int, Double)?
    @State private var dragScale: Double?
    @FocusState private var focused: Bool

    var body: some View {
        let start = max(0, min(repair.frame - span / 2, repair.last + 1 - span))
        let range = start..<min(repair.last + 1, start + span)
        let source = repair.patch.source
        let block = source.interleaved(range)
        let original = range.map { block[($0 - start) * source.channelCount + repair.channel] }
        let proposed = range.enumerated().map { index, frame in
            repair.patch.edits[frame * source.channelCount + repair.channel] ?? original[index]
        }
        let peak = (original + proposed).map(abs).max() ?? 1
        let scale = dragScale ?? (fitted && peak > 0 ? peak : 1)
        return GeometryReader { geometry in
            let size = geometry.size
            let step = (size.width - 112) / CGFloat(max(1, range.count - 1))
            let mid = (size.height - 20) / 2
            let height = max(1, mid - 12)
            Canvas { context, size in
                for value in Set([0.0, scale, -scale, 1, -1]).sorted() where abs(value) <= scale {
                    if abs(value) == 1, scale > 1, height * (1 - 1 / scale) < 15 { continue }
                    let y = mid - value / scale * height
                    let line = CGRect(x: 50, y: y, width: size.width - 93, height: 1)
                    context.fill(Path(line), with: .color(.secondary.opacity(value == 0 ? 0.8 : 0.4)))
                    let label = Text(String(format: "%.3g", value)).font(.caption.monospacedDigit())
                    context.draw(label, at: CGPoint(x: 46, y: y), anchor: .trailing)
                }
                let cursor = 56 + CGFloat(repair.frame - start) * step
                context.fill(Path(CGRect(x: cursor - 1, y: 2, width: 2, height: size.height - 22)), with: .color(.orange))
                let digits = String(range.upperBound).count
                let spacing = max(1, (range.count - 1) / max(1, Int((size.width - 112) / CGFloat(digits * 10 + 26))))
                var previousX = -CGFloat.infinity
                for index in stride(from: 0, to: range.count, by: spacing) {
                    let x = 56 + CGFloat(index) * step
                    guard x - previousX > CGFloat(digits * 8 + 8) else { continue }
                    previousX = x
                    context.fill(Path(CGRect(x: x, y: size.height - 27, width: 1, height: 6)), with: .color(.secondary))
                    context.draw(Text(String(start + index)).font(.caption.monospacedDigit()), at: CGPoint(x: x, y: size.height - 11))
                }
                for trace in [original, proposed].indices {
                    var path = Path()
                    let points = trace == 0 ? original : proposed
                    for (index, value) in points.enumerated() {
                        let y = max(-1, min(1, value / scale))
                        let point = CGPoint(x: 56 + CGFloat(index) * step, y: mid - y * height)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        if trace == 1 {
                            let changed = value != original[index]
                            let dot = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                            context.fill(changed ? Path(dot) : Path(ellipseIn: dot), with: .color(changed ? .orange : .primary))
                            if abs(value) > scale {
                                context.draw(Text(value > 0 ? "▲" : "▼").font(.caption2), at: CGPoint(x: point.x, y: value > 0 ? 5 : 2 * mid - 5))
                            }
                        }
                    }
                    context.stroke(path, with: .color(trace == 0 ? .secondary : .accentColor),
                                   style: StrokeStyle(lineWidth: 1.6, dash: trace == 0 ? [4, 3] : []))
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if lastPoint == nil {
                    guard drag.startLocation.x >= 50, drag.startLocation.x <= size.width - 50,
                          drag.startLocation.y <= size.height - 22, validate() else { return }
                    focused = true
                    dragScale = scale
                }
                let index = max(0, min(range.count - 1, Int(((drag.location.x - 56) / step).rounded())))
                let end = start + index
                let value = scale * max(-1, min(1, (mid - drag.location.y) / height))
                repair.draw(to: end, value: value, from: lastPoint)
                lastPoint = (end, value)
            }.onEnded { _ in
                if let lastPoint { repair.endStroke(at: lastPoint.0) }
                lastPoint = nil
                dragScale = nil
            })
        }.frame(minHeight: 138).focusable().focused($focused).accessibilityElement(children: .ignore)
            .accessibilityIdentifier("Sample graph")
            .accessibilityLabel("Sample graph")
            .background {
                ShortcutFocus(name: "Sample graph", focused: $focused, adjust: adjust)
            }
            .accessibilityValue("Frame \(repair.frame), channel \(repair.channel + 1), original \(String(repair.original)), proposed \(repair.input)")
            .onMoveCommand { direction in
                guard validate() else { return }
                switch direction {
                case .left: repair.move(frame: repair.frame - 1)
                case .right: repair.move(frame: repair.frame + 1)
                case .up: repair.move(channel: repair.channel - 1)
                case .down: repair.move(channel: repair.channel + 1)
                default: break
                }
            }
            .onKeyPress(keys: ["-", "+", "="]) { key in
                adjust(key.key == "-" ? -1 : 1)
                return .handled
            }
            .accessibilityAdjustableAction { direction in adjust(direction == .increment ? 1 : -1) }
    }

    private func adjust(_ direction: Double) {
        guard validate() else { return }
        repair.input = String(repair.value + direction / 32768)
        repair.commit()
    }
}
