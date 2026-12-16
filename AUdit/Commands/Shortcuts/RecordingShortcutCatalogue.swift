import Foundation

/// Retain these identifiers when a disclosure expands or when the visible
/// title changes (for example while a loopback test is running).
@MainActor enum RecordingShortcutCatalogue {
    private static let fields: [(String, String, String)] = [
        ("analysisRecipe.name", "Recipe name", "Focus"),
        ("analysisRecipe.save", "Save New", "Activate"),
        ("analysisRecipe.update", "Update…", "Activate"),
        ("analysisRecipe.reload", "Reload", "Activate"),
        ("analysisRecipe.rename", "Rename", "Activate"),
        ("analysisRecipe.remove", "Delete…", "Activate"),
        ("generator.speech.example", "Sample text", "Focus"),
        ("generator.speech.listen", "Preview or stop voice", "Activate"),
        ("meter.example", "Meter example", "Activate"),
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
        id.hasPrefix("activity.") || id.hasPrefix("analysisRun.") || id.hasPrefix("analysisRecipe.") || id.hasPrefix("captionCheck.") || ["generator.speech.language", "generator.speech.example", "generator.speech.listen", SpeechVoicePlan.key,
         "generator.length", "generator.toneChannels", "generator.relativePhase"].contains(id) ||
            id == "meter.example" || id.hasPrefix("storage.") || ["history.restore", "history.archive", "history.reveal", "recording.reviewTake"].contains(id) ||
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
        for (id, title) in [("restore", "Restore to Project…"), ("archive", "Archive Take…"), ("reveal", "Reveal in Finder")] {
            result.insert(.init(kind: "control", context: "Recording History", name: "history." + id, action: "Activate", label: title))
        }
        result.insert(.init(kind: "control", context: "Recording Warnings", name: "recording.reviewTake", action: "Activate", label: "Review Take…"))
        for scope in ["AUdit Settings", "Project Settings"] {
            result.insert(.init(kind: "control", context: scope, name: "storage.review", action: "Activate", label: "Review Local Storage…"))
        }
        for (id, title) in [("clear", "Clear Waveform Cache"), ("refresh", "Refresh"), ("done", "Done")] {
            result.insert(.init(kind: "control", context: "Local Storage", name: "storage." + id, action: "Activate", label: title))
        }
        for (id, label) in [("generator.speech.language", "Voice language"), (SpeechVoicePlan.key, "Use on this Mac")] {
            result.insert(.init(kind: "control", context: "Generate Text to Speech", name: id, action: "Activate", label: label))
        }
        for scope in ["Generate Tone", "Generate Noise", "Insert Silence at Playhead"] {
            result.insert(.init(kind: "control", context: scope, name: "generator.length", action: "Activate", label: "Insertion length"))
        }
        for scope in ["Generate Tone", "Replace Selection with Tone"] {
            result.insert(.init(kind: "control", context: scope, name: "generator.toneChannels", action: "Activate", label: "Channel signals"))
            result.insert(.init(kind: "control", context: scope, name: "generator.relativePhase", action: "Focus", label: "Phase per channel (degrees)"))
        }
        return result.union(CaptionCheckView.targets).union(AnalysisRunView.targets).union(ActivityView.targets)
    }
}
