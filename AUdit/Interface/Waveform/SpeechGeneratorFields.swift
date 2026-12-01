import SwiftUI

struct SpeechGeneratorFields: View {
    @Binding var options: SpeechGeneratorOptions
    let defaults: UserDefaults
    let voiceAvailabilityChanged: (Bool) -> Void
    @AppStorage private var libraryData: Data
    @State private var voices: [SpeechVoiceChoice]?
    @State private var editingList = false
    @State private var customRules: [SpeechPunctuationRule]?
    @State private var voiceRefresh = 0

    init(options: Binding<SpeechGeneratorOptions>, defaults: UserDefaults,
         voiceAvailabilityChanged: @escaping (Bool) -> Void = { _ in }) {
        _options = options
        self.defaults = defaults
        self.voiceAvailabilityChanged = voiceAvailabilityChanged
        _libraryData = AppStorage(wrappedValue: Data(), SpeechPunctuationPreset.storageKey, store: defaults)
    }

    private var voiceAvailable: Bool {
        options.voiceIdentifier.isEmpty || voices?.contains { $0.id == options.voiceIdentifier } == true
    }

    var body: some View {
        Group {
            Picker("Voice", selection: $options.voiceIdentifier) {
                Text("System default").tag("")
                if !voiceAvailable {
                    Text(voices == nil ? "Checking selected voice…" : "Selected voice unavailable").tag(options.voiceIdentifier)
                }
                ForEach(voices ?? []) { voice in
                    Text(voice.label).tag(voice.id)
                        .accessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + voice.id)
                }
            }
            .accessibilityLabel("Voice").accessibilityIdentifier("generator.speech.voice")
            .id("generator.speech.voice")
            .onChange(of: voiceAvailable, initial: true) { _, available in voiceAvailabilityChanged(available) }
            // Discover installed voices again when the system settings flow returns. Keep
            // updating the picker separately from the user's currently saved voice choice.
            .task(id: voiceRefresh) {
                let available = await SpeechVoiceCatalog.available()
                if !Task.isCancelled { voices = available }
            }
            .onReceive(NotificationCenter.default.publisher(for: SpeechVoiceCatalog.didChange)
                .receive(on: DispatchQueue.main)) { _ in
                voiceRefresh += 1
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
