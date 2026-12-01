import SwiftUI

struct GeneratorSettings: View {
    enum Tab: String, CaseIterable {
        case tone, noise, textToSpeech, silence

        var title: String { self == .textToSpeech ? "Text to Speech" : rawValue.capitalized }
        var signal: SignalGeneratorKind? { SignalGeneratorKind(rawValue: rawValue) }
    }

    let defaults: UserDefaults
    @AppStorage private var tab: Tab
    @State private var speech: SpeechGeneratorOptions
    @State private var speechFieldToReveal: String?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        _tab = AppStorage(wrappedValue: .tone, "settings.generators.selectedTab", store: defaults)
        _speech = State(initialValue: SpeechGeneratorOptions.load(defaults: defaults))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Generator", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Text(tab.title).tag(tab).accessibilityIdentifier("settings.generators." + tab.rawValue)
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 20).padding(.vertical, 12)
            if let kind = tab.signal {
                SignalGeneratorSettings(kind: kind, defaults: defaults).id(kind)
            } else {
                ScrollViewReader { reader in
                    Form {
                        SpeechGeneratorFields(options: $speech, defaults: defaults)
                        SpeechPreviewLengthField(defaults: defaults)
                            .id(SpeechPreviewLength.key)
                    }.formStyle(.grouped)
                    .onChange(of: speech) { _, options in options.save(defaults: defaults) }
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
        .onReceive(NotificationCenter.default.publisher(for: .settingsReveal)) { note in
            guard let key = note.userInfo?["key"] as? String else { return }
            if key.hasPrefix("generator.speech.") {
                tab = .textToSpeech
                // Some speech controls are conditional on punctuation mode. Route a search
                // result to the mode control if its desired field is absent.
                if (key == "generator.speech.punctuationPhrasing" && speech.punctuation == .none) ||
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
            .accessibilityIdentifier(SpeechPreviewLength.key)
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

    init(kind: SignalGeneratorKind, defaults: UserDefaults) {
        self.defaults = defaults
        _values = State(initialValue: SignalGeneratorValues(kind, defaults: defaults))
    }

    var body: some View {
        Form {
            Section("Starting values") {
                SignalGeneratorFields(values: $values)
                if let message = values.validationError() {
                    Text(message + " These changes have not been saved.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }.formStyle(.grouped)
        .onChange(of: values) { _, values in values.save(in: defaults) }
    }
}
