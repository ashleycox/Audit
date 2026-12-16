import Foundation

/// A saved generator describes a sound. It never contains a script, a
/// selection, a generated random seed or a machine-local voice replacement.
struct GeneratorPreset: Codable, Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case signal(SignalGeneratorKind)
        case speech

        static let all: [Self] = SignalGeneratorKind.allCases.map(Self.signal) + [.speech]

        var key: String {
            switch self {
            case .signal(let kind): "generator.presets." + kind.rawValue
            case .speech: "generator.presets.speech"
            }
        }
    }

    enum Values: Codable, Equatable, Sendable {
        case signal([String: String])
        case speech(SpeechGeneratorOptions)

        func valid(for kind: Kind) -> Bool {
            switch (kind, self) {
            case (.signal(let generator), .signal(let fields)):
                return SignalGeneratorValues(generator, preset: fields, locale: Locale(identifier: "en_US_POSIX")) != nil
            case (.speech, .speech(let options)):
                // An unavailable voice is recoverable on another Mac. Reject
                // malformed values but retain the original voice identifier.
                return SpeechGeneratorOptions.rateRange.contains(options.rate) &&
                    SpeechGeneratorOptions.pitchRange.contains(options.pitch) &&
                    SpeechGeneratorOptions.volumeRange.contains(options.volume) &&
                    [options.voiceIdentifier, options.language, options.intendedName].compactMap { $0 }
                        .allSatisfy { $0.rangeOfCharacter(from: .controlCharacters) == nil } &&
                    options.rules.allSatisfy { $0.validationError == nil } &&
                    Set(options.rules.map(\.id)).count == options.rules.count
            default: return false
            }
        }

        /// Keep the actual punctuation rules with the sound. Only reconnect
        /// the picker when the local list still means exactly the same thing.
        func speechOptions(in defaults: UserDefaults) -> SpeechGeneratorOptions? {
            guard case .speech(var options) = self else { return nil }
            if let id = options.list.presetID, !SpeechPunctuationPreset.load(defaults: defaults)
                .contains(where: { $0.id == id && $0.rules == options.rules }) {
                options.list.presetID = nil
            }
            return options
        }
    }

    let name: String
    let values: Values

    var id: String { Self.identifier(name) }

    /// Compare names the same way on every machine that opens a project.
    static func identifier(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func nameProblem(_ name: String) -> String? {
        if identifier(name).isEmpty { return "Enter a preset name." }
        if identifier(name) == identifier("Starting Values") { return "Choose a name other than “Starting Values”." }
        if name.count > 128 || name.rangeOfCharacter(from: .controlCharacters) != nil {
            return "Use up to 128 characters on one line for the preset name."
        }
        return nil
    }

    static func decode(_ data: Data, for kind: Kind) throws -> [Self] {
        guard data.count <= 1_048_576, let items = try? JSONDecoder().decode([Self].self, from: data),
              Set(items.map(\.id)).count == items.count, items.allSatisfy({
                  $0.name == $0.name.trimmingCharacters(in: .whitespacesAndNewlines) &&
                  nameProblem($0.name) == nil && $0.values.valid(for: kind)
              }) else {
            throw ToolFailure.problem("The saved generator presets could not be read. No presets have been changed.")
        }
        return items
    }
}

/// In a project the two libraries are independent. Recalling an application
/// preset copies just that recipe into the project, where it can be recalled
/// on a different Mac. Removing the copy reveals the application version.
@MainActor struct GeneratorPresetLibrary {
    let kind: GeneratorPreset.Kind
    let defaults: UserDefaults
    private var project: ProjectPreferences? { ProjectPreferences.owner(of: defaults) }
    var isProject: Bool { project != nil }

    struct Snapshot: Equatable {
        let saved: [GeneratorPreset]
        let inherited: [GeneratorPreset]

        func named(_ name: String) -> GeneratorPreset? {
            let id = GeneratorPreset.identifier(name)
            return saved.first { $0.id == id }
        }
    }

    func snapshot() throws -> Snapshot {
        func entries(_ value: Any?) throws -> [GeneratorPreset] {
            guard let value else { return [] }
            guard let data = value as? Data else { throw ToolFailure.problem("The saved generator presets could not be read.") }
            return try GeneratorPreset.decode(data, for: kind)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        guard let project else {
            return try Snapshot(saved: entries(defaults.object(forKey: kind.key)), inherited: [])
        }
        let saved = try entries(defaults.persistentDomain(forName: project.domain.name)?[kind.key])
        let local = try entries(project.local.object(forKey: kind.key))
        let ids = Set(saved.map(\.id))
        return Snapshot(saved: saved, inherited: local.filter { !ids.contains($0.id) })
    }

    private var changed: ToolFailure {
        .problem("The preset changed in another window. Choose it again or save under a new name.")
    }

    func recall(_ item: GeneratorPreset) throws -> GeneratorPreset.Values {
        let current = try snapshot()
        if current.inherited.contains(item) { try save(item, replacing: nil) }
        else if !current.saved.contains(item) { throw changed }
        return item.values
    }

    /// Re-read and compare the confirmed item immediately before writing.
    /// Another window may have changed it since the alert was presented.
    func save(_ item: GeneratorPreset, replacing previous: GeneratorPreset?) throws {
        let current = try snapshot()
        if let problem = GeneratorPreset.nameProblem(item.name) { throw ToolFailure.problem(problem) }
        guard current.named(item.name) == previous else { throw changed }
        try store(current.saved.filter { $0.id != item.id } + [item])
    }

    func remove(_ item: GeneratorPreset) throws {
        let current = try snapshot()
        guard current.saved.contains(item) else { throw changed }
        try store(current.saved.filter { $0.id != item.id })
    }

    private func store(_ items: [GeneratorPreset]) throws {
        if items.isEmpty {
            defaults.removeObject(forKey: kind.key)
        } else {
            let data = try JSONEncoder().encode(items)
            guard data.count <= 1_048_576 else { throw ToolFailure.problem("Remove unused presets to make room for this one.") }
            _ = try GeneratorPreset.decode(data, for: kind)
            defaults.set(data, forKey: kind.key)
        }
    }
}
