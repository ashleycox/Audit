import AppKit

extension EditorCommand {
    private static let contextMenuPrefix = "AUdit.ContextCommand."
    private static let trackMenuTitles: [Self: [String]] = [
        .toggleFocusedTrack: ["Add to Track Selection", "Remove from Track Selection"],
        .selectOnlyFocusedTrack: ["Select Only This Track", "Select Track"],
        .muteTracks: ["Mute", "Unmute"],
        .soloTracks: ["Solo", "Unsolo"],
        .setupRecording: ["Set Up Input…"],
        .armTracks: ["Arm for recording", "Disarm for recording"]
    ]
    private static let commandsByMenuTitle = Dictionary(grouping: allCases.flatMap { command in
        ([command.title] + (trackMenuTitles[command] ?? [])).map { ($0, command) }
    }, by: \.0).mapValues { $0.map(\.1) }

    var contextMenuIdentifier: String { Self.contextMenuPrefix + rawValue }

    @MainActor static func contextMenuCommand(for item: NSMenuItem) -> Self? {
        // Native menu commands are resolved by menuCommand(for:). This path recognizes the
        // separately marked context-menu copy, including items whose label changes with
        // track state.
        if let rawValue = item.representedObject as? String, Self(rawValue: rawValue) != nil { return nil }
        let identifier = AUditControlString(item, NSAccessibility.Attribute.identifier.rawValue)
        if identifier.hasPrefix(contextMenuPrefix) {
            return Self(rawValue: String(identifier.dropFirst(contextMenuPrefix.count)))
        }
        // SwiftUI transfers help to the native item, but its accessibility identifier can be dropped.
        guard let help = item.toolTip, help != item.title else { return nil }
        return commandsByMenuTitle[item.title]?.first { $0.helpTagText == help }
    }

    @MainActor static func menuCommand(for item: NSMenuItem) -> Self? {
        (item.representedObject as? String).flatMap(Self.init(rawValue:)) ?? contextMenuCommand(for: item)
    }

    func previousContextMenuTitles(for title: String) -> [String] {
        guard let titles = Self.trackMenuTitles[self], titles.contains(title) else { return [] }
        return titles.filter { $0 != title }
    }
}
