import AppKit

extension EditorCommand {
    @MainActor func title(in document: NSDocument?) -> String {
        if self == .toggleAnalysisPane, AnalysisWindows.paneIsOpen(document) { return "Hide Analysis Pane" }
        // Save As can offer both formats after a sound has acquired
        // tracks. The dedicated project document only writes packages.
        if self == .saveAs, document is TimelineDocument { return EditorCommand.saveProjectAs.title }
        if let sound = document as? SoundDocument, sound.timelineSession != nil {
            if self == .saveAs { return "Save Mix or Project As…" }
            if self == .saveDocument, sound.needsProjectDestination {
                return sound.fileURL == nil ? "Save Mix or Project…" : "Save Mix"
            }
        }
        if let timeline = document?.activeTimeline {
            if self == .record { return timeline.recordButtonTitle }
            if self == .addDefaultTrack { return timeline.newTrackFormat == .mono ? "Add Track (Mono)" : "Add Track (Stereo)" }
        }
        return title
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
