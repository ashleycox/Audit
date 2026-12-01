import Foundation

struct BatchSplitPreset: Identifiable, Codable, Equatable, Sendable {
    struct Options: Codable, Equatable, Sendable {
        let criterion: BatchSplit.Criterion
        let silence: BatchSplit.SilenceSnap?
        let naming: BatchSplit.Naming

        var normalized: Self { Self(criterion: criterion, silence: silence, naming: naming.normalized) }

        var isValid: Bool {
            guard naming.isValid else { return false }
            if let silence, !silence.searchSeconds.isFinite || silence.searchSeconds <= 0 { return false }
            switch criterion {
            case .pieceCount(let count): return count >= 2
            case .duration(let seconds): return seconds.isFinite && seconds > 0
            // Marker-based splits already have an explicit boundary source. They cannot also
            // request silence snapping.
            case .cues: return silence == nil
            }
        }
    }

    let id: UUID
    let name: String
    let options: Options

    static let storageKey = "tools.batchSplit.presets"

    static func decode(_ data: Data?) throws -> [Self] {
        guard let data else { return [] }
        guard let presets = try? JSONDecoder().decode([Self].self, from: data),
              Set(presets.map(\.id)).count == presets.count,
              presets.allSatisfy({ $0.options.isValid && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw ToolFailure.problem("The saved batch split presets could not be read.")
        }
        return presets
    }

    static func nameError(_ name: String, in presets: [Self], excluding id: UUID? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Enter a preset name." }
        if presets.contains(where: {
            $0.id != id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            return "A preset already has this name."
        }
        return nil
    }

    @MainActor static func save(name: String, options: Options, defaults: UserDefaults) throws -> Self {
        var presets = try decode(defaults.data(forKey: storageKey))
        if let problem = nameError(name, in: presets) { throw ToolFailure.problem(problem) }
        guard options.isValid else { throw ToolFailure.problem("Enter valid split and output naming options before saving a preset.") }
        let saved = Self(id: UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), options: options.normalized)
        presets.append(saved)
        try store(presets, defaults: defaults)
        return saved
    }

    @MainActor static func rename(_ preset: Self, to name: String, defaults: UserDefaults) throws -> Self {
        var presets = try decode(defaults.data(forKey: storageKey))
        let index = try unchangedIndex(of: preset, in: presets)
        if let problem = nameError(name, in: presets, excluding: preset.id) { throw ToolFailure.problem(problem) }
        let renamed = Self(id: preset.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), options: preset.options)
        presets[index] = renamed
        try store(presets, defaults: defaults)
        return renamed
    }

    @MainActor static func update(_ preset: Self, options: Options, defaults: UserDefaults) throws -> Self {
        var presets = try decode(defaults.data(forKey: storageKey))
        let index = try unchangedIndex(of: preset, in: presets)
        guard options.isValid else { throw ToolFailure.problem("Enter valid split and output naming options before updating a preset.") }
        let updated = Self(id: preset.id, name: preset.name, options: options.normalized)
        presets[index] = updated
        try store(presets, defaults: defaults)
        return updated
    }

    @MainActor static func delete(_ preset: Self, defaults: UserDefaults) throws {
        var presets = try decode(defaults.data(forKey: storageKey))
        presets.remove(at: try unchangedIndex(of: preset, in: presets))
        try store(presets, defaults: defaults)
    }

    private static func unchangedIndex(of preset: Self, in presets: [Self]) throws -> Int {
        guard let index = presets.firstIndex(of: preset) else {
            throw ToolFailure.problem("This preset was removed or changed in another window.")
        }
        return index
    }

    @MainActor private static func store(_ presets: [Self], defaults: UserDefaults) throws {
        if presets.isEmpty {
            defaults.removeObject(forKey: storageKey)
        } else {
            let sorted = presets.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            defaults.set(try JSONEncoder().encode(sorted), forKey: storageKey)
        }
    }
}
