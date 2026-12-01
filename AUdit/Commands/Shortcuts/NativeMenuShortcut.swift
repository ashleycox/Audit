import AppKit

enum NativeMenuShortcut: String, CaseIterable {
    case hide = "Hide AUdit"
    case hideOthers = "Hide Others"
    case quit = "Quit AUdit"
    case minimise = "Minimise"

    var target: ShortcutTarget {
        ShortcutTarget(kind: "menu", context: self == .minimise ? "Window" : "AUdit", name: rawValue, action: "Choose")
    }

    var factoryChord: ShortcutChord {
        switch self {
        case .hide: .init("h", .command)
        case .hideOthers: .init("h", [.command, .option])
        case .quit: .init("q", .command)
        case .minimise: .init("m", .command)
        }
    }

    @MainActor var selector: Selector {
        switch self {
        case .hide: #selector(NSApplication.hide(_:))
        case .hideOthers: #selector(NSApplication.hideOtherApplications(_:))
        case .quit: #selector(NSApplication.terminate(_:))
        case .minimise: #selector(NSWindow.performMiniaturize(_:))
        }
    }

    // Factory chords have explicit owners. Validation can reserve a standard macOS shortcut
    // for its native selector while still exposing it in the catalogue.
    static let protectedOwners = Dictionary(uniqueKeysWithValues: allCases.map { ($0.factoryChord, $0.target) })
}
