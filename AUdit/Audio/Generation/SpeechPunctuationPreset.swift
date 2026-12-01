import Foundation

struct SpeechPunctuationPreset: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let rules: [SpeechPunctuationRule]

    static let storageKey = "generator.speech.presets"

    static func decode(_ data: Data?) -> [Self] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static func load(defaults: UserDefaults) -> [Self] { decode(defaults.data(forKey: storageKey)) }

    static func normalizedName(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func matchesName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    static func nameError(_ name: String, in presets: [Self], excluding id: UUID?) -> String? {
        let trimmed = normalizedName(name)
        guard !trimmed.isEmpty else { return "Enter a preset name." }
        if matchesName(trimmed, "Custom list") { return "Choose a name other than “Custom list”." }
        if presets.contains(where: { $0.id != id && matchesName($0.name, trimmed) }) {
            return "A preset already has this name."
        }
        return nil
    }

    private static func editablePresets(in defaults: UserDefaults) throws -> [Self] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        guard let presets = try? JSONDecoder().decode([Self].self, from: data) else {
            throw ToolFailure.problem("The saved punctuation library could not be read.")
        }
        return presets
    }

    @MainActor static func save(name: String, rules: [SpeechPunctuationRule], replacing previous: Self?,
                                defaults: UserDefaults) throws -> Self {
        var presets = try editablePresets(in: defaults)
        let trimmed = normalizedName(name)
        if let error = nameError(trimmed, in: presets, excluding: previous?.id) { throw ToolFailure.problem(error) }
        guard rules.allSatisfy({ $0.validationError == nil }), Set(rules.map(\.id)).count == rules.count else {
            throw ToolFailure.problem("Each punctuation entry needs a distinct symbol and a spoken name.")
        }
        // Keep the identifier through rename and rule edits. The active generator default can still
        // resolve the preset by ID after either change.
        let saved = Self(id: previous?.id ?? UUID(), name: trimmed, rules: rules)
        if let previous {
            guard let index = presets.firstIndex(of: previous) else {
                throw ToolFailure.problem("This preset changed in another window. Choose it again to load its latest entries, or save a new preset.")
            }
            presets[index] = saved
        } else { presets.append(saved) }
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        defaults.set(try JSONEncoder().encode(presets), forKey: storageKey)
        return saved
    }

    @MainActor static func delete(_ previous: Self, defaults: UserDefaults) throws {
        var presets = try editablePresets(in: defaults)
        guard let index = presets.firstIndex(of: previous) else {
            throw ToolFailure.problem("This preset changed in another window. Choose it again before deleting it.")
        }
        // Keep the most recent rules as a custom list if this is the saved generator default.
        if let data = defaults.data(forKey: "generator.speech.list"),
           let list = try? JSONDecoder().decode(SpeechGeneratorOptions.PunctuationList.self, from: data),
           list.presetID == previous.id {
            let custom = SpeechGeneratorOptions.PunctuationList(rules: previous.rules)
            defaults.set(try JSONEncoder().encode(custom), forKey: "generator.speech.list")
        }
        presets.remove(at: index)
        if presets.isEmpty { defaults.removeObject(forKey: storageKey) }
        else { defaults.set(try JSONEncoder().encode(presets), forKey: storageKey) }
    }
}
