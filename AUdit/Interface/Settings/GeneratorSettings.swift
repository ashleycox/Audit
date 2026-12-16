import SwiftUI

struct GeneratorSettings: View {
    enum Tab: String, CaseIterable {
        case tone, noise, textToSpeech, silence

        static let preference = "settings.generators.selectedTab"
        var shortcutID: String { "settings.generators." + rawValue }
        var title: String { self == .textToSpeech ? "Text to Speech" : rawValue.capitalized }
        var signal: SignalGeneratorKind? { SignalGeneratorKind(rawValue: rawValue) }
    }

    let defaults: UserDefaults
    @AppStorage private var tab: Tab
    @State private var speech: SpeechGeneratorOptions
    @State private var speechFieldToReveal: String?
    @State private var voice: String?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        _tab = AppStorage(wrappedValue: .tone, Tab.preference, store: defaults)
        _speech = State(initialValue: SpeechGeneratorOptions.load(defaults: defaults))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Generator", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Text(tab.title).tag(tab).accessibilityIdentifier(tab.shortcutID)
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 20).padding(.vertical, 12)
            if let kind = tab.signal {
                SignalGeneratorSettings(kind: kind, defaults: defaults).id(kind)
            } else {
                ScrollViewReader { reader in
                    Form {
                        SpeechGeneratorFields(options: $speech, defaults: defaults) { voice = $0 }
                        SpeechVoiceExample(defaults: defaults, options: speech, voice: voice)
                        SpeechPreviewLengthField(defaults: defaults)
                            .id(SpeechPreviewLength.key)
                    }.formStyle(.grouped)
                    .onChange(of: speech) { previous, options in
                        options.save(defaults: defaults, changesFrom: ProjectPreferences.owner(of: defaults) == nil ? nil : previous)
                    }
                    .task(id: speechFieldToReveal) {
                        // Settings search can switch to the speech pane before it can reveal
                        // a field. Keep the reveal key until the receiving view is in place.
                        guard let key = speechFieldToReveal else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        reader.scrollTo(key, anchor: .center)
                        speechFieldToReveal = nil
                    }
                }
            }
        }
        .task(id: tab) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            InterfaceShortcuts.shared.discoverOpenWindows()
        }
        .onSettingsReveal { key in
            if key.hasPrefix("generator.speech.") {
                tab = .textToSpeech
                // Some speech controls are conditional on punctuation mode. Route a search
                // result to the mode control if its desired field is absent.
                if key == "generator.speech.intendedName" || key == SpeechVoicePlan.key {
                    speechFieldToReveal = "generator.speech.voice"
                } else if (key == "generator.speech.punctuationPhrasing" && speech.punctuation == .none) ||
                    (key == "generator.speech.list" && speech.punctuation != .some) {
                    speechFieldToReveal = "generator.speech.punctuation"
                } else { speechFieldToReveal = key }
            } else if let found = Tab.allCases.first(where: { key.hasPrefix("defaults." + $0.rawValue + ".") }) {
                tab = found
            }
        }
    }
}

private struct SpeechPreviewLengthField: View {
    let defaults: UserDefaults
    @Environment(\.locale) private var locale
    @State private var draft: String

    init(defaults: UserDefaults) {
        self.defaults = defaults
        _draft = State(initialValue: String(SpeechPreviewLength.value(in: defaults)))
    }

    var body: some View {
        TextField("Preview length (characters)", text: $draft)
            .accessibilityLabel("Preview length (characters)")
            .settingIdentifier(SpeechPreviewLength.key)
            .onChange(of: draft) { _, text in
                // Persist only a valid parsed duration. Keep partial localized number input
                // in the draft while the user is typing.
                if let value = SpeechPreviewLength.parse(text, locale: locale) {
                    defaults.set(value, forKey: SpeechPreviewLength.key)
                }
            }
        if SpeechPreviewLength.parse(draft, locale: locale) == nil {
            Text("Enter a whole number greater than zero. Your last valid preview length is still in use.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SignalGeneratorSettings: View {
    let defaults: UserDefaults
    @State private var values: SignalGeneratorValues
    @State private var saved: SignalGeneratorValues

    init(kind: SignalGeneratorKind, defaults: UserDefaults) {
        self.defaults = defaults
        let initial = SignalGeneratorValues(kind, defaults: defaults)
        _values = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            SignalGeneratorFields(values: $values)
        }.formStyle(.grouped)
        .onChange(of: values) { _, values in
            // Keep the last valid set while the user edits a group of
            // dependent options. A partial edit can affect several fields.
            guard values.validationError() == nil else { return }
            values.save(in: defaults, changesFrom: ProjectPreferences.owner(of: defaults) == nil ? nil : saved)
            saved = values
        }
    }
}

/// Preview the resolved local voice before changing any document. A new
/// selection cancels synthesis as well as playback of the previous example.
private struct SpeechVoiceExample: View {
    let defaults: UserDefaults
    let options: SpeechGeneratorOptions
    let voice: String?
    @State private var text = "This is a voice test."
    @State private var player: AudioTransport?
    @State private var task: Task<Void, Never>?
    @State private var issue: String?

    var body: some View {
        TextField("Sample text", text: $text).accessibilityIdentifier("generator.speech.example")
        Button(task == nil ? "Preview Voice" : "Stop Preview") {
            if task != nil { stop() } else { start() }
        }
        .accessibilityIdentifier("generator.speech.listen")
        .disabled(task == nil && (voice == nil || !text.contains { !$0.isWhitespace }))
        .onChange(of: voice) { stop() }
        .onChange(of: options) { stop() }
        .onDisappear { stop() }
        if let issue { Text(issue).font(.callout).textSelection(.enabled) }
    }

    private func start() {
        guard let voice else { return }
        var settings = options
        settings.voiceIdentifier = voice
        let limit = SpeechPreviewLength.value(in: defaults)
        issue = nil
        task = Task {
            do {
                let clip = try await settings.synthesize(text, previewLength: limit)
                try Task.checkCancellation()
                let audio = AudioTransport(defaults: defaults)
                try audio.start(clip, at: 0, rate: 1, until: clip.frameCount)
                player = audio
                while audio.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                if audio.interrupted { throw ToolFailure.problem("Preview playback was interrupted.") }
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
            if !Task.isCancelled { stop() }
        }
    }

    private func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
    }
}
