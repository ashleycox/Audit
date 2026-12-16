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
        "generator.speech.manageVoices", "shortcutLibrary.v1", "pointer.dragThreshold", "pointer.edgeSpeed", "pointer.reverseScroll"
    ])

    private enum Value {
        case number, flag, text, data, exportSetups, effectValues, effectPresets, profile(AudioEncoding), targets(AudioEncoding)

        func accepts(_ value: Any) -> Bool {
            switch self {
            case .text: return value is String
            case .number, .flag:
                guard let number = value as? NSNumber else { return false }
                // NSNumber bridges booleans to 0 and 1. Do not accept a
                // switch for a numeric field, even in a hand-edited file.
                let boolean = CFGetTypeID(number) == CFBooleanGetTypeID()
                if case .flag = self { return boolean }
                return !boolean && number.doubleValue.isFinite
            case .data: return value is Data
            case .exportSetups:
                guard let data = value as? Data else { return false }
                return (try? ExportSetup.decode(data)) != nil
            case .effectValues:
                guard let values = value as? [String: Double] else { return false }
                return values.values.allSatisfy(\.isFinite)
            case .effectPresets:
                guard let sets = value as? [String: [String: Double]] else { return false }
                return sets.values.allSatisfy { $0.values.allSatisfy(\.isFinite) }
            case .profile(let format): return ProjectEncoderOverrides.decode(value as? Data, format: format) != nil
            case .targets: return DeliverySpecification.decode(value as? Data) != nil
            }
        }
    }

    private var types: [String: Value] = [:]

    init(_ entries: [SettingEntry]) {
        for entry in entries where entry.encoder == nil && !Self.shared.contains(entry.key) && entry.pane != .shortcuts {
            switch entry.factory {
            case is Bool: types[entry.key] = .flag
            case is NSNumber: types[entry.key] = .number
            case is String: types[entry.key] = .text
            default: types[entry.key] = .data
            }
        }
        for format in AudioEncoding.allCases {
            types[ProjectEncoderOverrides.key(format)] = .profile(format)
            types[DeliverySpecification.key(format)] = .targets(format)
        }
        for key in Self.folders { types[key] = .data }
        for key in ["documentLayouts", "projectTemplates", "builtInChains"] { types[key] = .data }
        for key in ["showSelectionControls", "showEditorTransport", "trackHeader.mute", "trackHeader.solo",
                    "trackHeader.arm", "trackHeader.settings", "trackHeader.meter"] { types[key] = .flag }
        types[CommandHistory.projectKey] = .text
        types[ExportSetup.key] = .exportSetups
        for effect in EffectDefinition.all {
            types["effect.last." + effect.title] = .effectValues
            types["effect.presets." + effect.title] = .effectPresets
        }
    }

    func accepts(_ key: String, value: Any) -> Bool {
        if key.hasPrefix("plugin.editor.") {
            // Earlier settings included the VST bundle path. Only a class
            // or Audio Unit identifier may travel with a project.
            guard !key.contains("/"), let choice = value as? String else { return false }
            return ["vendor", "parameters", "default"].contains(choice)
        }
        return types[key]?.accepts(value) == true
    }
}
