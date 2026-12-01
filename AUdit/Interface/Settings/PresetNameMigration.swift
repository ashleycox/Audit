import CryptoKit
import Foundation

/// Resolve names used by version 1 preferences and exported shortcuts.
struct PresetNameMigration {
    static let shortcuts = "Keyboard Shortcuts"
    private static let key = "presetNameMigration.aliases"
    private var aliases: [String: String]

    init(defaults: UserDefaults) {
        aliases = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    // Reserve names in the scope before replacing references, so sanitized names that
    // collide can keep distinct stable aliases.
    /// Remember each renamed user preset so future imports can resolve a choice in its original picker.
    mutating func reserveNames(_ originals: [String], among existing: [String], in scope: String) {
        var taken = Set(existing.map { $0.lowercased() })
        for original in originals.sorted() {
            let proposed = Self.name(original)
            guard proposed.caseInsensitiveCompare("Default") == .orderedSame ||
                    (proposed != original && taken.contains(proposed.lowercased())) else {
                if proposed != original { aliases[Self.fingerprint(scope + "\n" + original)] = proposed }
                taken.insert(proposed.lowercased())
                continue
            }
            let base = (scope == Self.shortcuts ? String(proposed.prefix(65)) : proposed) + " (Custom)"
            var candidate = base, suffix = 2
            while taken.contains(candidate.lowercased()) {
                candidate = base + " \(suffix)"
                suffix += 1
            }
            aliases[Self.fingerprint(scope + "\n" + original)] = candidate
            taken.insert(candidate.lowercased())
        }
    }

    func resolved(_ original: String, in scope: String) -> String {
        if !aliases.isEmpty, let stored = aliases[Self.fingerprint(scope + "\n" + original)] { return stored }
        return Self.name(original)
    }

    /// Older Settings popups shared a menu identity. One shortcut could choose a preset
    /// in several pickers, even when those presets now need different display names.
    func settingsChoices(named original: String, keyboardOnly: Bool) -> [ShortcutTarget] {
        let renamed = Self.name(original)
        guard original != renamed || original == "Default" else { return [] }
        var choices: [ShortcutTarget] = []
        let scopes = [Self.shortcuts] + (keyboardOnly ? [] : EffectDefinition.all.map(\.title))
        for scope in scopes {
            if let alias = aliases[Self.fingerprint(scope + "\n" + original)] {
                choices.append(.presetChoice(alias, in: scope))
            } else if renamed == "Default", original != renamed {
                let factoryKeyboard = scope == Self.shortcuts && !original.contains(" ")
                let factoryEffect = original.hasSuffix(" Default") && EffectPresetStore.reference[scope]?["Default"] != nil
                if factoryKeyboard || factoryEffect { choices.append(.presetChoice("Default", in: scope)) }
            }
        }
        return choices
    }

    func save(in defaults: UserDefaults) {
        if !aliases.isEmpty, defaults.dictionary(forKey: Self.key) as? [String: String] != aliases {
            defaults.set(aliases, forKey: Self.key)
        }
    }

    static func name(_ original: String) -> String {
        guard let first = original.split(separator: " ", maxSplits: 1).first, first.utf8.count == 8,
              fingerprint(first.lowercased()) == "rFkba2swZcgIYHdVwSfIr1+sJCMaAeVVG2/1FKzPEyc=" else { return original }
        let suffix = original.dropFirst(first.count)
        return suffix == " Default" ? "Default" : "Default" + suffix
    }

    private static func fingerprint(_ string: String) -> String {
        Data(SHA256.hash(data: Data(string.utf8))).base64EncodedString()
    }
}
