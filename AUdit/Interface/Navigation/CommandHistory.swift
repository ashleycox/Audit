import Foundation

/// Recent searches can contain personal information. Keep them alongside
/// personal favourites on this Mac, even when the search starts in a project.
/// Only a deliberate project pin writes to the project.
@MainActor @Observable final class CommandHistory {
    static let personalKey = "commandPalettePinned"
    static let projectKey = "project.commandPins"
    static let queriesKey = "commandPalette.recentQueries"
    static let commandsKey = "commandPalette.recentCommands"
    private let application: UserDefaults
    private let project: ProjectPreferences?
    private(set) var personal: Set<String>
    private(set) var additions: Set<String>
    private(set) var searches: [String]
    private(set) var recent: [String]

    var isProject: Bool { project != nil }
    var pinned: Set<String> { personal.union(additions) }

    init(application: UserDefaults = .standard, project: ProjectPreferences? = nil) {
        self.application = application
        self.project = project
        personal = Self.pins(application.string(forKey: Self.personalKey))
        additions = Self.pins(project?.explicitValues[Self.projectKey] as? String)
        let enabled = WorkPrivacy.enabled(WorkPrivacy.commands, in: project?.defaults ?? application)
        searches = enabled ? Array((application.stringArray(forKey: Self.queriesKey) ?? []).prefix(10)) : []
        var seen = Set<String>()
        recent = enabled ? (application.stringArray(forKey: Self.commandsKey) ?? []).prefix(10)
            .compactMap(Self.canonicalID).filter { seen.insert($0).inserted } : []
    }

    // A command may have two historic bindings for one menu action.
    // Keep the stored shortcut IDs intact, combining only palette entries.
    private static func canonicalID(_ id: String) -> String? {
        guard id != EditorCommand.retiredPracticeID else { return nil }
        return EditorCommand(rawValue: id)?.menuCommand.rawValue ?? id
    }

    private static func pins(_ encoded: String?) -> Set<String> {
        Set((encoded ?? "").split(separator: ",").compactMap { canonicalID(String($0)) })
    }

    func toggle(_ command: EditorCommand, inProject: Bool) {
        let key = inProject ? Self.projectKey : Self.personalKey
        guard let store = inProject ? project?.defaults : application else { return }
        var values = inProject ? additions : personal
        let id = command.menuCommand.rawValue
        if !values.insert(id).inserted { values.remove(id) }
        if values.isEmpty { store.removeObject(forKey: key) }
        else { store.set(values.sorted().joined(separator: ","), forKey: key) }
        if inProject { additions = values } else { personal = values }
    }

    func remember(_ command: EditorCommand?, query: String) {
        guard WorkPrivacy.enabled(WorkPrivacy.commands, in: project?.defaults ?? application) else { return }
        func adding(_ value: String, to values: [String]) -> [String] {
            [value] + values.filter { $0.caseInsensitiveCompare(value) != .orderedSame }.prefix(9)
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            searches = adding(String(text.prefix(200)), to: searches)
            application.set(searches, forKey: Self.queriesKey)
        }
        guard let command else { return }
        recent = adding(command.menuCommand.rawValue, to: recent)
        application.set(recent, forKey: Self.commandsKey)
    }

    func clear() {
        searches.removeAll()
        recent.removeAll()
        application.removeObject(forKey: Self.queriesKey)
        application.removeObject(forKey: Self.commandsKey)
    }
}
