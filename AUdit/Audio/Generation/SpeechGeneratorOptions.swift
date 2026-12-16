import AVFAudio
import Foundation

struct SpeechGeneratorOptions: Codable, Equatable, Sendable {
    var voiceIdentifier = ""
    var language: String?
    var intendedName: String?
    var rate = Double(AVSpeechUtteranceDefaultSpeechRate)
    var pitch = 1.0
    var intonation = SpeechIntonation.natural
    var volume = 1.0
    var punctuation = SpeechPunctuationMode.none
    var usesPunctuationForPhrasing = false
    var list = PunctuationList()

    struct PunctuationList: Codable, Equatable, Sendable {
        var rules = SpeechPunctuationRule.startingList
        var presetID: UUID?

        mutating func refresh(from presets: [SpeechPunctuationPreset]) {
            guard let presetID else { return }
            if let preset = presets.first(where: { $0.id == presetID }) { rules = preset.rules }
            else { self.presetID = nil }
        }
    }

    var rules: [SpeechPunctuationRule] {
        get { list.rules }
        set { list = PunctuationList(rules: newValue) }
    }

    func preparingSpokenText(_ source: String, previewLength: Int? = nil) throws -> String {
        try Task.checkCancellation()
        var text = source
        // Limit the original script by character count before expanding punctuation. Spoken names
        // may make the resulting preview longer.
        if let previewLength {
            guard previewLength > 0 else { throw AudioEditError.invalidParameter }
            text = String(source.drop(while: \.isWhitespace).prefix(previewLength))
        }
        return try SpeechPunctuation.apply(punctuation, rules: rules, to: text, keepingPhrasing: usesPunctuationForPhrasing)
    }

    static let rateRange = Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)
    static let pitchRange = 0.5...2.0
    static let volumeRange = 0.0...1.0

    static func load(defaults: UserDefaults) -> Self {
        var options = Self()
        func number(_ key: String, range: ClosedRange<Double>, fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, range.contains(value) else { return fallback }
            return value
        }
        options.voiceIdentifier = defaults.string(forKey: "generator.speech.voice") ?? ""
        options.language = defaults.string(forKey: "generator.speech.language").flatMap { $0.isEmpty ? nil : $0 }
        options.intendedName = defaults.string(forKey: "generator.speech.intendedName").flatMap { $0.isEmpty ? nil : $0 }
        options.rate = number("generator.speech.rate", range: rateRange, fallback: options.rate)
        options.pitch = number("generator.speech.pitch", range: pitchRange, fallback: options.pitch)
        options.intonation = defaults.string(forKey: "generator.speech.intonation").flatMap(SpeechIntonation.init(rawValue:)) ?? .natural
        options.volume = number("generator.speech.volume", range: volumeRange, fallback: options.volume)
        options.punctuation = defaults.string(forKey: "generator.speech.punctuation").flatMap(SpeechPunctuationMode.init) ?? .none
        options.usesPunctuationForPhrasing = defaults.bool(forKey: "generator.speech.punctuationPhrasing")
        if let data = defaults.data(forKey: "generator.speech.list"),
           var list = try? JSONDecoder().decode(PunctuationList.self, from: data) {
            list.refresh(from: SpeechPunctuationPreset.load(defaults: defaults))
            options.list = list
        }
        return options
    }

    /// Application preferences save the complete set. Project settings
    /// record only fields edited in this change, including explicit choices
    /// of Any Language or the starting punctuation list. Removing a key
    /// here would silently restore a different value from AUdit Settings.
    func save(defaults: UserDefaults, changesFrom previous: Self? = nil) {
        func store<T: Equatable>(_ field: KeyPath<Self, T>, _ name: String, as value: Any?) {
            if let previous, self[keyPath: field] == previous[keyPath: field] { return }
            defaults.set(value, forKey: "generator.speech." + name)
        }
        store(\.voiceIdentifier, "voice", as: voiceIdentifier)
        store(\.language, "language", as: previous == nil ? language : language ?? "")
        store(\.intendedName, "intendedName", as: previous == nil ? intendedName : intendedName ?? "")
        store(\.rate, "rate", as: rate)
        store(\.pitch, "pitch", as: pitch)
        store(\.intonation, "intonation", as: intonation.rawValue)
        store(\.volume, "volume", as: volume)
        store(\.punctuation, "punctuation", as: punctuation.rawValue)
        store(\.usesPunctuationForPhrasing, "punctuationPhrasing", as: usesPunctuationForPhrasing)
        if previous?.list == list { return }
        if previous == nil, list == PunctuationList() { defaults.removeObject(forKey: "generator.speech.list") }
        else if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: "generator.speech.list") }
    }
}
