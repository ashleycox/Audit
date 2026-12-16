import SwiftUI

struct TimelineCrossfadeSheet: View {
    private enum Unit: String, CaseIterable {
        case milliseconds = "Milliseconds"
        case frames = "Sample frames"

        func duration(_ frames: Int, rate: Double) -> String {
            switch self {
            case .milliseconds:
                (Double(frames) / rate * 1_000).formatted(.number.grouping(.never).precision(.fractionLength(0...9)))
            case .frames:
                String(frames)
            }
        }

        func frameCount(_ text: String, rate: Double) -> Int? {
            switch self {
            case .milliseconds:
                guard let value = ProcessingNumber.parse(text), value > 0 else { return nil }
                // Convert milliseconds to a whole sample-frame count using the current project rate
                // before checking the join's allowed overlap.
                return Int(exactly: (value / 1_000 * rate).rounded())
            case .frames:
                return Int(text)
            }
        }
    }

    static let scope = "Crossfade at Cut"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("crossfade.units", "Units", "Activate"),
        ("crossfade.duration", "Duration", "Focus"),
        ("processing.reset.crossfade.duration", "Reset Duration", "Activate"),
        ("crossfade.curve", "Curve", "Activate"),
        ("crossfade.preview", "Preview", "Activate"),
        ("crossfade.stopPreview", "Stop Preview", "Activate"),
        ("crossfade.cancel", "Cancel", "Activate"),
        ("crossfade.apply", "Apply", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    let session: TimelineSession
    let draft: TimelineCrossfadeDraft
    @Environment(\.dismiss) private var dismiss
    @FocusState private var durationFocused: Bool
    @State private var unit: Unit = .milliseconds
    @State private var duration: String
    @State private var equalPower: Bool
    private let requested: Int
    private let startingFrames: Int
    @State private var applyFailed = false

    init(session: TimelineSession, draft: TimelineCrossfadeDraft) {
        self.session = session
        self.draft = draft
        let preferences = FadeDefaults(defaults: session.defaults)
        _equalPower = State(initialValue: preferences.timelinePower)
        requested = draft.initialFrames ?? max(2, Int((session.rate * preferences.timelineOverlap).rounded()))
        startingFrames = min(draft.join.maximumFrames, max(draft.join.minimumFrames, requested))
        let initial = preferences.shorten ? startingFrames : requested
        _duration = State(initialValue: Unit.milliseconds.duration(initial, rate: session.rate))
    }

    private var frames: Int? {
        guard let value = unit.frameCount(duration, rate: session.rate), draft.join.overlap(frames: value) != nil else { return nil }
        return value
    }

    private var limits: String {
        let minimum = unit.duration(draft.join.minimumFrames, rate: session.rate)
        let maximum = unit.duration(draft.join.maximumFrames, rate: session.rate)
        return minimum == maximum ? minimum : "\(minimum) to \(maximum)"
    }

    private var message: String? {
        if applyFailed || !session.canApplyCrossfade(draft) { return "The cut changed. Close this sheet and try again." }
        if frames == nil { return nil }
        if let error = session.crossfadePreviewError { return error }
        if !session.canPreviewCrossfade(draft) { return "This track is muted or excluded by solo. Include it in the mix to preview the crossfade." }
        if session.previewingCrossfade { return session.status }
        if requested > draft.join.maximumFrames, frames == draft.join.maximumFrames {
            return "Shortened from \(requested) to \(draft.join.maximumFrames) frames to fit the two adjacent clips."
        }
        if requested < draft.join.minimumFrames, frames == draft.join.minimumFrames {
            return "The existing fades require at least \(draft.join.minimumFrames) frames."
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.scope).font(.headline)
            Text(draft.trackName).foregroundStyle(.secondary)
            Form {
                Picker("Units", selection: $unit) {
                    ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("crossfade.units")
                .onChange(of: unit) { previous, current in
                    if let value = previous.frameCount(duration, rate: session.rate) {
                        duration = current.duration(value, rate: session.rate)
                    }
                }
                LabeledContent("Duration") {
                    HStack {
                        TextField("Duration", text: $duration)
                            .labelsHidden().accessibilityLabel("Duration")
                            .shortcutField("crossfade.duration")
                            .accessibilityHint("Enter a value from \(limits) in \(unit.rawValue.lowercased()).")
                            .focused($durationFocused)
                        ParameterReset(label: "Duration", id: "crossfade.duration", changed: frames != startingFrames) {
                            duration = unit.duration(startingFrames, rate: session.rate)
                        }
                    }
                }
                if frames == nil {
                    EffectDependencyWarning(text: "Enter a duration within the available range.").font(.callout)
                }
                LabeledContent("Available duration", value: limits)
                Picker("Curve", selection: $equalPower) {
                    Text("Equal gain").tag(false)
                    Text("Equal power").tag(true)
                }.accessibilityIdentifier("crossfade.curve")
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Preview") { if let frames { session.previewCrossfade(draft, frames: frames, equalPower: equalPower) } }
                    .accessibilityIdentifier("crossfade.preview")
                    .disabled(frames == nil || !session.canPreviewCrossfade(draft) || session.previewingCrossfade)
                Button("Stop Preview") { session.stopCrossfadePreview() }
                    .accessibilityIdentifier("crossfade.stopPreview")
                    .disabled(!session.previewingCrossfade)
                Spacer()
                Button("Cancel") { dismiss() }
                    .accessibilityIdentifier("crossfade.cancel")
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let frames else { return }
                    if session.applyCrossfade(draft, frames: frames, equalPower: equalPower) { dismiss() }
                    else { applyFailed = true }
                }
                .accessibilityIdentifier("crossfade.apply")
                .keyboardShortcut(.defaultAction)
                .disabled(frames == nil || !session.canApplyCrossfade(draft))
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        .shortcutScope(Self.scope)
        .onAppear { durationFocused = true }
        .onChange(of: equalPower) { session.stopCrossfadePreview() }
        .onChange(of: frames) { _, _ in session.stopCrossfadePreview() }
        .onDisappear { session.stopCrossfadePreview() }
    }
}
