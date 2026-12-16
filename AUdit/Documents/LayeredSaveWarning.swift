import AppKit

@MainActor enum LayeredSaveWarning {
    enum Choice { case mix, project, cancel }

    enum Suppression: Int, CaseIterable {
        case ask, project, application

        var title: String {
            switch self {
            case .ask: "Ask next time"
            case .project: "Skip for this project"
            case .application: "Skip on this Mac"
            }
        }
    }

    enum CloseChoice { case project, discardArrangement, cancel }

    // An arrangement in an ordinary sound document needs an explicit close decision because an
    // audio file cannot preserve editable tracks.
    static func reviewClose() -> CloseChoice {
        let alert = NSAlert()
        alert.messageText = "Keep the editable tracks?"
        alert.informativeText = "An audio file stores the mix. Save a project to keep the separate tracks, effects and recording inputs."
        alert.addButton(withTitle: "Save Project…")
        alert.addButton(withTitle: "Close Without Project")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .project
        case .alertSecondButtonReturn: return .discardArrangement
        default: return .cancel
        }
    }

    static func alert(for url: URL, summary: String? = nil) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Save the mix to “" + url.lastPathComponent + "”?"
        alert.informativeText = "This writes the audible mix to the audio file. To keep separate tracks, effects and recording settings for later editing, save a project."
        if let summary { alert.informativeText += "\n\n" + summary }
        alert.addButton(withTitle: "Save Mix")
        alert.addButton(withTitle: "Save Project As…")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.window.identifier = .init("AUdit.Surface.Save Audio Mix")
        let scope = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 245, height: 28), pullsDown: false)
        scope.addItems(withTitles: Suppression.allCases.map(\.title))
        scope.setAccessibilityLabel("Save mix warning")
        scope.setAccessibilityIdentifier("layeredSave.suppress")
        scope.selectItem(at: Suppression.ask.rawValue)
        alert.accessoryView = scope
        return alert
    }

    static func present(for url: URL, summary: String) -> (Choice, Suppression) {
        let alert = alert(for: url, summary: summary)
        let response = alert.runModal()
        let choice: Choice
        switch response {
        case .alertFirstButtonReturn: choice = .mix
        case .alertSecondButtonReturn: choice = .project
        default: choice = .cancel
        }
        let index = (alert.accessoryView as? NSPopUpButton)?.indexOfSelectedItem ?? 0
        return (choice, Suppression(rawValue: index) ?? .ask)
    }
}
