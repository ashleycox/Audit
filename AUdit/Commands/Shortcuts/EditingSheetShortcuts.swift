import Foundation

/// Use stable identifiers across Play/Stop changes. The shortcut catalogue
/// can show every available operation before either sheet has been opened.
enum EditingSheetShortcuts {
    static let clipboards = "Audio Clipboards"
    static let takes = "Takes and Comping"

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
            action("takes.first", "Start frame", verb: "Focus"), action("takes.last", "Finish frame", verb: "Focus"),
            action("takes.fade", "Crossfade (ms)", verb: "Focus"), action("takes.whole", "Whole Take", "w"),
            action("takes.link", "Linked microphones", "g"), action("takes.context", "In mix", "m"),
            action("takes.loop", "Loop", "l"), action("takes.play", "Play Take", "p"),
            action("takes.comp", "Play Comp", "c"), action("takes.current", "Play Current", "o"),
            action("takes.stop", "Stop", "s"), action("takes.use", "Use Passage", "u"), action("takes.done", "Done")
        ]
    }()

    // Register the fixed controls before the first presentation. Variable
    // effect parameters and channel menus are discovered in their live scope.
    static let targets: Set<ShortcutTarget> = {
        var all = Set(actions.map(\.target))
        func controls(_ scope: String, _ buttons: [String], fields: [String] = []) {
            for name in buttons {
                all.insert(.init(kind: "control", context: scope, name: name, action: "Activate"))
            }
            for name in fields {
                all.insert(.init(kind: "control", context: scope, name: name, action: "Focus"))
            }
        }
        controls("Sample Editor", ["Previous", "Next", "Set Value", "Interpolate", "Find Next Jump", "Play Original",
                                   "Play Repair", "Stop", "Revert All", "Cancel", "Apply", "Channel", "View", "Context"],
                 fields: ["Frame", "Sample", "Minimum jump"])
        controls("Effects Rack", ["Bypass rack", "Freeze", "Add Effect", "Add Plug-ins…", "Channels", "Move Up",
                                  "Move Down", "Remove", "Bypass step", "Use Selection", "Use Entire Clip", "Edit Plug-in…",
                                  "Play Original", "Play Rack", "Stop", "Match loudness", "Cancel", "Apply"])
        let timing = ["Add", "Update", "Remove", "Clear", "Play Original", "Play Corrected", "Stop", "Cancel", "Apply", "Channel"]
        controls("Align Recording", timing + ["Reference", "Choose File…", "Reference channel", "Match Audio", "Play Reference", "Invert polarity"],
                 fields: ["Source frame", "Reference frame", "Interval (s)", "Search ± (s)"])
        controls("Restore Speed", timing + ["Measure Tone", "Previous Page", "Next Page", "Find Nearest Point"], fields: ["Source frame", "Reference (Hz)", "Speed (%)"])
        controls("Import Timeline", ["Choose Timeline…", "Project rate", "Cancel", "Open Project"])
        controls("Export Timeline", ["Audio", "Include complete sources", "Cancel", "Export…", "Show in Finder", "Done"],
                 fields: ["Handles (seconds)"])
        return all
    }()
}
