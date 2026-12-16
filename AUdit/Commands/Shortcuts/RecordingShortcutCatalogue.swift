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
        ("recordSetup.project.source", "New project tracks › Input", "Activate"),
        ("recordSetup.project.channels", "New project tracks › Channels", "Activate"),
        ("recordSetup.project.first", "New project tracks › First channel", "Activate"),
        ("recordSetup.project.count", "New project tracks › Channel count", "Activate"),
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
        id.hasPrefix("recordSetup.") || id.hasPrefix("activity.") || id.hasPrefix("analysisRun.") || id.hasPrefix("analysisRecipe.") || id.hasPrefix("captionCheck.") || ["generator.speech.language", "generator.speech.example", "generator.speech.listen", SpeechVoicePlan.key,
         "generator.length", "generator.toneChannels", "generator.relativePhase"].contains(id) ||
            id == "meter.example" || id.hasPrefix("storage.") || ["history.restore", "history.archive", "history.reveal", "recording.reviewTake"].contains(id) ||
            id.hasPrefix("recordPath.") || id == "recording.warningType" || id.hasPrefix("equipment.") || id.hasPrefix("calibration.") ||
            id.hasPrefix("quickRecording.suggest") || id == "quickRecording.loadTrigger"
    }

    static func optionTargets(scope: String) -> Set<ShortcutTarget> {
        var rows = [("split", "Split take files", "Activate"),
                    ("seconds", "Seconds per part", "Focus"), ("megabytes", "Maximum MB per part", "Focus")]
        if scope == "Record Audio" || scope == "Record in Selection" {
            rows.append(("monitor", "Monitor input", "Activate"))
        }
        if scope != "Quick Recording" {
            rows += [("countdown", "Show countdown", "Activate"), ("warnings", "Show live input warnings", "Activate"),
                     ("quick", "Quick Recording…", "Activate")]
            for (id, label) in [("beats", "Count-in"), ("tempo", "Tempo"), ("preRoll", "Pre-roll")] {
                for verb in ["Increase", "Decrease"] { rows.append((id, label, verb)) }
            }
        }
        return Set(rows.map { ShortcutTarget(kind: "control", context: scope, name: "recordSetup." + $0.0, action: $0.2, label: $0.1) })
    }

    /// Route only controls which would be available after disclosure.
    /// Unavailable fields must never consume another command's key.
    static func availableOptions(scope: String, split: TakeFilePolicy.Rule, beats: Int = 0, monitor: Bool = false) -> [ShortcutTarget] {
        Array(optionTargets(scope: scope).filter { target in
            switch target.controlName {
            case "recordSetup.tempo": beats > 0
            case "recordSetup.seconds": split == .seconds
            case "recordSetup.megabytes": split == .megabytes
            case "recordSetup.monitor": monitor
            default: true
            }
        })
    }

    private static var setupTargets: Set<ShortcutTarget> {
        var result = Set<ShortcutTarget>()
        for scope in ["Quick Recording", "Record Audio", "Record in Selection", ProjectRecordingView.title] {
            func add(_ id: String, _ label: String, _ verb: String = "Activate") {
                result.insert(.init(kind: "control", context: scope, name: id, action: verb, label: label))
            }
            add("recordSetup.options", "Recording Options")
            result.formUnion(optionTargets(scope: scope))
            guard scope != "Quick Recording" else { continue }
            add("Input", "Input")
            add("First channel", "Channels")
            add("recordSetup.monitor", "Monitor input")
            add("recordSetup.refresh", "Refresh Inputs")
            add("recordSetup.check", "Check or finish checking inputs")
            add("recordPath.open", "Recording path")
            add("Cancel", "Cancel")
            if scope == ProjectRecordingView.title {
                add("recordSetup.tracks", "Tracks", "Focus")
                add("recordSetup.arm", "Arm for recording")
                add("recordSetup.first", "First channel")
                add("recordSetup.count", "Channel count")
                add("recordSetup.done", "Done")
                add("recordSetup.start", "Start Recording")
            } else {
                add("Record stereo pair", "Record stereo pair")
                add("Start Recording", "Start Recording")
                add("recording.pauseResume", "Pause or Resume")
                let stop = scope == "Record Audio" ? "Stop and Insert" : "Stop and Replace"
                add(stop, stop)
            }
        }
        result.insert(.init(kind: "control", context: "Multitrack", name: "recordSetup.show", action: "Activate", label: "Set Up Recording…"))
        result.insert(.init(kind: "control", context: "Multitrack", name: "recordSetup.stopFirst", action: "Activate", label: "Stop Recording on a New Track"))
        return result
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
        return result.union(setupTargets).union(CaptionCheckView.targets).union(AnalysisRunView.targets).union(ActivityView.targets)
    }
}
