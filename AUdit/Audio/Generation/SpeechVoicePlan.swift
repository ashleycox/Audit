import Foundation

/// The project describes the intended narration. A fallback belongs to one
/// Mac and applies only while that voice is missing. Never substitute the
/// first installed voice, even when its language happens to match.
struct SpeechVoicePlan {
    static let key = "generator.speech.replacements"
    let intended: String
    let language: String
    let voices: [SpeechVoiceChoice]?
    var key: String { "\(language.utf8.count):" + language + intended }

    init(_ options: SpeechGeneratorOptions, voices: [SpeechVoiceChoice]?) {
        intended = options.voiceIdentifier
        language = options.language ?? ""
        self.voices = voices
    }

    var choices: [SpeechVoiceChoice] {
        (voices ?? []).filter { language.isEmpty || $0.language == language }
    }

    var matches: Bool {
        if intended.isEmpty { return language.isEmpty }
        return choices.contains { $0.id == intended }
    }

    func resolved(in local: UserDefaults) -> String? {
        if matches { return intended }
        guard !intended.isEmpty, let replacement = mappings(local)[key],
              voices?.contains(where: { $0.id == replacement }) == true else { return nil }
        return replacement
    }

    private func mappings(_ defaults: UserDefaults) -> [String: String] {
        guard let data = defaults.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func replace(with identifier: String, in local: UserDefaults) {
        guard !matches, !intended.isEmpty, identifier.isEmpty || voices?.contains(where: { $0.id == identifier }) == true else { return }
        var replacements = mappings(local)
        replacements[key] = identifier.isEmpty ? nil : identifier
        if replacements.isEmpty { local.removeObject(forKey: Self.key) }
        else if let data = try? JSONEncoder().encode(replacements) { local.set(data, forKey: Self.key) }
    }
}
