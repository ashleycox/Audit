import Foundation

enum WarningPreference: String, CaseIterable {
    case layeredAudioSave = "warnAboutLayeredAudioSave"
    case voiceOverShortcut = "warnAboutVoiceOverShortcuts"

    func enabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: rawValue) as? Bool ?? true
    }

    func setEnabled(_ enabled: Bool, in defaults: UserDefaults) {
        defaults.set(enabled, forKey: rawValue)
    }

    // Reset both the persisted warnings and the current shortcut store's observable value so
    // the live Settings view reflects the restored policy.
    @MainActor static func reset(in defaults: UserDefaults, shortcuts: ShortcutStore) {
        for warning in allCases { defaults.removeObject(forKey: warning.rawValue) }
        shortcuts.warnAboutVoiceOverShortcuts = true
    }
}
