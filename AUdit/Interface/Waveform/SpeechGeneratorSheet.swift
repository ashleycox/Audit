import SwiftUI

struct SpeechGeneratorSheet: View {
    let session: EditorSession

    @Environment(\.dismiss) private var dismiss
    @State private var textFocusRequest = 0
    @State private var text = ""
    @State private var options: SpeechGeneratorOptions
    @State private var effectiveVoice: String?
    @State private var choosingFile = false
    @State private var pendingText: String?
    @State private var loading = false
    @State private var inserting = false
    @State private var previewing = false
    @State private var errorMessage: String?
    @State private var task: Task<Void, Never>?
    @State private var player: any WaveformPlayback

    init(session: EditorSession, previewPlayer: (any WaveformPlayback)? = nil) {
        self.session = session
        let options = SpeechGeneratorOptions.load(defaults: session.defaults)
        _options = State(initialValue: options)
        _effectiveVoice = State(initialValue: SpeechVoicePlan(options, voices: nil).resolved(in: session.defaults))
        _player = State(initialValue: previewPlayer ?? AudioTransport(defaults: session.defaults))
    }

    private var canGenerate: Bool { effectiveVoice != nil && !locked && text.contains { !$0.isWhitespace } }
    private var locked: Bool { loading || inserting || previewing || session.isBusy }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Text to Speech").font(.headline).accessibilityAddTraits(.isHeader)
                let time = EditorTime.string(frame: session.position, rate: session.clip.sampleRate)
                Text("\(session.channelSummary) · Insert at \(time)").font(.callout).foregroundStyle(.secondary)
            }
            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Text to speak")
                            Spacer()
                            Button("Open Text File…") { choosingFile = true }
                                .accessibilityIdentifier("generator.speech.open")
                        }
                        SpeechScriptEditor(text: $text, focusRequest: textFocusRequest)
                            .frame(minHeight: 72, idealHeight: 72, maxHeight: .infinity)
                            .border(.separator)
                        Form {
                            SpeechGeneratorFields(options: $options, defaults: session.defaults) {
                                effectiveVoice = $0
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(4)
                    .frame(minHeight: viewport.size.height, alignment: .topLeading)
                }
            }
            .disabled(locked)
            if let errorMessage {
                Text(errorMessage).font(.callout).textSelection(.enabled)
                    .onAppear { session.speech.speak(errorMessage) }
            }
            HStack {
                Button(previewing ? "Stop Preview" : "Preview") {
                    if previewing { stopLocalTask() } else { preview() }
                }
                .accessibilityIdentifier("generator.speech.preview")
                .disabled(!previewing && !canGenerate)
                Spacer()
                if loading || inserting {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(loading ? "Reading file" : "Generating speech")
                }
                Button(inserting ? "Stop Generating" : "Cancel") {
                    if inserting { session.perform(.cancelProcessing) }
                    else { stopLocalTask(); dismiss() }
                }
                .accessibilityIdentifier("generator.speech.cancel")
                .keyboardShortcut(.cancelAction)
                Button("Insert") { insert() }
                    .accessibilityIdentifier("generator.speech.insert")
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canGenerate)
            }
        }
        .padding(20)
        .frame(minWidth: 360, idealWidth: 460, minHeight: 300, idealHeight: 540)
        .shortcutScope("Generate Text to Speech")
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: SpeechTextFile.allowedContentTypes) { result in
            do { open(try result.get()) }
            catch { if (error as NSError).code != NSUserCancelledError { errorMessage = error.localizedDescription } }
        }
        .alert("Replace the text to speak?", isPresented: Binding(
            get: { pendingText != nil }, set: { if !$0 { pendingText = nil } }
        ), presenting: pendingText) { imported in
            Button("Keep Current Text", role: .cancel) {}
            Button("Replace Text") { text = imported; textFocusRequest += 1 }
        } message: { _ in Text("The file will replace the text in this generator.") }
        .onAppear { textFocusRequest += 1 }
        .onDisappear {
            stopLocalTask()
            if inserting { session.perform(.cancelProcessing) }
        }
    }

    private var resolvedOptions: SpeechGeneratorOptions? {
        guard let effectiveVoice else { return nil }
        var resolved = options
        resolved.voiceIdentifier = effectiveVoice
        return resolved
    }

    private func open(_ url: URL) {
        // A file-opening request can arrive while the sheet is already loading, generating
        // or confirming a replacement. Preserve the active operation.
        guard !locked else { return }
        errorMessage = nil
        loading = true
        task = Task {
            do {
                let imported = try await SpeechTextFile.read(url)
                try Task.checkCancellation()
                if text.isEmpty {
                    text = imported
                    textFocusRequest += 1
                } else { pendingText = imported }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            if !Task.isCancelled { loading = false; task = nil }
        }
    }

    // Use a separate player for generated speech while the sheet is open. Preview completion
    // does not insert audio.
    private func preview() {
        guard canGenerate else { return }
        guard let settings = resolvedOptions else { return }
        let script = text
        let limit = SpeechPreviewLength.value(in: session.defaults)
        errorMessage = nil
        previewing = true
        task = Task {
            do {
                let audio = try await settings.synthesize(script, previewLength: limit)
                try Task.checkCancellation()
                try player.start(audio, at: 0, rate: 1, until: audio.frameCount, selectedChannels: nil, sequence: nil)
                while player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                if player.interrupted { throw ToolFailure.problem("Preview playback was interrupted.") }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            if !Task.isCancelled { stopLocalTask() }
        }
    }

    // Stop the sheet's preview and cancel its pending work. Cancellation is local to this
    // sheet and leaves the document's samples unchanged.
    private func stopLocalTask() {
        task?.cancel()
        task = nil
        if previewing { player.stop() }
        previewing = false
        loading = false
    }

    private func insert() {
        guard canGenerate else { return }
        guard let settings = resolvedOptions else { return }
        let words = text
        errorMessage = nil
        inserting = true
        // Hand the captured settings and script to the editor's commit path. The sheet
        // closes only when the editor reports success.
        session.insertGeneratedSpeech { try await settings.synthesize(words) } completion: { result in
            inserting = false
            switch result {
            case .success: dismiss()
            case .failure(let error):
                if !(error is CancellationError) { errorMessage = error.localizedDescription }
            }
        }
    }
}
