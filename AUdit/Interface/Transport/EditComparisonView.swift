import SwiftUI

extension SelectionEndsTarget {
    var editor: AnyObject {
        switch self {
        case .waveform(let session): session
        case .project(let session): session
        }
    }

    var canCompareCurrentSelection: Bool {
        !selection.isEmpty && selection.lowerBound >= 0 && selection.upperBound <= frames &&
            selection.count < frames && canPerform(.deleteSelection)
    }

    var showsEditComparison: Bool {
        get {
            switch self {
            case .waveform(let session): session.showsEditComparison
            case .project(let session): session.showsEditComparison
            }
        }
        nonmutating set {
            switch self {
            case .waveform(let session): session.showsEditComparison = newValue
            case .project(let session): session.showsEditComparison = newValue
            }
        }
    }

    var comparisonKey: EditComparisonView.Key {
        switch self {
        case .waveform(let session):
            return .init(revision: session.clip.sampleIdentity, generation: session.waveformRevision, selection: selection,
                         tracks: [], channels: session.selectedChannels, enabled: canCompareCurrentSelection)
        case .project(let session):
            return .init(revision: session.revision, generation: 0, selection: selection,
                         tracks: session.selectedTracks, channels: [], enabled: canCompareCurrentSelection)
        }
    }

    func comparisonRequest(ripple: Bool) -> EditComparison.Request {
        let context = AuditionContext(.comparison, defaults).frames(rate: rate)
        let source: EditComparison.Source
        let unavailable: Set<PluginDescriptor>
        switch self {
        case .waveform(let session):
            source = .waveform(session.clip, channels: session.selectedChannels)
            unavailable = []
        case .project(let session):
            source = .project(session.project, tracks: session.selectedTracks)
            unavailable = session.unavailablePlugins
        }
        let threshold = defaults.object(forKey: PreviewMeasurements.joinKey) as? Double ?? -24
        return .init(source: source, selection: selection, ripple: ripple, before: context.before, after: context.after,
                     unavailablePlugins: unavailable,
                     measureLoudness: defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true,
                     joinThreshold: threshold.isFinite ? min(0, max(-80, threshold)) : -24)
    }

    func stopPlayback() {
        switch self {
        case .waveform(let session):
            if session.canPerform(.stop) { session.halt(at: session.audiblePosition) }
        case .project(let session): session.halt()
        }
    }

    // A prepared comparison is a snapshot. Recheck the source and selection before
    // committing, since the document could have changed during audition or measurement.
    func apply(_ candidate: EditComparison.Candidate, preparedFrom source: EditComparison.Source,
               at frame: Int, action: String) -> Bool {
        guard canCompareCurrentSelection else { return false }
        switch (self, candidate, source) {
        case (.waveform(let session), .waveform(let output), .waveform(let original, _)):
            guard session.clip.sampleIdentity == original.sampleIdentity,
                  session.clip.cuePoints == original.cuePoints,
                  session.clip.namedRanges == original.namedRanges else { return false }
            let join = min(frame, output.frameCount)
            let retained = max(0, selection.count - (original.frameCount - output.frameCount))
            session.change(to: output, playhead: join, selected: join..<join, name: action, family: .deletion,
                           changedRange: join..<min(output.frameCount, join + retained))
            return true
        case (.project(let session), .project(let project), .project):
            guard session.commit(project, action: action) else { return false }
            let join = min(frame, session.duration)
            session.selection = join..<join
            session.seek(join)
            return true
        default: return false
        }
    }
}

extension View {
    func editComparison(target: SelectionEndsTarget) -> some View {
        modifier(EditComparisonLayout(target: target))
    }
}

private struct EditComparisonLayout: ViewModifier {
    let target: SelectionEndsTarget

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let docked = geometry.size.width >= 900 && geometry.size.height >= 420
            HStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if docked && target.showsEditComparison {
                    Divider()
                    EditComparisonView(target: target).frame(width: 352)
                }
            }
            .sheet(isPresented: Binding(get: { !docked && target.showsEditComparison },
                                        set: { if !$0 && !docked { target.showsEditComparison = false } })) {
                EditComparisonView(target: target).frame(width: 410, height: 470)
            }
        }
    }
}

struct EditComparisonView: View {
    struct Key: Hashable {
        let revision: UUID
        let generation: UInt64
        let selection: Range<Int>
        let tracks: Set<UUID>
        let channels: [Int]
        let enabled: Bool
    }

    private enum Mode: String {
        case original = "Original", proposed = "Proposed", left = "Left context", right = "Right context"
        case difference = "Difference"
    }
    private struct RequestKey: Hashable { let edit: Key; let ripple: Bool }
    nonisolated static let scope = "Compare Edit"
    static let shortcutTargets = Set([
        ("ripple", "Close Gap"), ("crossfade", "Use Short Crossfade"), ("original", "Play Original"),
        ("left", "Left Context"), ("right", "Right Context"), ("difference", "Difference"),
        ("previous", "Previous Suspect"), ("next", "Next Suspect"), ("undoNudge", "Undo Nudge"),
        ("startEarlier", "Start Earlier"), ("startLater", "Start Later"),
        ("finishEarlier", "Finish Earlier"), ("finishLater", "Finish Later"),
        ("proposed", "Play Proposed"), ("stop", "Stop"), ("apply", "Apply Edit"), ("close", "Close")
    ].map { ShortcutTarget(kind: "control", context: scope, name: "compareEdit." + $0.0, action: "Activate", label: $0.1) })

    let target: SelectionEndsTarget
    @AppStorage("closeGapAfterDelete") private var closesGap = true
    @State private var gapOverride: Bool?
    @State private var playback: AuditionPlayback
    @State private var original: Key?
    @State private var edits: [Range<Int>] = []
    @State private var lastReviewed: Range<Int>?
    @State private var searching: Task<Void, Never>?

    init(target: SelectionEndsTarget) {
        self.target = target
        _playback = State(initialValue: AuditionPlayback(AudioTransport(defaults: target.defaults)))
    }
    @State private var prepared: (RequestKey, EditComparison.Source, EditComparison)?
    @State private var problem: String?
    @State private var useCrossfade = false
    @State private var mode: Mode?
    private let display = EditorDisplay()

    var body: some View {
        let key = RequestKey(edit: target.comparisonKey, ripple: gapOverride ?? closesGap)
        let comparison = prepared.flatMap { $0.0 == key ? $0.2 : nil }
        let variant = comparison.map { useCrossfade ? ($0.crossfade ?? $0.cut) : $0.cut }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close", systemImage: "xmark") { cancelReview(); target.showsEditComparison = false }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("compareEdit.close")
            }.padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(target.targetDescription).font(display.font.weight(.medium))
                    if key.edit.enabled {
                        selectionEnds
                        reviewControls
                        Toggle("Close Gap", isOn: Binding(get: { gapOverride ?? closesGap }, set: { gapOverride = $0 }))
                            .accessibilityIdentifier("compareEdit.ripple")
                        if comparison?.crossfade != nil {
                            Toggle("Use Short Crossfade", isOn: $useCrossfade)
                                .accessibilityIdentifier("compareEdit.crossfade")
                                .onChange(of: useCrossfade) { stop() }
                        }
                        if let comparison, let variant {
                            auditions(comparison, variant: variant)
                            measurements(variant, originalDuration: comparison.originalDuration)
                        } else if let problem {
                            Text(problem).foregroundStyle(.secondary).textSelection(.enabled)
                        } else {
                            ProgressView("Preparing comparison…")
                        }
                    } else {
                        Text("Mark a passage you can cut to compare the edit.")
                            .foregroundStyle(.secondary)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            Button("Apply Edit") {
                guard let (current, original, _) = prepared, current == key,
                      current.edit == target.comparisonKey, let variant else { return }
                stop()
                let action = variant.crossfadeFrames == nil ? (key.ripple ? "Delete" : "Replace with Silence") : "Cut with Crossfade"
                let frame = key.edit.selection.lowerBound - (variant.shiftedFrames - (key.ripple ? key.edit.selection.count : 0))
                if target.apply(variant.candidate, preparedFrom: original, at: frame, action: action) {
                    self.original = nil
                    target.showsEditComparison = false
                } else {
                    prepared = nil
                    problem = "The edit target changed. Close and reopen Compare Edit."
                }
            }
            .disabled(variant == nil)
            .accessibilityIdentifier("compareEdit.apply")
            .padding(12)
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.scope)
        .shortcutScope(Self.scope)
        // Changing the target or comparison parameters cancels preparation. Build both
        // choices from the same captured request so differences remain attributable to the
        // edit.
        .task(id: key) {
            stop()
            problem = nil
            prepared = nil
            guard key.edit.enabled else { return }
            if original?.revision != key.edit.revision || original?.generation != key.edit.generation ||
                original?.tracks != key.edit.tracks || original?.channels != key.edit.channels || lastReviewed != key.edit.selection {
                original = key.edit
                edits.removeAll()
                lastReviewed = key.edit.selection
            }
            let request = target.comparisonRequest(ripple: key.ripple)
            do {
                let result = try await EditComparison.prepare(request)
                try Task.checkCancellation()
                if key.edit == target.comparisonKey { prepared = (key, request.source, result) }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
        .task(id: mode) {
            guard mode != nil else { return }
            while playback.player.isRunning {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            if !Task.isCancelled { stop() }
        }
        .onChange(of: useCrossfade) { stop() }
        .onDisappear { cancelReview() }
    }

    private var selectionEnds: some View {
        let range = target.selection
        let source = target.audio
        return HStack(spacing: 8) {
            boundary("Start", frame: range.lowerBound, isStart: true, range: range, source: source)
            boundary("Finish", frame: range.upperBound, isStart: false, range: range, source: source)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection boundaries")
    }

    private func boundary(_ label: String, frame: Int, isStart: Bool, range: Range<Int>,
                          source: SelectionEndWaveform.Source) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold))
            Text(EditorTime.string(frame: frame, rate: target.rate)).font(display.timeFont)
            Text("Frame \(frame.formatted())").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            SelectionEndWaveform(source: source, context: target.context(around: frame, seconds: 0.25),
                                 selection: range, boundary: frame, start: isStart, centred: true)
            HStack {
                nudge(isStart ? .nudgeStartEarlier : .nudgeFinishEarlier, earlier: true, start: isStart)
                nudge(isStart ? .nudgeStartLater : .nudgeFinishLater, earlier: false, start: isStart)
            }
        }.accessibilityElement(children: .contain)
    }

    private func auditions(_ comparison: EditComparison, variant: EditComparison.Variant) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Play Original") { play(.original, original: comparison.original, proposed: variant.preview) }
                    .disabled(comparison.original.audio.frameCount == 0)
                    .accessibilityIdentifier("compareEdit.original")
                Button("Play Proposed") { play(.proposed, original: comparison.original, proposed: variant.preview) }
                    .disabled(variant.preview.audio.frameCount == 0)
                    .accessibilityIdentifier("compareEdit.proposed")
                Button("Stop") { stop() }
                    .disabled(mode == nil && searching == nil)
                    .accessibilityIdentifier("compareEdit.stop")
            }
            HStack {
                Button("Left") { play(.left, original: comparison.original, proposed: variant.preview) }
                    .disabled(variant.preview.entry == 0)
                    .accessibilityLabel("Left Context").accessibilityIdentifier("compareEdit.left")
                Button("Right") { play(.right, original: comparison.original, proposed: variant.preview) }
                    .disabled(variant.preview.exit == variant.preview.audio.frameCount)
                    .accessibilityLabel("Right Context").accessibilityIdentifier("compareEdit.right")
                Button("Difference") {
                    if let difference = variant.difference { listen(.difference, audio: difference) }
                }.disabled(variant.difference == nil)
                    .accessibilityIdentifier("compareEdit.difference")
                    .helpTag("Hear original minus proposed audio when both versions share the same time scale.")
            }
            if let mode { Text(mode.rawValue + " audition").foregroundStyle(.secondary) }
            let requested = AuditionContext(.comparison, target.defaults).frames(rate: target.rate)
            if variant.preview.entry < requested.before || variant.preview.audio.frameCount - variant.preview.exit < requested.after {
                Text("Context shortened at the file edge.").font(.callout).foregroundStyle(.secondary)
            }
            if searching != nil { ProgressView("Checking joins…") }
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comparison playback")
    }

    private func measurements(_ variant: EditComparison.Variant, originalDuration: Int) -> some View {
        let result = variant.measurements
        let peak = result.joins.flatMap(\.differences).compactMap { $0 }.max()
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Frames removed", value: variant.shiftedFrames.formatted())
            LabeledContent("Original duration", value: EditorTime.string(frame: originalDuration, rate: target.rate))
            LabeledContent("Proposed duration", value: EditorTime.string(frame: variant.candidate.duration, rate: target.rate))
            if variant.shiftedFrames > 0 {
                LabeledContent("Later target audio moves earlier", value: EditorTime.string(frame: variant.shiftedFrames, rate: target.rate))
            }
            if let frames = variant.crossfadeFrames {
                LabeledContent("Crossfade", value: EditorTime.string(frame: frames, rate: target.rate))
            }
            if let peak {
                let warning = peak >= pow(10, result.joinThreshold / 20)
                LabeledContent(warning ? "Possible abrupt join" : "Largest join change", value: decibels(peak))
            }
            ForEach(Array(zip(result.original.channels, result.processed.channels).enumerated()), id: \.offset) { index, levels in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Channel \(index + 1)").font(.subheadline.weight(.medium))
                    LabeledContent("Peak", value: "\(decibels(levels.0.peak)) to \(decibels(levels.1.peak))")
                    LabeledContent("RMS", value: "\(decibels(levels.0.rms)) to \(decibels(levels.1.rms))")
                }
            }
            if let before = result.original.loudness, let after = result.processed.loudness {
                LabeledContent("Integrated loudness", value: "\(level(before)) to \(level(after)) LUFS")
            }
        }
        .font(.callout)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Edit measurements")
    }

    private func level(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
    private func decibels(_ amplitude: Double) -> String { (amplitude > 0 ? level(20 * log10(amplitude)) : "−∞") + " dBFS" }

    private func play(_ next: Mode, original: EditComparison.Preview, proposed: EditComparison.Preview) {
        switch next {
        case .original: listen(next, audio: original.audio)
        case .proposed: listen(next, audio: proposed.audio)
        case .left: listen(next, audio: proposed.audio.sliced(0..<proposed.entry))
        case .right: listen(next, audio: proposed.audio.sliced(proposed.exit..<proposed.audio.frameCount))
        case .difference: break
        }
    }

    private func listen(_ next: Mode, audio: AudioClip) {
        // Every comparison starts at the same distance from its join and
        // uses the source gain. Never carry over a timer from another pass.
        stop()
        target.stopPlayback()
        do {
            try EditAuditions.shared.start(audio, with: playback, for: target.editor,
                                           context: AuditionContext(.comparison, target.defaults))
            mode = next
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private var reviewControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button("Previous Suspect") { findSuspect(forward: false) }.accessibilityIdentifier("compareEdit.previous")
                Button("Next Suspect") { findSuspect(forward: true) }.accessibilityIdentifier("compareEdit.next")
            }.disabled(searching != nil || !target.canAdjust)
            Button("Undo Nudge") {
                if let range = edits.popLast() { visit(range) }
            }.accessibilityIdentifier("compareEdit.undoNudge").disabled(edits.isEmpty || !target.canAdjust)
            if let original {
                let start = target.selection.lowerBound - original.selection.lowerBound
                let finish = target.selection.upperBound - original.selection.upperBound
                Text("Start \(start.formatted(.number.sign(strategy: .always()))) · Finish \(finish.formatted(.number.sign(strategy: .always()))) frames")
                    .font(.caption.monospacedDigit())
            }
        }
    }

    private func nudge(_ command: EditorCommand, earlier: Bool, start: Bool) -> some View {
        let edge = start ? "start" : "finish"
        let title = earlier ? "Earlier" : "Later"
        let visible = target.context(around: start ? target.selection.lowerBound : target.selection.upperBound, seconds: 0.25)
        let next = target.nudged(using: command, visible: visible)
        return Button(title, systemImage: earlier ? "chevron.left" : "chevron.right") {
            edits.append(target.selection)
            visit(next)
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(edge.capitalized + " " + title)
        .accessibilityIdentifier("compareEdit." + edge + title)
        .disabled(!target.canAdjust || next == target.selection || next.isEmpty || next.count == target.frames)
    }

    private func visit(_ range: Range<Int>) {
        stop()
        lastReviewed = range
        switch target {
        case .waveform(let session): session.select(range)
        case .project(let session): session.selection = range
        }
    }

    private func findSuspect(forward: Bool) {
        stop()
        let key = target.comparisonKey
        let request = target.comparisonRequest(ripple: gapOverride ?? closesGap)
        let prior = edits + [original?.selection].compactMap { $0 }
        searching = Task {
            defer { if !Task.isCancelled { searching = nil } }
            do {
                let found = try await EditComparison.suspect(request, nearby: prior, forward: forward, crossfade: useCrossfade)
                try Task.checkCancellation()
                guard key == target.comparisonKey else { return }
                if let found { visit(found) }
                else { problem = "No other abrupt join in named ranges, marker pairs or earlier nudges." }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private func cancelReview() {
        stop()
        if let original, original.revision == target.comparisonKey.revision, original.generation == target.comparisonKey.generation,
           lastReviewed == target.selection, target.selection != original.selection { visit(original.selection) }
        original = nil
        edits.removeAll()
    }

    private func stop() {
        searching?.cancel()
        searching = nil
        EditAuditions.shared.stop(using: playback)
        mode = nil
    }
}
