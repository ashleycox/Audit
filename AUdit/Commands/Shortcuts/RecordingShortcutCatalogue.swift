import Foundation

/// Retain these identifiers when a disclosure expands or when the visible
/// title changes (for example while a loopback test is running).
@MainActor enum RecordingShortcutCatalogue {
    private static let fields: [(String, String, String)] = [
        ("recording.warningType", "Recording type", "Activate"),
        ("equipment.expand", "Equipment roles", "Activate"),
        ("equipment.name", "Role name", "Focus"),
        ("equipment.direction", "Use for", "Activate"),
        ("equipment.stereo", "Stereo input", "Activate"),
        ("equipment.save", "Add or rename equipment role", "Activate"),
        ("equipment.remove", "Remove Role", "Activate"),
        ("equipment.channels", "Local channels", "Activate"),
        ("equipment.verify", "Allow live inputs on this output and channel pair", "Activate"),
        ("calibration.channel", "Return channel", "Activate"),
        ("calibration.rate", "Recording sample rate", "Activate"),
        ("calibration.refresh", "Refresh Interfaces", "Activate"),
        ("calibration.units", "Offset units", "Activate"),
        ("calibration.run", "Run or cancel loopback test", "Activate"),
        ("calibration.save", "Save Correction", "Activate")
    ]
    private static let quick: [(String, String, String)] = [
        ("quickRecording.suggest", "Suggest a trigger and history", "Activate"),
        ("quickRecording.suggestTrigger", "Suggested trigger", "Activate"),
        ("quickRecording.suggestThreshold", "Suggested threshold", "Focus"),
        ("quickRecording.suggestHistory", "Suggested history", "Focus")
    ]

    static func isStable(_ id: String) -> Bool {
        id.hasPrefix("recordPath.") || id == "recording.warningType" || id.hasPrefix("equipment.") || id.hasPrefix("calibration.") ||
            id.hasPrefix("quickRecording.suggest") || id == "quickRecording.loadTrigger"
    }

    static var targets: Set<ShortcutTarget> {
        var result = Set<ShortcutTarget>()
        for scope in ["AUdit Settings", "Project Settings"] {
            for (id, title, verb) in fields where scope == "AUdit Settings" || !id.hasPrefix("calibration.") {
                result.insert(.init(kind: "control", context: scope, name: id, action: verb, label: title))
            }
        }
        for (id, title, verb) in quick {
            result.insert(.init(kind: "control", context: "Recording Preset", name: id, action: verb, label: title))
        }
        result.insert(.init(kind: "control", context: "Quick Recording", name: "quickRecording.loadTrigger",
                            action: "Activate", label: "Load Trigger"))
        for scope in ["Quick Recording", "Record Audio", "Record in Selection", "Dictation Input", "Multitrack"] {
            result.insert(.init(kind: "control", context: scope, name: "recordPath.open", action: "Activate", label: "Recording path"))
        }
        for (id, title) in [("check", "Check or finish checking inputs"), ("refresh", "Refresh"), ("done", "Done")] {
            result.insert(.init(kind: "control", context: "Recording Path", name: "recordPath." + id, action: "Activate", label: title))
        }
        return result
    }
}
