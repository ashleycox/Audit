import Foundation

/// The project keeps only the presets and chains it owns or has used.
/// The manifest identifies their format and records unresolved names so a
/// second save cannot silently substitute an unrelated local preset.
@MainActor struct ProjectEffectLibrary {
    typealias ChainLibrary = [String: [BuiltInStep]]
    typealias Presets = [String: [String: Double]]
    static let manifestKey = "effects.dependencies"
    static let chainsKey = "builtInChains"

    private struct Manifest: Codable {
        var version = 1
        var presets: [String: Set<String>] = [:]
        var last: Set<String> = []
        var chains: Set<String> = []
    }

    private var missing = Manifest()

    /// Version zero predates the manifest. It used the same parameter
    /// dictionaries. Check entries independently so a single unsupported
    /// stage cannot hide another, valid chain in an older project.
    mutating func read(_ values: inout [String: Any]) {
        let encoded = values.removeValue(forKey: Self.manifestKey)
        let reference = (encoded as? Data).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
        let supported = encoded == nil || reference?.version == 1
        missing = reference ?? Manifest()
        missing.version = 1
        for effect in EffectDefinition.all {
            let title = effect.title
            let last = "effect.last." + title
            if let value = values[last] {
                if supported && ProjectPreferenceSchema.Rule.validParameters(value, for: effect) {
                    missing.last.remove(title)
                } else {
                    values[last] = nil
                    missing.last.insert(title)
                }
            }
            let key = "effect.presets." + title
            if let input = values[key] as? [String: Any] {
                let checked = input.filter { entry in
                    guard ProjectPreferenceSchema.Rule.name(entry.key) else { return false }
                    if supported && ProjectPreferenceSchema.Rule.validParameters(entry.value, for: effect) {
                        missing.presets[title]?.remove(entry.key)
                        return true
                    }
                    missing.presets[title, default: []].insert(entry.key)
                    return false
                }
                values[key] = checked.isEmpty ? nil : checked
            }
            if let choice = values["effect.start." + title] as? String, choice.hasPrefix("preset.") {
                let name = String(choice.dropFirst(7))
                let stored = values[key] as? Presets
                if stored?[name] == nil && (!supported || EffectPresetStore.factory(for: effect)[name] == nil) {
                    missing.presets[title, default: []].insert(name)
                }
            }
        }
        if let data = values[Self.chainsKey] as? Data {
            guard let library = Self.decoded(data) else {
                values[Self.chainsKey] = nil
                return
            }
            let checked = library.filter { name, steps in
                if supported && Self.validChain(steps) && ProjectPreferenceSchema.Rule.name(name) {
                    missing.chains.remove(name)
                    return true
                }
                if ProjectPreferenceSchema.Rule.name(name) { missing.chains.insert(name) }
                return false
            }
            if checked.count != library.count {
                values[Self.chainsKey] = checked.isEmpty ? nil : try? JSONEncoder().encode(checked)
            }
        }
    }

    mutating func attach(to values: inout [String: Any]) {
        var required = Manifest()
        for effect in EffectDefinition.all {
            let title = effect.title
            let presets = values["effect.presets." + title] as? Presets ?? [:]
            missing.presets[title]?.subtract(presets.keys)
            var names = missing.presets[title] ?? []
            names.formUnion(presets.keys)
            if !names.isEmpty { required.presets[title] = names }
            if values["effect.last." + title] != nil {
                missing.last.remove(title)
                required.last.insert(title)
            }
        }
        required.last.formUnion(missing.last)
        if let library = Self.decoded(values[Self.chainsKey] as? Data) {
            missing.chains.subtract(library.keys)
            required.chains.formUnion(library.keys)
        }
        required.chains.formUnion(missing.chains)
        if !required.chains.isEmpty || !required.presets.isEmpty || !required.last.isEmpty {
            values[Self.manifestKey] = try? JSONEncoder().encode(required)
        }
    }

    static func validChain(_ steps: [BuiltInStep]) -> Bool {
        !steps.isEmpty && Set(steps.map(\.id)).count == steps.count && steps.allSatisfy { step in
            guard let effect = EffectDefinition(title: step.title), !effect.changesFormat else { return false }
            return ProjectPreferenceSchema.Rule.validParameters(step.values, for: effect)
        }
    }

    static func decoded(_ data: Data?) -> ChainLibrary? {
        data.flatMap { try? JSONDecoder().decode(ChainLibrary.self, from: $0) }
    }

    static func chains(in defaults: UserDefaults) -> ChainLibrary {
        let project = ProjectPreferences.owner(of: defaults)
        let shared = decoded((project?.local ?? defaults).data(forKey: chainsKey)) ?? [:]
        var all = shared
        if let project {
            let own = decoded(project.storedValue(chainsKey) as? Data) ?? [:]
            all.merge(own) { _, attached in attached }
            for key in project.effects.missing.chains { all.removeValue(forKey: key) }
        }
        return all.filter { validChain($0.value) }
    }

    static func missingChains(in defaults: UserDefaults) -> [String] {
        ProjectPreferences.owner(of: defaults)?.effects.missing.chains.sorted() ?? []
    }

    /// Only the writable part of the library belongs to this settings
    /// scope. Removing a project copy can reveal an inherited chain.
    static func writableChains(in defaults: UserDefaults) -> ChainLibrary {
        if let project = ProjectPreferences.owner(of: defaults) {
            return decoded(project.storedValue(chainsKey) as? Data) ?? [:]
        }
        return decoded(defaults.data(forKey: chainsKey)) ?? [:]
    }

    static func removeChain(_ name: String, in defaults: UserDefaults) {
        var library = writableChains(in: defaults)
        guard library.removeValue(forKey: name) != nil else { return }
        if library.isEmpty { defaults.removeObject(forKey: chainsKey) }
        else if let data = try? JSONEncoder().encode(library) { defaults.set(data, forKey: chainsKey) }
    }

    /// Store a single chosen chain. Saving to a project never serialises the
    /// entire inherited library or changes an application preset.
    static func saveChain(_ steps: [BuiltInStep], named name: String, in defaults: UserDefaults) {
        guard validChain(steps), ProjectPreferenceSchema.Rule.name(name) else { return }
        var library = writableChains(in: defaults)
        guard library[name] != steps else { return }
        library[name] = steps
        if let data = try? JSONEncoder().encode(library) { defaults.set(data, forKey: chainsKey) }
    }

    static func writable(_ effect: EffectDefinition, in defaults: UserDefaults) -> Presets {
        if let project = ProjectPreferences.owner(of: defaults) {
            return project.storedValue("effect.presets." + effect.title) as? Presets ?? [:]
        }
        return EffectPresetStore.userPresets(for: effect, defaults: defaults)
    }

    static func presets(_ effect: EffectDefinition, in defaults: UserDefaults) -> Presets {
        let own = writable(effect, in: defaults)
        guard let project = ProjectPreferences.owner(of: defaults) else { return own }
        let shared = EffectPresetStore.userPresets(for: effect, defaults: project.local)
        return shared.merging(own) { _, attached in attached }
    }

    static func savePreset(_ parameters: [String: Double]?, named name: String, for effect: EffectDefinition, in defaults: UserDefaults) {
        guard ProjectPreferenceSchema.Rule.name(name) else { return }
        var own = writable(effect, in: defaults)
        guard own[name] != parameters else { return }
        if let parameters, !ProjectPreferenceSchema.Rule.validParameters(parameters, for: effect) { return }
        own[name] = parameters
        let key = "effect.presets." + effect.title
        if own.isEmpty { defaults.removeObject(forKey: key) }
        else { defaults.set(own, forKey: key) }
    }

    static func choice(_ effect: EffectDefinition, in defaults: UserDefaults) -> String? {
        let value = defaults.string(forKey: "effect.start." + effect.title) ?? "last"
        return value.hasPrefix("preset.") ? String(value.dropFirst(7)) : nil
    }

    /// An inherited starting choice follows the application library, even
    /// when this project previously kept a different preset under that name.
    /// An explicit menu choice can still select the project's own copy.
    static func parameters(_ effect: EffectDefinition, in defaults: UserDefaults, named: String? = nil) -> [String: Double]? {
        guard let name = named ?? choice(effect, in: defaults) else { return nil }
        let factory = EffectPresetStore.factory(for: effect)[name]
        guard named == nil, let project = ProjectPreferences.owner(of: defaults) else {
            return presets(effect, in: defaults)[name] ?? factory
        }
        if !project.overrides(key: "effect.start." + effect.title) {
            return EffectPresetStore.userPresets(for: effect, defaults: project.local)[name] ?? factory
        }
        guard project.effects.missing.presets[effect.title]?.contains(name) != true else { return nil }
        return writable(effect, in: defaults)[name] ?? factory
    }

    /// Reusing the same copy is idempotent. Keep the original name for
    /// the local definition whenever a second source uses it differently.
    static func retain(_ parameters: [String: Double], named name: String, in library: inout Presets) -> String {
        var label = name, number = 2
        while let other = library[label], other != parameters {
            label = name + " (" + String(number) + ")"
            number += 1
        }
        library[label] = parameters
        return label
    }

    static func pinStartingPreset(_ entry: SettingEntry, in project: ProjectPreferences) -> Bool {
        guard entry.key.hasPrefix("effect.start."),
              let effect = EffectDefinition(title: String(entry.key.dropFirst("effect.start.".count))),
              let name = choice(effect, in: project.defaults) else { return false }
        guard let parameters = parameters(effect, in: project.defaults),
              ProjectPreferenceSchema.Rule.validParameters(parameters, for: effect) else { return true }
        var library = writable(effect, in: project.defaults)
        let label = retain(parameters, named: name, in: &library)
        var snapshot = project.explicitValues
        snapshot["effect.presets." + effect.title] = library
        snapshot[entry.key] = "preset." + label
        project.replaceValues(snapshot)
        return true
    }

    static func issue(_ effect: EffectDefinition, in defaults: UserDefaults, named: String? = nil) -> String? {
        let project = ProjectPreferences.owner(of: defaults)
        let title = effect.title
        if let name = named ?? choice(effect, in: defaults) {
            let preset = parameters(effect, in: defaults, named: named)
            guard let preset, ProjectPreferenceSchema.Rule.validParameters(preset, for: effect) else {
                return "Preset “\(name)” is missing or incompatible. Choose another preset or reset the parameters."
            }
        } else if (defaults.string(forKey: "effect.start." + title) ?? "last") == "last",
                  project?.effects.missing.last.contains(title) == true {
            return "The last applied values are incompatible. Choose a preset or reset the parameters."
        }
        return nil
    }

    static func initial(_ effect: EffectDefinition, channels: Int, named: String? = nil, in defaults: UserDefaults) -> [String: Double] {
        if issue(effect, in: defaults, named: named) != nil { return effect.defaults(channels: channels) }
        if let parameters = parameters(effect, in: defaults, named: named) {
            return effect.defaults(channels: channels).merging(parameters) { _, saved in saved }
        }
        return EffectPreferences.initial(effect, channels: channels, defaults: defaults)
    }
}
