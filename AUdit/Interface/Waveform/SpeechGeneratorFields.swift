import SwiftUI

struct SpeechGeneratorFields: View {
    @Binding var options: SpeechGeneratorOptions
    let defaults: UserDefaults
    let drafts: ProcessingDrafts?
    let scope: String
    let voiceChanged: (String?) -> Void
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var revision = UUID()
    private var local: UserDefaults {
        navigation?.project?.local ?? ProjectPreferences.owner(of: defaults)?.local ?? defaults
    }
    @AppStorage private var libraryData: Data
    @State private var voices: [SpeechVoiceChoice]?
    @State private var editingList = false
    @State private var customRules: [SpeechPunctuationRule]?
    @State private var voiceRefresh = 0

    init(options: Binding<SpeechGeneratorOptions>, defaults: UserDefaults,
         inventory: [SpeechVoiceChoice]? = nil, drafts: ProcessingDrafts? = nil,
         scope: String = "Generate Text to Speech",
         voiceChanged: @escaping (String?) -> Void = { _ in }) {
        _voices = State(initialValue: inventory)
        self.inventory = inventory
        self.drafts = drafts
        _options = options
        self.defaults = defaults
        self.scope = scope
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
            }.settingIdentifier("generator.speech.language").id("generator.speech.language")
            // A long installed voice name can otherwise force the entire
            // form wider than a compact script window after discovery.
            LabeledContent("Voice") {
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
                .labelsHidden()
                .frame(minWidth: 0, maxWidth: .infinity)
            }
            .projectSetting("generator.speech.voice")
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
            if let project = navigation?.project, options.intendedName != nil || project.overrides(key: "generator.speech.intendedName") {
                LabeledContent("Intended voice name", value: options.intendedName ?? "None")
                    .projectSetting("generator.speech.intendedName")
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
            parameter("Speaking rate", id: "rate", value: $options.rate, range: SpeechGeneratorOptions.rateRange, initial: SpeechGeneratorOptions().rate,
                      display: options.rate.formatted(.percent.precision(.fractionLength(0))))
            parameter("Volume", id: "volume", value: $options.volume, range: SpeechGeneratorOptions.volumeRange, initial: 1,
                      display: options.volume.formatted(.percent.precision(.fractionLength(0))))
            if navigation != nil {
                SettingsSection(.speechDetails) { details }
            } else {
                ProcessingOptions(changed: extraChanges, targets: Self.detailTargets(in: scope),
                                  invalid: drafts?[nil, "generator.speech.pitch"] != nil) {
                    details
                }
            }
        }
    }

    private var extraChanges: Int {
        [options.pitch != 1, options.intonation != .natural, options.punctuation != .none,
         options.usesPunctuationForPhrasing, options.list != .init()].filter { $0 }.count
    }

    nonisolated static func detailTargets(in scope: String) -> [ShortcutTarget] {
        let fields = [("pitch", "Pitch", "Increase"), ("pitch", "Pitch", "Decrease"), ("intonation", "Intonation", "Activate"),
                      ("punctuation", "Punctuation", "Activate"), ("punctuationPhrasing", "Use punctuation for phrasing", "Activate"),
                      ("list", "Punctuation list", "Activate"), ("presets", "Punctuation Lists…", "Activate")]
        var targets = fields.map { name, label, action -> ShortcutTarget in
            .init(kind: "control", context: scope, name: "generator.speech." + name, action: action, label: label)
        }
        targets += valueTargets("pitch", "Pitch", in: scope)
        return targets
    }

    nonisolated static func valueTargets(_ id: String, _ label: String, in scope: String) -> [ShortcutTarget] {
        let key = "generator.speech." + id
        return [
            .init(kind: "control", context: scope, name: key + ".entry", action: "Focus", label: label),
            .init(kind: "control", context: scope, name: "processing.reset." + key, action: "Activate", label: "Reset " + label)
        ]
    }

    @ViewBuilder private var details: some View {
        parameter("Pitch", id: "pitch", value: $options.pitch, range: SpeechGeneratorOptions.pitchRange, initial: 1,
                  display: options.pitch.formatted(.number.precision(.fractionLength(2))) + "×")
        Picker("Intonation", selection: $options.intonation) {
            ForEach(SpeechIntonation.allCases, id: \.self) { contour in Text(contour.title).tag(contour) }
        }
        .accessibilityLabel("Intonation").settingIdentifier("generator.speech.intonation").id("generator.speech.intonation")
        Picker("Punctuation", selection: $options.punctuation) {
            ForEach(SpeechPunctuationMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
        }
        .accessibilityLabel("Punctuation").settingIdentifier("generator.speech.punctuation").id("generator.speech.punctuation")
        if options.punctuation != .none {
            Toggle("Use punctuation for phrasing", isOn: $options.usesPunctuationForPhrasing)
                .accessibilityLabel("Use punctuation for phrasing")
                .settingIdentifier("generator.speech.punctuationPhrasing").id("generator.speech.punctuationPhrasing")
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

    @ViewBuilder private func parameter(_ label: String, id: String, value: Binding<Double>, range: ClosedRange<Double>,
                                        initial: Double, display: String) -> some View {
        // Keep rate and volume in the percentages used by the slider's
        // readout. The renderer takes a factor for each of these values.
        let key = "generator.speech." + id
        let factor = id == "pitch" ? 1.0 : 100.0
        let caption = drafts == nil ? label : label + (id == "pitch" ? " (×)" : " (%)")
        let edit = Binding(get: { value.wrappedValue }, set: { next in
            drafts?[nil, key] = nil
            value.wrappedValue = next
        })
        let parameter = EffectParameter(key, caption, (range.lowerBound * factor)...(range.upperBound * factor), initial * factor)
        LabeledContent(caption) {
            HStack(spacing: 8) {
                Slider(value: edit, in: range, step: 0.01)
                    .accessibilityLabel(label).accessibilityValue(display)
                    .accessibilityIdentifier(key)
                if let drafts {
                    let number = Binding(get: { value.wrappedValue * factor }, set: { edit.wrappedValue = $0 / factor })
                    ProcessingNumber(parameter: parameter, value: number, drafts: drafts, step: nil, identifier: key + ".entry")
                        .labelsHidden()
                    ParameterReset(label: label, id: key, changed: value.wrappedValue != initial || drafts[nil, key] != nil) {
                        edit.wrappedValue = initial
                    }
                } else {
                    Text(display).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
        }.projectSetting(key).id(key)
        if drafts?[nil, key] != nil {
            EffectDependencyWarning(text: parameter.inputHint).font(.callout)
        }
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
        .accessibilityLabel("Punctuation list").settingIdentifier("generator.speech.list")
    }
}
