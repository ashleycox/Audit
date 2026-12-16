import SwiftUI

@MainActor enum SelectionEndsTarget {
    case waveform(EditorSession)
    case project(TimelineSession)

    var frames: Int {
        switch self {
        case .waveform(let session): session.clip.frameCount
        case .project(let session): session.duration
        }
    }

    var rate: Double {
        switch self {
        case .waveform(let session): session.clip.sampleRate
        case .project(let session): session.rate
        }
    }

    var selection: Range<Int> {
        switch self {
        case .waveform(let session): session.selection
        case .project(let session): session.selection
        }
    }

    var defaults: UserDefaults {
        switch self {
        case .waveform(let session): session.defaults
        case .project(let session): session.defaults
        }
    }

    var canAdjust: Bool { canPerform(.setSelection) && frames > 0 }
    var canAudition: Bool { canAdjust && canPerform(.play) }

    func canPerform(_ command: EditorCommand) -> Bool {
        switch self {
        case .waveform(let session): session.canPerform(command)
        case .project(let session): session.canPerform(command)
        }
    }

    func perform(_ command: EditorCommand) {
        guard canPerform(command) else { return }
        switch self {
        case .waveform(let session): session.perform(command)
        case .project(let session): session.perform(command)
        }
    }

    // Build the context in document frames and trim it to the portion that exists at either
    // edge of the document.
    func context(around boundary: Int, seconds: Double) -> Range<Int> {
        let frame = min(frames, max(0, boundary))
        guard frames > 0, seconds.isFinite, seconds > 0 else { return frame..<frame }
        let requested = (rate * seconds).rounded()
        let span = requested < Double(frames) ? max(1, Int(requested)) : frames
        return (frame - min(frame, span))..<(frame + min(frames - frame, span))
    }

    func nudged(using command: EditorCommand, visible: Range<Int>) -> Range<Int> {
        let distance = NavigationDistance.fineEdge.frames(visible: visible.count, rate: rate, defaults: defaults)
        return command.nudged(selection.clamped(to: 0..<frames), by: distance, limit: frames)
    }

    func nudge(_ command: EditorCommand, visible: Range<Int>) {
        guard canAdjust else { return }
        switch self {
        case .waveform(let session): session.nudgeSelection(command, visibleFrames: visible.count)
        case .project(let session): session.nudgeSelection(command, visibleFrames: visible.count)
        }
    }

    // Use the same range checks as the displayed boundary controls. A document could have
    // changed after the visible excerpt was computed.
    func audition(_ range: Range<Int>) {
        guard canAudition, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= frames else { return }
        let settings = AuditionContext(.ends, defaults)
        let sequence = try? settings.sequence(for: range, rate: rate)
        switch self {
        case .waveform(let session):
            session.play(rate: session.navigation.normalRate, from: range.lowerBound, until: range.upperBound, sequence: sequence)
        case .project(let session):
            session.play(1, from: range.lowerBound, until: range.upperBound, sequence: sequence)
        }
    }

    var audio: SelectionEndWaveform.Source {
        switch self {
        case .waveform(let session): .clip(session.clip, channels: session.selectedChannels)
        case .project(let session): .mix(session.project, session.revision, unavailable: session.unavailablePlugins, check: session.pluginCheck)
        }
    }
}

struct SelectionEndsView: View {
    static let scope = "Selection Ends"
    static let shortcutTargets = Set([
        ("selectionEnds.context", "Context on Each Side"),
        ("selectionEnds.startEarlier", "Start Earlier"),
        ("selectionEnds.startLater", "Start Later"),
        ("selectionEnds.finishEarlier", "Finish Earlier"),
        ("selectionEnds.finishLater", "Finish Later"),
        ("selectionEnds.playStart", "Audition Start"),
        ("selectionEnds.playFinish", "Audition Finish"),
        ("selectionEnds.previewCut", "Preview Cut"),
        ("selectionEnds.stop", "Stop Playback"),
        ("selectionEnds.close", "Close")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1) })

    let target: SelectionEndsTarget
    @Environment(\.dismiss) private var dismiss
    @State private var contextMilliseconds: Int

    init(target: SelectionEndsTarget) {
        self.target = target
        _contextMilliseconds = State(initialValue: AuditionContext(.ends, target.defaults).source == .standard ? 250 : -1)
    }

    var body: some View {
        let selection = target.selection
        let source = target.audio
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Context on Each Side", selection: $contextMilliseconds) {
                Text("Settings").tag(-1)
                Text("10 ms").tag(10)
                Text("50 ms").tag(50)
                Text("250 ms").tag(250)
                Text("1 second").tag(1_000)
                Text("3 seconds").tag(3_000)
            }.fixedSize().accessibilityIdentifier("selectionEnds.context")
            HStack(alignment: .top, spacing: 12) {
                panel(start: true, boundary: selection.lowerBound, selection: selection, source: source)
                panel(start: false, boundary: selection.upperBound, selection: selection, source: source)
            }
            HStack {
                Button("Preview Cut") { target.perform(.previewCut) }
                    .disabled(!target.canPerform(.previewCut))
                    .accessibilityIdentifier("selectionEnds.previewCut")
                Button("Stop Playback") { target.perform(.stop) }
                    .disabled(!target.canPerform(.stop))
                    .accessibilityIdentifier("selectionEnds.stop")
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("selectionEnds.close")
            }
        }
        .padding(16).frame(minWidth: 408, idealWidth: 520)
        .fixedSize(horizontal: false, vertical: true)
        .shortcutScope(Self.scope)
    }

    private func panel(start: Bool, boundary: Int, selection: Range<Int>, source: SelectionEndWaveform.Source) -> some View {
        let span = AuditionContext(.ends, target.defaults).span(around: boundary..<boundary, in: 0..<target.frames,
            rate: target.rate, override: contextMilliseconds < 0 ? nil : Double(contextMilliseconds) / 1_000)
        let context = span.range
        let earlier: EditorCommand = start ? .nudgeStartEarlier : .nudgeFinishEarlier
        let later: EditorCommand = start ? .nudgeStartLater : .nudgeFinishLater
        let prefix = start ? "Start" : "Finish"
        let identifier = start ? "start" : "finish"
        return VStack(alignment: .leading, spacing: 6) {
            Text(prefix).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(EditorTime.string(frame: boundary, rate: target.rate) + " · " + boundary.formatted())
                .font(.caption.monospacedDigit())
                .accessibilityLabel("\(prefix), \(EditorTime.spoken(boundary, rate: target.rate, units: "seconds", precision: 6)), frame \(boundary.formatted())")
            SelectionEndWaveform(source: source, context: context, selection: selection, boundary: boundary, start: start)
            if let message = span.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                // A boundary control is useful only if that movement changes the current
                // selection. Compare the simulated nudge with the live range.
                Button("Earlier") { target.nudge(earlier, visible: context) }
                    .disabled(!target.canAdjust || target.nudged(using: earlier, visible: context) == selection)
                    .accessibilityLabel(prefix + " Earlier")
                    .accessibilityIdentifier("selectionEnds." + identifier + "Earlier")
                Button("Later") { target.nudge(later, visible: context) }
                    .disabled(!target.canAdjust || target.nudged(using: later, visible: context) == selection)
                    .accessibilityLabel(prefix + " Later")
                    .accessibilityIdentifier("selectionEnds." + identifier + "Later")
            }
            Button("Audition " + prefix, systemImage: "play.fill") { target.audition(context) }
                .disabled(!target.canAudition || context.isEmpty)
                .accessibilityIdentifier("selectionEnds.play" + prefix)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
}
