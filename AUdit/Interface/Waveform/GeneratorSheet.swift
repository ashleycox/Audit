import SwiftUI

struct GeneratorSheet: View {
    let session: EditorSession
    let action: GeneratorAction
    @Environment(\.dismiss) private var dismiss
    @State private var values: SignalGeneratorValues
    @State private var player: any WaveformPlayback
    @State private var preview: Task<Void, Never>?
    @State private var original = false
    @State private var issue: String?
    // A blank seed still varies from one insertion to the next, but a
    // preview and the following insertion share the same random stream.
    @State private var seed = UInt64.random(in: .min ... .max)

    init(session: EditorSession, action: GeneratorAction, previewPlayer: (any WaveformPlayback)? = nil) {
        self.session = session
        self.action = action
        _values = State(initialValue: SignalGeneratorValues(action.isTone ? .tone : .noise, defaults: session.defaults,
                                                             sampleRate: session.clip.sampleRate))
        _player = State(initialValue: previewPlayer ?? AudioTransport(defaults: session.defaults))
    }

    private var signal: GeneratedSignal {
        if action.isTone { return .tone(values.tone) }
        var noise = values.noise
        if noise.seed == nil { noise.seed = seed }
        return .noise(noise)
    }

    private var useSelectionLength: Bool { action.replacesSelection || values.usesSelection(session.selection) }
    private var available: Bool {
        !session.isBusy && (!action.replacesSelection || !session.selection.isEmpty) &&
            values.validationError(sampleRate: session.clip.sampleRate, checkDuration: !useSelectionLength) == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(action.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            let at = action.replacesSelection ? session.selection.lowerBound : session.position
            let time = EditorTime.string(frame: at, rate: session.clip.sampleRate)
            Text("\(session.channelSummary) · \(action.replacesSelection ? "Selection starts" : "Insert") at \(time)")
                .font(.callout).foregroundStyle(.secondary)
            if action.replacesSelection && session.selection.isEmpty {
                EffectDependencyWarning(text: "Select at least one sample frame.")
            }
            GeneratorPresetBar(signal: $values, rate: session.clip.sampleRate, usesSelection: useSelectionLength,
                               defaults: session.defaults, openingPreset: session.navigation.generatorPreset)
                .disabled(session.isBusy)
            ViewThatFits(in: .vertical) {
                fields.fixedSize(horizontal: false, vertical: true)
                ScrollView { fields }
            }.frame(maxHeight: 438)
            if let issue { EffectDependencyWarning(text: issue) }
            Divider()
            ProcessingActions(cancel: { stop(); dismiss() }) {
                Button(preview != nil && !original ? "Stop Preview" : "Preview") { listen(original: false) }
                    .accessibilityIdentifier("processing.preview")
                    .disabled(!available && (preview == nil || original))
                if action.replacesSelection {
                    Button(preview != nil && original ? "Stop Original" : "Play Original") { listen(original: true) }
                        .accessibilityIdentifier("processing.original")
                        .disabled((session.selection.isEmpty || session.isBusy) && (preview == nil || !original))
                }
            } primary: {
                Button(action.replacesSelection ? "Replace" : "Insert") {
                    guard available else { return }
                    stop()
                    let frames = values.insertionFrames(rate: session.clip.sampleRate, selection: session.selection)
                    session.generate(signal, action: action, insertionFrames: frames)
                    dismiss()
                }
                .accessibilityIdentifier("generator.apply")
                .disabled(!available)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 260)
        .shortcutScope(action.title)
        .onChange(of: values) { stop(); issue = nil }
        .onDisappear { stop() }
    }

    private var fields: some View {
        Form {
            if useSelectionLength { LabeledContent("Selection length", value: "\(session.selection.count.formatted()) frames") }
            SignalGeneratorFields(values: $values, sampleRate: session.clip.sampleRate,
                                  showsDuration: !useSelectionLength, showsLengthRule: !action.replacesSelection,
                                  showsChannelSignals: session.selectedChannels.count > 1, scope: action.title)
        }
        .padding(3)
    }

    private func stop() {
        preview?.cancel()
        player.stop()
        preview = nil
    }

    private func listen(original: Bool) {
        let same = preview != nil && original == self.original
        stop()
        guard !same, !session.isBusy, original ? !session.selection.isEmpty : available else { return }
        session.halt()
        let audio = session.clip, channels = session.selectedChannels, selection = session.selection
        let frames = useSelectionLength ? selection.count : values.insertionFrames(rate: audio.sampleRate, selection: selection)
        let options = EffectPreviewOptions(defaults: session.defaults)
        let count = options.limit(count: frames, rate: audio.sampleRate, maximumSeconds: 30).count
        let signal = self.signal
        self.original = original
        issue = nil
        preview = WorkingFolders.task(in: session.defaults) {
            do {
                let rendered = try await signal.preview(in: audio, channels: channels, frames: frames, count: count,
                                                        originalAt: original ? selection.lowerBound : nil)
                try Task.checkCancellation()
                try player.start(rendered, at: 0, rate: 1, until: rendered.frameCount, selectedChannels: nil, sequence: nil)
                while player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                if player.interrupted { throw ToolFailure.problem("Preview playback was interrupted.") }
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
            if !Task.isCancelled { stop() }
        }
    }
}

extension GeneratedSignal {
    /// Rendering never writes into the editor or allocates the duration of
    /// a long insertion. Preserve the target channel positions for playback.
    @concurrent func preview(in audio: AudioClip, channels: [Int], frames: Int, count: Int, originalAt: Int?) async throws -> AudioClip {
        guard count > 0, count <= frames else { throw AudioEditError.invalidRange }
        let result: AudioClip
        if let start = originalAt {
            guard start >= 0, start <= audio.frameCount - count else { throw AudioEditError.invalidRange }
            result = try await ChannelEditing.selected(audio.sliced(start..<(start + count)), channels: channels)
        } else {
            let bed = try AudioClip.silence(frames: count, sampleRate: audio.sampleRate, channels: channels.count)
            switch self {
            case .tone(let tone): result = try tone.render(into: bed, totalFrames: frames)
            case .noise(let noise): result = try noise.render(into: bed)
            }
        }
        try Task.checkCancellation()
        return try await ChannelEditing.audition(result, channels: channels, sourceCount: audio.channelCount, alongside: nil)
    }
}
