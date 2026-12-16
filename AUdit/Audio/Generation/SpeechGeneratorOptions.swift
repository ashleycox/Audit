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
        options.language = defaults.string(forKey: "generator.speech.language")
        options.intendedName = defaults.string(forKey: "generator.speech.intendedName")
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

    func save(defaults: UserDefaults) {
        defaults.set(voiceIdentifier, forKey: "generator.speech.voice")
        defaults.set(language, forKey: "generator.speech.language")
        defaults.set(intendedName, forKey: "generator.speech.intendedName")
        defaults.set(rate, forKey: "generator.speech.rate")
        defaults.set(pitch, forKey: "generator.speech.pitch")
        defaults.set(intonation.rawValue, forKey: "generator.speech.intonation")
        defaults.set(volume, forKey: "generator.speech.volume")
        defaults.set(punctuation.rawValue, forKey: "generator.speech.punctuation")
        defaults.set(usesPunctuationForPhrasing, forKey: "generator.speech.punctuationPhrasing")
        if list == PunctuationList() { defaults.removeObject(forKey: "generator.speech.list") }
        else if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: "generator.speech.list") }
    }
}
