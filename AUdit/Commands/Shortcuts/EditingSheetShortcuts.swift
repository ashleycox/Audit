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

    static let targets = Set(actions.map(\.target))
}
