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
        recent = enabled ? Array((application.stringArray(forKey: Self.commandsKey) ?? []).prefix(10)) : []
    }

    private static func pins(_ encoded: String?) -> Set<String> {
        Set((encoded ?? "").split(separator: ",").map(String.init))
    }

    func toggle(_ command: EditorCommand, inProject: Bool) {
        let key = inProject ? Self.projectKey : Self.personalKey
        guard let store = inProject ? project?.defaults : application else { return }
        var values = inProject ? additions : personal
        if !values.insert(command.rawValue).inserted { values.remove(command.rawValue) }
        if values.isEmpty { store.removeObject(forKey: key) }
        else { store.set(values.sorted().joined(separator: ","), forKey: key) }
        if inProject { additions = values } else { personal = values }
    }

    func remember(_ command: EditorCommand, query: String) {
        guard WorkPrivacy.enabled(WorkPrivacy.commands, in: project?.defaults ?? application) else { return }
        func adding(_ value: String, to values: [String]) -> [String] {
            [value] + values.filter { $0.caseInsensitiveCompare(value) != .orderedSame }.prefix(9)
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            searches = adding(String(text.prefix(200)), to: searches)
            application.set(searches, forKey: Self.queriesKey)
        }
        recent = adding(command.rawValue, to: recent)
        application.set(recent, forKey: Self.commandsKey)
    }

    func clear() {
        searches.removeAll()
        recent.removeAll()
        application.removeObject(forKey: Self.queriesKey)
        application.removeObject(forKey: Self.commandsKey)
    }
}

extension EditorCommand {
    /// These are search terms, never alternative titles or identities.
    /// Dispatch continues to validate the original menu command.
    var searchAliases: String {
        switch self {
        case .trim: "crop keep selection"
        case .cut, .deleteSelection, .cutAllTracks, .deleteAllTracks: "remove selection ripple close gap"
        case .moveSelectionCloseGap: "ripple lift"
        case .moveSelectionLeaveSilence: "lift leave gap"
        case .processorPopClick, .sampleEditor, .processorInterpolate: "remove click declick repair pop"
        case .manageTakes: "comp comping assemble takes performances"
        case .shareProjectMix, .exportTracks, .exportSelection, .exportSound: "render bounce mixdown"
        case .saveProjectAs: "save editable layers arrangement"
        case .effectsRack, .editEffectChain, .editPluginChain, .trackEffects: "process render effects stack rack"
        case .findAudio: "sound silence gaps detection"
        case .projectSettings, .showSettings: "preferences options"
        default: ""
        }
    }

    func matchesSearch(_ terms: [Substring], title: String, menu: String) -> Bool {
        guard !terms.isEmpty else { return true }
        let index = [title, menu, helpTagText, searchAliases].joined(separator: " ")
        return terms.allSatisfy { index.localizedStandardContains(String($0)) }
    }
}
