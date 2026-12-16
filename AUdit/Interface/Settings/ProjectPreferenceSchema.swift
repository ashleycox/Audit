import Foundation

/// The schema covers persistent choices made both in Settings and in editor
/// controls. Only known keys with the expected storage type enter a live
/// preferences domain. Search-only aliases and action buttons own no data.
@MainActor struct ProjectPreferenceSchema {
    static let folders: Set<String> = ["scratchFolder", "takesFolder", "exportOutputFolder"]
    static let shared: Set<String> = SettingEntry.recordingSharedKeys.union([
        "launchAction", "automaticallyTileDocumentWindows", "newSoundRate", "newSoundChannels",
        "newProjectRate", "newProjectTemplate", "newM4AEncoding", "archivedTakeRetention",
        QuickRecordingPresets.menuBarKey, WarningPreference.voiceOverShortcut.rawValue, WaveformSession.preference,
        "auditionVolume", "auditionBalance", "expressionPresets", "customZoomSeconds",
        CommandHistory.personalKey, CommandHistory.commandsKey, CommandHistory.queriesKey,
        "generator.speech.manageVoices", "shortcutLibrary.v1", "pointer.dragThreshold", "pointer.edgeSpeed", "pointer.reverseScroll"
    ])

    /// Defaults take their factory values, labels and stable IDs from the
    /// same entries that feed the controls. A type with no rule fails closed.
    /// Search aliases and format headings are never storage keys.
    private(set) var rules: [String: Rule] = [:]
    private static let scalar = scalarRules
    private static let payload = payloadRules

    init(_ entries: [SettingEntry]) {
        for entry in entries where entry.encoder == nil && !Self.shared.contains(entry.key) && entry.pane != .shortcuts {
            if entry.factory is Bool { rules[entry.key] = .flag }
            else if let rule = Self.scalar[entry.key] ?? Self.payload[entry.key] { rules[entry.key] = rule }
            else if Self.isPlugin(entry.key) { rules[entry.key] = Self.editor }
        }
        // These are written by editing commands outside the settings window.
        rules[CommandHistory.projectKey] = Self.scalar[CommandHistory.projectKey]
        for key in ["documentLayouts", "projectTemplates", "builtInChains"] { rules[key] = Self.payload[key] }
        // Named sounds travel with the project, separate from the starting
        // values in Settings. Section resets and transfers leave them alone.
        for kind in GeneratorPreset.Kind.all {
            rules[kind.key] = .data { (try? GeneratorPreset.decode($0, for: kind)) != nil }
        }
        for format in AudioEncoding.allCases {
            rules[ProjectEncoderOverrides.key(format)] = .data { ProjectEncoderOverrides.decode($0, format: format) != nil }
            rules[DeliverySpecification.key(format)] = .data { DeliverySpecification.decode($0) != nil }
        }
        for effect in EffectDefinition.all {
            rules["effect.start." + effect.title] = .string { value in
                if value == "factory" || value == "last" { return true }
                return value.hasPrefix("preset.") && Rule.name(String(value.dropFirst("preset.".count)))
            }
            rules["effect.last." + effect.title] = .parameters(effect)
            rules["effect.presets." + effect.title] = .presets(effect)
        }
    }

    /// Storage is keyed by the Audio Unit component triplet or VST class,
    /// never by the path of a plug-in on the originating Mac.
    private static let editor = Rule.choices(["vendor", "parameters", "default"])

    static func isPlugin(_ key: String) -> Bool {
        let prefix = "plugin.editor."
        guard key.hasPrefix(prefix), key.utf8.count <= 256 else { return false }
        let id = key.dropFirst(prefix.count)
        if id.hasPrefix("vst3.") {
            let name = id.dropFirst(5)
            return !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { UInt32($0) != nil }
    }

    func accepts(_ key: String, value: Any) -> Bool {
        if Self.isPlugin(key) { return Self.editor.accepts(value) }
        return rules[key]?.accepts(value) == true
    }
}
