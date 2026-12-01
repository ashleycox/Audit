import AppKit

@MainActor enum LayeredSaveWarning {
    enum Choice { case mix, project, cancel }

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

    static func alert(for url: URL) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Save the mix to “" + url.lastPathComponent + "”?"
        alert.informativeText = "This writes the audible mix to the audio file. To keep separate tracks, effects and recording settings for later editing, save a project."
        alert.addButton(withTitle: "Save Mix")
        alert.addButton(withTitle: "Save Project As…")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.window.identifier = .init("AUdit.Surface.Save Audio Mix")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don’t show again"
        alert.suppressionButton?.setAccessibilityIdentifier("layeredSave.suppress")
        return alert
    }

    static func present(for url: URL) -> (Choice, Bool) {
        let alert = alert(for: url)
        let response = alert.runModal()
        let choice: Choice
        switch response {
        case .alertFirstButtonReturn: choice = .mix
        case .alertSecondButtonReturn: choice = .project
        default: choice = .cancel
        }
        return (choice, alert.suppressionButton?.state == .on)
    }
}
