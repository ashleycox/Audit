import SwiftUI

struct SpeechGeneratorFields: View {
    @Binding var options: SpeechGeneratorOptions
    let defaults: UserDefaults
    let voiceChanged: (String?) -> Void
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var revision = UUID()
    private var local: UserDefaults { navigation?.project?.local ?? defaults }
    @AppStorage private var libraryData: Data
    @State private var voices: [SpeechVoiceChoice]?
    @State private var editingList = false
    @State private var customRules: [SpeechPunctuationRule]?
    @State private var voiceRefresh = 0

    init(options: Binding<SpeechGeneratorOptions>, defaults: UserDefaults,
         inventory: [SpeechVoiceChoice]? = nil,
         voiceChanged: @escaping (String?) -> Void = { _ in }) {
        _voices = State(initialValue: inventory)
        self.inventory = inventory
        _options = options
        self.defaults = defaults
        self.voiceChanged = voiceChanged
        _libraryData = AppStorage(wrappedValue: Data(), SpeechPunctuationPreset.storageKey, store: defaults)
    }

    private let inventory: [SpeechVoiceChoice]?

    private var plan: SpeechVoicePlan { SpeechVoicePlan(options, voices: voices) }

    private var effective: String? {
        _ = revision
        return plan.resolved(in: local)
    }

    private func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private var languages: [String] {
        var codes = Set((voices ?? []).map(\.language))
        if let selected = options.language { codes.insert(selected) }
        codes.remove("")
        return codes.sorted { languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending }
    }

    private var voice: Binding<String> {
        Binding(get: { options.voiceIdentifier }, set: { identifier in
            options.voiceIdentifier = identifier
            options.intendedName = voices?.first { $0.id == identifier }?.name
        })
    }

    var body: some View {
        Group {
            Picker("Voice language", selection: Binding(
                get: { options.language ?? "" },
                set: { options.language = $0.isEmpty ? nil : $0 }
            )) {
                Text("Any language").tag("")
                ForEach(languages, id: \.self) { code in Text(languageName(code)).tag(code) }
            }.accessibilityIdentifier("generator.speech.language").id("generator.speech.language")
            Picker("Voice", selection: voice) {
                if plan.language.isEmpty { Text("System default").tag("") }
                else if plan.intended.isEmpty { Text("Choose a voice").tag("") }
                if !plan.matches && !plan.intended.isEmpty {
                    Text(voices == nil ? "Checking selected voice…" : "Selected voice unavailable").tag(plan.intended)
                }
                ForEach(plan.choices) { voice in
                    Text(voice.label).tag(voice.id)
                        .accessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + voice.id)
                }
            }
            .accessibilityLabel("Voice").accessibilityIdentifier("generator.speech.voice")
            .id("generator.speech.voice")
            .onChange(of: effective, initial: true) { _, identifier in voiceChanged(identifier) }
            // Discover installed voices again when the system settings flow returns. Keep
            // updating the picker separately from the user's currently saved voice choice.
            .task(id: voiceRefresh) {
                guard inventory == nil else { return }
                let available = await SpeechVoiceCatalog.available()
                if !Task.isCancelled { voices = available }
            }
            .onReceive(NotificationCenter.default.publisher(for: SpeechVoiceCatalog.didChange)
                .receive(on: DispatchQueue.main)) { _ in
                voiceRefresh += 1
            }
            if voices != nil && !plan.matches {
                if plan.intended.isEmpty {
                    Text("Choose a voice for \(languageName(plan.language)) before previewing or generating speech.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                } else {
                    let wanted = options.intendedName ?? plan.intended
                    Text("“\(wanted)” is unavailable for this language. A local replacement leaves the intended voice unchanged.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Picker("Use on this Mac", selection: Binding(
                        get: { effective ?? "" },
                        set: { plan.replace(with: $0, in: local); revision = UUID() }
                    )) {
                        Text("No replacement").tag("")
                        ForEach((voices ?? []).filter { $0.id != plan.intended }) { voice in
                            Text(voice.label).tag(voice.id)
                                .accessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + voice.id)
                        }
                    }.accessibilityIdentifier(SpeechVoicePlan.key).id(SpeechVoicePlan.key)
                }
            }
            SystemVoiceSettingsButton().id("generator.speech.manageVoices")
            parameter("Speaking rate", id: "rate", value: $options.rate, range: SpeechGeneratorOptions.rateRange,
                      display: options.rate.formatted(.percent.precision(.fractionLength(0))))
            parameter("Pitch", id: "pitch", value: $options.pitch, range: SpeechGeneratorOptions.pitchRange,
                      display: options.pitch.formatted(.number.precision(.fractionLength(2))) + "×")
            Picker("Intonation", selection: $options.intonation) {
                ForEach(SpeechIntonation.allCases, id: \.self) { contour in Text(contour.title).tag(contour) }
            }
            .accessibilityLabel("Intonation").accessibilityIdentifier("generator.speech.intonation").id("generator.speech.intonation")
            parameter("Volume", id: "volume", value: $options.volume, range: SpeechGeneratorOptions.volumeRange,
                      display: options.volume.formatted(.percent.precision(.fractionLength(0))))
            Picker("Punctuation", selection: $options.punctuation) {
                ForEach(SpeechPunctuationMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
            }
            .accessibilityLabel("Punctuation").accessibilityIdentifier("generator.speech.punctuation").id("generator.speech.punctuation")
            if options.punctuation != .none {
                Toggle("Use punctuation for phrasing", isOn: $options.usesPunctuationForPhrasing)
                    .accessibilityLabel("Use punctuation for phrasing")
                    .accessibilityIdentifier("generator.speech.punctuationPhrasing").id("generator.speech.punctuationPhrasing")
            }
            if options.punctuation == .some {
                SpeechPunctuationPicker(selection: Binding(
                    get: { options.list.presetID },
                    set: { id in
                        // Retain the custom punctuation draft when switching to a saved
                        // preset. Returning to Custom can recover those rules.
                        if options.list.presetID == nil { customRules = options.rules }
                        if let preset = SpeechPunctuationPreset.decode(libraryData).first(where: { $0.id == id }) {
                            options.list = .init(rules: preset.rules, presetID: preset.id)
                        } else { options.list = .init(rules: customRules ?? options.rules) }
                    }
                ), presets: SpeechPunctuationPreset.decode(libraryData)).id("generator.speech.list")
            }
            Button("Punctuation Lists…") { editingList = true }
                .accessibilityIdentifier(SpeechPunctuationPreset.storageKey).id(SpeechPunctuationPreset.storageKey)
                .sheet(isPresented: $editingList, onDismiss: {
                    options.list.refresh(from: SpeechPunctuationPreset.load(defaults: defaults))
                }) { SpeechPunctuationEditor(list: $options.list, defaults: defaults) }
                .onChange(of: libraryData) { _, data in
                    // Avoid replacing the active punctuation edit with a stored preset
                    // during the sheet's own library updates.
                    if !editingList { options.list.refresh(from: SpeechPunctuationPreset.decode(data)) }
                }
        }
    }

    private func parameter(_ label: String, id: String, value: Binding<Double>, range: ClosedRange<Double>,
                           display: String) -> some View {
        LabeledContent(label) {
            Slider(value: value, in: range, step: 0.01)
                .accessibilityLabel(label)
                .accessibilityValue(display)
                .accessibilityIdentifier("generator.speech." + id)
            Text(display).monospacedDigit().frame(width: 52, alignment: .trailing)
        }.id("generator.speech." + id)
    }
}

struct SpeechPunctuationPicker: View {
    @Binding var selection: UUID?
    let presets: [SpeechPunctuationPreset]

    var body: some View {
        Picker("Punctuation list", selection: $selection) {
            Text("Custom list").tag(nil as UUID?)
            ForEach(presets) { preset in
                Text(preset.name).tag(Optional(preset.id))
                    .accessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + preset.id.uuidString)
            }
        }
        .accessibilityLabel("Punctuation list").accessibilityIdentifier("generator.speech.list")
    }
}
