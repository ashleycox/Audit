import Foundation

/// This is an application preference. Opening an existing document must never
/// consult the launch choice, including when a project has its own settings.
enum DocumentLaunchAction: String, CaseIterable {
    static let key = "launchAction"

    // Keep all four existing raw values. In particular, choosing "No document"
    // is distinct from having no stored preference on a new installation.
    case choice, sound, project, open, none

    init(in defaults: UserDefaults) {
        self = Self(rawValue: defaults.string(forKey: Self.key) ?? "") ?? .choice
    }

    var title: String {
        switch self {
        case .choice: "Ask each time"
        case .sound: "New sound"
        case .project: "New project"
        case .open: "Open a file"
        case .none: "No document"
        }
    }
}
