import AppKit

extension EditorCommand {
    @MainActor func title(in document: NSDocument?) -> String {
        self == .toggleAnalysisPane && AnalysisWindows.paneIsOpen(document) ? "Hide Analysis Pane" : title
    }
}

/// Keep a context menu anchored to the audio the user clicked, even when another track is selected.
@MainActor final class SelectionAnalysisMenuItem: NSMenuItem, NSMenuItemValidation {
    private weak var sourceDocument: NSDocument?
    private var sourceTrack: UUID?
    private var command: EditorCommand? { (representedObject as? String).flatMap(EditorCommand.init(rawValue:)) }

    static func append(to menu: NSMenu, document: NSDocument?, track: UUID? = nil) {
        menu.addItem(.separator())
        for command: EditorCommand in [.toggleAnalysisPane, .describeAnalysisSelection, .findSimilarSelection, .openAnalysisCaptions] {
            let item = SelectionAnalysisMenuItem(title: command.title, action: #selector(performAnalysis(_:)), keyEquivalent: "")
            item.sourceDocument = document
            item.sourceTrack = track
            item.representedObject = command.rawValue
            item.target = item
            item.isEnabled = item.validateMenuItem(item)
            menu.addItem(item)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let sourceDocument, let command else { return false }
        if command == .toggleAnalysisPane { title = command.title(in: sourceDocument) }
        // Validate against the document and track that supplied this menu item. The source remains
        // the same if another window becomes foremost.
        return AnalysisWindows.can(command, document: sourceDocument, sourceTrack: sourceTrack)
    }

    @objc private func performAnalysis(_ sender: NSMenuItem) {
        guard let sourceDocument, let command else { return }
        AnalysisWindows.perform(command, document: sourceDocument, sourceTrack: sourceTrack)
    }
}
