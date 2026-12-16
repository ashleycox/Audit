import Foundation

/// An edit's physical splice, clipboard contents and undo record are
/// independent of where the user wants to continue editing.
enum PostEditFamily: String, CaseIterable {
    case deletion, paste, mix, replace, overwrite, insert, effect

    var key: String { "postEdit." + rawValue }
    var title: String {
        switch self {
        case .deletion: "Cut or Delete"
        case .paste: "Paste"
        case .mix: "Mix"
        case .replace: "Replace"
        case .overwrite: "Overwrite"
        case .insert: "Insert or generate"
        case .effect: "Effects and processing"
        }
    }

    enum Rule: String, CaseIterable {
        case standard = "Standard"
        case join = "Collapse at the join"
        case result = "Select changed audio"
        case retain = "Keep previous range"
    }

    static func clipboardCommand(_ command: EditorCommand) -> Self {
        switch command {
        case .cut, .deleteSelection: .deletion
        case .replaceClipboard: .replace
        case .mixClipboard: .mix
        case .overwriteClipboard: .overwrite
        case .mute, .trim: .effect
        default: .paste
        }
    }

    func resolve(defaults: UserDefaults, previous: Range<Int>, head: Int, result: Range<Int>,
                 position: Int, duration: Int, changed: Range<Int>? = nil) -> (selection: Range<Int>, position: Int) {
        let bounds = 0..<duration
        let material = (changed ?? result).clamped(to: bounds)
        let join = material.lowerBound
        switch Rule(rawValue: defaults.string(forKey: key) ?? "") ?? .standard {
        case .standard: return (result.clamped(to: bounds), min(duration, max(0, position)))
        case .join: return (join..<join, join)
        case .result: return (material, join)
        case .retain: return (previous.clamped(to: bounds), min(duration, max(0, head)))
        }
    }
}

extension TimelineSession {
    /// Keep running playback at the transport's mapped frame. A stopped
    /// cursor is free to follow the rule alongside the two brackets.
    func finishEdit(_ family: PostEditFamily, previous: Range<Int>, head: Int, result: Range<Int>,
                    cursor: Int, changed: Range<Int>? = nil) {
        let state = family.resolve(defaults: defaults, previous: previous, head: head, result: result,
                                   position: cursor, duration: duration, changed: changed)
        selection = state.selection
        if !playing && status != "Preparing playback" { position = state.position }
    }
}
