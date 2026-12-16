import Foundation

enum EffectPresetStore {
    static func migratePresetNames(in defaults: UserDefaults, migration: inout PresetNameMigration) {
        for effect in EffectDefinition.all {
            let presets = userPresets(for: effect, defaults: defaults)
            let legacy = presets.keys.filter { PresetNameMigration.name($0) != $0 || $0 == "Default" }
            migration.reserveNames(legacy, among: Array(presets.keys), in: effect.title)
            // Move the values and update the opening preset preference in the same
            // migration. The name resolver also keeps aliases for exported shortcuts.
            var renamed = presets
            for name in legacy {
                renamed[migration.resolved(name, in: effect.title)] = renamed.removeValue(forKey: name)
            }
            if renamed != presets { defaults.set(renamed, forKey: "effect.presets." + effect.title) }
            let key = "effect.start." + effect.title
            if let choice = defaults.string(forKey: key), choice.hasPrefix("preset.") {
                let name = String(choice.dropFirst("preset.".count))
                if legacy.contains(name) || PresetNameMigration.name(name) != name {
                    defaults.set("preset." + migration.resolved(name, in: effect.title), forKey: key)
                }
            }
        }
    }

    static func userPresets(for effect: EffectDefinition, defaults: UserDefaults = .standard) -> [String: [String: Double]] {
        defaults.dictionary(forKey: "effect.presets." + effect.title) as? [String: [String: Double]] ?? [:]
    }

    static func names(for effect: EffectDefinition) -> [String] {
        Array(Set(factory(for: effect).keys).union(userPresets(for: effect).keys)).sorted()
    }

    // The bundled JSON is keyed first by effect title, then by preset name. Each preset maps
    // renderer parameter identifiers to numeric values.
    static let reference: [String: [String: [String: Double]]] = {
        guard let url = Bundle.main.url(forResource: "FactoryEffectPresets", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: [String: [String: Double]]].self, from: data) else { return [:] }
        return values
    }()

    static func factory(for effect: EffectDefinition) -> [String: [String: Double]] {
        (reference[effect.title] ?? [:]).merging(native(for: effect)) { first, _ in first }
    }

    private static func native(for effect: EffectDefinition) -> [String: [String: Double]] {
        switch effect {
        case .basic(.gain): ["Half amplitude": ["value": -6.020599913279624], "Double amplitude": ["value": 6.020599913279624]]
        case .basic(.normalize): ["Leave 1 dB headroom": ["value": -1], "Full scale": ["value": 0]]
        case .basic(.noise): ["Gentle clipboard reduction": ["value": 40, "profile": 0],
                              "Changing background": ["profile": 2, "averaging": 0.75, "value": 45],
                              "Shaped hiss reduction": ["profile": 3, "value": 65]]
        case .basic(.echo): ["Single repeat": ["value": 240, "feedback": 0, "wet": 50, "tail": 1],
                             "Stereo repeats": ["value": 320, "feedback": 55, "echoCount": 6, "pingPong": 1, "tail": 1]]
        case .basic(.reverb): ["Small room": ["value": 25, "decay": 0.35, "delayScale": 65],
                               "Long hall": ["value": 45, "decay": 3.4, "delayScale": 150]]
        case .catalog(.adaptiveDenoise): ["Air conditioning": ["adapt": 2, "depth": 10], "Street noise": ["adapt": 0.35, "depth": 8]]
        case .catalog(.humRemoval): ["50 Hz mains": ["fundamental": 50], "60 Hz mains": ["fundamental": 60]]
        case .catalog(.reduceReverb): ["Spoken word": ["decayMS": 420, "depth": 10], "Large room": ["decayMS": 1250, "depth": 15]]
        case .catalog(.mouthClicks): ["Light clicks": ["contrast": 5, "widthMS": 1], "Strong clicks": ["contrast": 12, "widthMS": 3]]
        case .catalog(.restoreGaps): ["Short dropouts": ["repairType": 1], "Overloaded peaks": ["repairType": 2]]
        case .catalog(.shapeVolume): ["Centre dip": ["start": 0, "middle": -12, "end": 0, "position": 50]]
        case .catalog(.spectrum):
            ["Cut high frequencies": ["band_4000": -6, "band_8000": -12, "band_16000": -18]]
        case .catalog(.dynamics):
            ["Soft saturation": ["point_-100": -85, "point_-50": -60, "point_50": 60, "point_100": 85]]
        case .catalog(.doppler): ["Approach and recede": ["start": 115, "middle": 100, "end": 85]]
        case .catalog(.loudness): ["Broadcast −23 LUFS": ["target": -23, "ceiling": -1],
                                 "Spoken word −16 LUFS": ["target": -16, "ceiling": -1]]
        default: [:]
        }
    }
}
