import Foundation

/// Use stable identifiers across Play/Stop changes. The shortcut catalogue
/// can show every available operation before either sheet has been opened.
enum EditingSheetShortcuts {
    static let clipboards = "Audio Clipboards"
    static let takes = "Takes and Comping"

    /// Accept presets saved when SwiftUI exposed the picker role instead
    /// of the label. Never calculate old names from the current view order.
    static func previous(scope: String, name: String, verb: String) -> ShortcutTarget? {
        let old: String?
        switch scope {
        case "Batch Step":
            old = name == "Operation" ? "PopUpButton" : nil
        case "Effect Chain":
            old = ["Presets": "MenuButton (2)", "Add Effect": "MenuButton"][name]
        case "Selection Plug-in Chain", "Master Effects", "Track Effects":
            old = ["Move Up": "chevron.up", "Move Down": "chevron.down"][name]
        case "Expression Evaluator":
            old = ["Formula": "TextField", "Load Preset": "MenuButton (2)", "Insert Source": "MenuButton"][name]
        case "Speech Converter", "Transcribe Audio":
            old = ["generator.speech.voice": "Voice", "generator.speech.rate": "Speaking rate"][name]
        case "Sample Editor":
            old = ["Channel": "PopUpButton", "View": "PopUpButton (2)", "Scale": "PopUpButton (3)",
                   "Context": "PopUpButton (4)"][name]
        case "Export Timeline":
            old = ["Audio": "PopUpButton", "Output rate": "PopUpButton (2)"][name]
        case "Effects Rack":
            old = ["Add Effect": "MenuButton", "Rack steps": "Outline"][name]
        default:
            // The effect sheet originally exposed anonymous AppKit menu
            // and image names. Preserve keys assigned to those controls.
            old = (name == "Presets" || name == "Remove Preset") && EffectDefinition(title: scope) != nil ?
                (name == "Presets" ? "MenuButton" : "minus") : nil
        }
        return old.map { ShortcutTarget(kind: "control", context: scope, name: $0, action: verb) }
    }

    struct Entry: Sendable {
        let target: ShortcutTarget
        let key: String?
    }

    static let actions: [Entry] = {
        func action(_ id: String, _ label: String, _ key: String? = nil, verb: String = "Activate") -> Entry {
            let context = id.hasPrefix("takes.") ? takes : clipboards
            return Entry(target: .init(kind: "control", context: context, name: id, action: verb, label: label), key: key)
        }
        return [
            action("clipboards.slots", "Saved clipboards", verb: "Focus"),
            action("clipboards.name", "Name", verb: "Focus"),
            action("clipboards.rename", "Rename"), action("clipboards.clear", "Clear…"),
            action("clipboards.store", "Store Current Clipboard", "s"),
            action("clipboards.play", "Play or Stop", "p"), action("clipboards.loop", "Loop", "l"),
            action("clipboards.paste", "Paste", "i"), action("clipboards.mix", "Mix", "m"),
            action("clipboards.replace", "Replace Selection", "r"), action("clipboards.overwrite", "Overwrite", "o"),
            action("clipboards.recall", "Recall", "c"), action("clipboards.cancel", "Cancel"),
            action("takes.lanes", "Take lanes", verb: "Focus"),
            action("takes.previous", "Previous Take", "b"), action("takes.next", "Next Take", "n"),
            action("takes.compare", "Hold to Compare", "h"), action("takes.undo", "Undo Passage", "z"),
            action("takes.first", "Start frame", verb: "Focus"), action("takes.last", "Finish frame", verb: "Focus"),
            action("takes.fade", "Crossfade (ms)", verb: "Focus"), action("takes.whole", "Whole Take", "w"),
            action("takes.link", "Linked microphones", "g"), action("takes.context", "In mix", "m"),
            action("takes.loop", "Loop", "l"), action("takes.play", "Play Take", "p"),
            action("takes.comp", "Play Comp", "c"), action("takes.current", "Play Current", "o"),
            action("takes.stop", "Stop", "s"), action("takes.use", "Use Passage", "u"), action("takes.done", "Done")
        ]
    }()

    // Register built-in controls and parameters before first presentation.
    // Installed plug-ins can add their own controls to the active scope.
    static let targets: Set<ShortcutTarget> = {
        var all = Set(actions.map(\.target))
        for (id, label) in [("playbackOutput.volume", "Playback volume"), ("playbackOutput.balance", "Left/right balance")] {
            for action in ["Increase", "Decrease"] {
                all.insert(.init(kind: "control", context: "Playback Output", name: id, action: action, label: label))
            }
        }
        for (id, label) in [(PlaybackChannelMode.key, "Playback channel mode"), ("playbackOutput.inherit", "Use AUdit Setting"),
                            ("playbackOutput.neutral", "Restore Stereo, Full Volume and Centre Balance"), ("playbackOutput.resetLevels", "Restore Full Volume and Centre Balance")] {
            all.insert(.init(kind: "control", context: "Playback Output", name: id, action: "Activate", label: label))
        }
        func controls(_ scope: String, _ buttons: [String], fields: [String] = []) {
            for name in buttons {
                all.insert(.init(kind: "control", context: scope, name: name, action: "Activate"))
            }
            for name in fields {
                all.insert(.init(kind: "control", context: scope, name: name, action: "Focus"))
            }
        }
        controls("Sample Editor", ["Previous", "Next", "Set Value", "Interpolate", "Find Next Jump", "Play Original",
                                   "Play Repair", "Stop", "Revert All", "Cancel", "Apply", "Channel", "View", "Scale", "Context", "Undo", "Redo", "Previous Jump", "Difference"],
                 fields: ["Frame", "Sample", "Minimum jump", "Repair frames", "Repair length", "Sample graph"])
        for name in ["Repair length", "Sample graph"] {
            for verb in ["Increase", "Decrease"] {
                all.insert(.init(kind: "control", context: "Sample Editor", name: name, action: verb))
            }
        }
        controls("Effects Rack", ["Bypass rack", "Freeze", "Add Effect", "Add Plug-ins…", "Channels", "Insertion range", "Step channels", "Move Up",
                                  "Move Down", "Remove", "Bypass step", "Use Selection", "Use Entire Clip", "Edit Plug-in…",
                                  "Play Original", "Play Rack", "Stop", "Match loudness", "Render to Audio", "Cancel", "Apply",
                                  "Previous Step", "Next Step"], fields: ["Rack steps"])
        for effect in EffectDefinition.all {
            for parameter in effect.parameters(for: 2) {
                let discrete = parameter.hasFixedChoices
                let id = (discrete ? "effectParameter." : "rack.parameter.") + parameter.id
                let label = parameter.id == "value" ? "Main parameter" : parameter.label
                all.insert(.init(kind: "control", context: "Effects Rack", name: id,
                                 action: discrete ? "Activate" : "Focus", label: label))
            }
        }
        for scope in ["Effects Rack", "Effect Chain", "Selection Plug-in Chain"] + EffectDefinition.all.map(\.title) {
            all.insert(.init(kind: "control", context: scope, name: "Listening Options", action: "Activate", label: "Listening Options"))
        }
        for (id, label) in [("plugin.changed", "Rescan Changed"), ("plugin.retry", "Retry or Enable Plug-in"),
                            ("plugin.disable", "Disable on This Mac")] {
            all.insert(.init(kind: "control", context: "AUdit Settings", name: id, action: "Activate", label: label))
        }
        controls("File Information", ["Choose Artwork…", "Remove Artwork", "Apply Information", "Cancel"])
        controls("Amplitude Statistics", ["Analyse", "Done", "Cancel"])
        for (key, label) in EmbeddedSoundInfo.fields {
            all.insert(.init(kind: "control", context: "File Information", name: "fileInfo." + key, action: "Focus", label: label))
        }
        for (id, title) in [("fileInfo.dismiss", "Done or Cancel"), ("rack.locate", "Locate Original…"), ("rack.copy", "New Rendered Copy")] {
            all.insert(.init(kind: "control", context: "File Information", name: id, action: "Activate", label: title))
        }
        let timing = ["Add", "Update", "Remove", "Clear", "Play Original", "Play Corrected", "Stop", "Cancel", "Apply", "Channel", "Undo", "Redo", "Review", "Previous Suspect", "Next Suspect", "Find Nearest Point", "Previous Page", "Next Page", "Loop at point", "Keep Manual Changes and Merge", "Replace All Points"]
        controls("Align Recording", timing + ["Reference", "Choose File…", "Reference channel", "Match Audio", "Play Reference", "Invert polarity", "Lead-in", "Use"],
                 fields: ["Source frame", "Reference frame", "Interval (s)", "Search ± (s)", "Minimum confidence"])
        controls("Restore Speed", timing + ["Measure Tone"], fields: ["Source frame", "Reference (Hz)", "Speed (%)"])
        controls("Import Timeline", ["Choose Timeline…", "Project rate", "Cancel", "Open Project"])
        controls("Export Timeline", ProjectInterchange.Format.allCases.map(\.title) + ["Audio", "Output rate", "Restore Last Value", "Use Mix", "Trim to Clips", "Include complete sources", "Include source metadata", "Cancel", "Export…", "Show in Finder", "Done"],
                 fields: ["Format", "Handles (seconds)"])
        all.formUnion(ProcessingShortcuts.targets)
        return all
    }()
}
