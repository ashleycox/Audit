import AppKit
import Observation

@MainActor @Observable
final class UndoHistoryBrowserModel {
    private(set) weak var document: NSDocument?
    let history: DocumentUndoHistory
    let preview: HistoryPreview
    var search = "" {
        didSet {
            if search != oldValue { reconcileSelection() }
        }
    }
    var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue else { return }
            resetPreview()
            message = nil
        }
    }
    var previewStart = 0.0 {
        didSet {
            if previewStart != oldValue { preview.stop() }
        }
    }
    private var defaultPassage = 0.0..<0.0
    private(set) var scrollRequest = 0
    private(set) var message: String?

    init(document: NSDocument, history: DocumentUndoHistory, preview: HistoryPreview = HistoryPreview()) {
        self.document = document
        self.history = history
        self.preview = preview
        selectedID = history.currentID
        resetPreview()
    }

    var visibleEntries: [DocumentUndoHistory.Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = history.entries.reversed()
        guard !query.isEmpty else { return Array(entries) }
        return entries.filter { $0.name.localizedStandardContains(query) }
    }

    var selected: DocumentUndoHistory.Entry? { history.entries.first { $0.id == selectedID } }
    var current: DocumentUndoHistory.Entry? { history.entries.first { $0.id == history.currentID } }
    var isComparing: Bool { selected != nil && selectedID != history.currentID }

    // Use the live snapshot for the current entry so a transient change such as seeking does
    // not require adding a history entry.
    var selectedSnapshot: DocumentUndoHistory.AudioSnapshot? {
        isComparing ? selected?.snapshot : (selected == nil ? nil : currentSnapshot)
    }

    var currentSnapshot: DocumentUndoHistory.AudioSnapshot? { history.liveSnapshot ?? current?.snapshot }

    var comparisonDuration: Double {
        guard let selectedSnapshot else { return 0 }
        return max(selectedSnapshot.historyDuration, currentSnapshot?.historyDuration ?? 0)
    }

    // At least a short audible tail remains when setting a start near the end.
    var latestPreviewStart: Double { max(defaultPassage.lowerBound, comparisonDuration - 0.25) }
    var passage: Range<Double> {
        let start = min(max(0, previewStart), latestPreviewStart)
        let end = start == defaultPassage.lowerBound ? defaultPassage.upperBound : start + HistoryPreview.maximumSeconds
        return start..<max(start, min(comparisonDuration, end))
    }

    var canShowCurrent: Bool { history.currentID != nil && (isComparing || selectedID == nil || !search.isEmpty) }

    var documentReady: Bool {
        guard let document, !history.documentIsSaving, NSApp.modalWindow == nil,
              document.windowControllers.allSatisfy({ $0.window?.attachedSheet == nil }) else { return false }
        if let timeline = document.activeTimeline { return timeline.editingAvailable && !timeline.captureStarting }
        return (document as? SoundDocument)?.session?.isBusy == false
    }

    var canRestore: Bool { isComparing && history.canRestore && documentReady }

    func canPlay(_ side: HistoryPreview.Side) -> Bool {
        guard documentReady, side == .current || isComparing, let source = snapshot(for: side) else { return false }
        return !HistoryPreview.frameRange(for: source, passage: passage).isEmpty
    }

    func playSelected() { play(.selected) }
    func playCurrent() { play(.current) }
    func stopPreview() { preview.stop() }

    func showCurrent() {
        search = ""
        selectedID = history.currentID
        scrollRequest += 1
    }

    func historyChanged(from previousCurrentID: UUID?) {
        let followedCurrent = selectedID == previousCurrentID
        reconcileSelection(preferCurrent: followedCurrent)
        resetPreview()
        if followedCurrent { scrollRequest += 1 }
    }

    func entriesChanged() { reconcileSelection() }

    var difference: HistoryDifference? {
        guard isComparing, let currentSnapshot, let selectedSnapshot else { return nil }
        return HistoryDifference(current: currentSnapshot, selected: selectedSnapshot, passage: passage)
    }

    var canOpenCopy: Bool {
        guard documentReady, let selectedSnapshot else { return false }
        if case .timeline(let project, _, _) = selectedSnapshot { return project.missingMedia.isEmpty }
        return true
    }

    func openCopy() {
        guard canOpenCopy, let selectedSnapshot, let selected else { return }
        preview.stop()
        do {
            let copy = try selectedSnapshot.makeCopy(named: selected.name + " – Copy")
            NSDocumentController.shared.addDocument(copy)
            copy.showWindows()
        } catch {
            message = error.localizedDescription
            announce(error.localizedDescription)
        }
    }

    func restoreSelected() {
        guard canRestore, let selected else { return }
        _ = restore(selected)
    }

    func canStep(_ command: EditorCommand) -> Bool {
        history.canRestore && documentReady && adjacentEntry(for: command) != nil
    }

    func step(_ command: EditorCommand) -> Bool {
        guard canStep(command), let entry = adjacentEntry(for: command) else { return false }
        return restore(entry)
    }

    func stateLabel(at index: Int, currentIndex: Int?) -> String {
        guard let currentIndex else { return "" }
        if index == currentIndex { return "Current" }
        return index < currentIndex ? "Undo" : "Redo"
    }

    var restoreHint: String {
        guard let selectedIndex = history.entries.firstIndex(where: { $0.id == selectedID }),
              let currentIndex = history.entries.firstIndex(where: { $0.id == history.currentID }) else { return "" }
        let count = abs(currentIndex - selectedIndex)
        if count == 0 { return "This is the current version." }
        return currentIndex > selectedIndex ? "Undo \(count) \(count == 1 ? "edit" : "edits") to reach this version."
            : "Redo \(count) \(count == 1 ? "edit" : "edits") to reach this version."
    }

    func announce(_ message: String) {
        let speech = document?.activeTimeline?.speech ?? (document as? SoundDocument)?.session?.speech
        speech?.speak(message)
    }

    private func reconcileSelection(preferCurrent: Bool = false) {
        let visible = visibleEntries
        if !preferCurrent, visible.contains(where: { $0.id == selectedID }) { return }
        selectedID = visible.first(where: { $0.id == history.currentID })?.id ?? visible.first?.id
    }

    private func resetPreview() {
        preview.stop()
        defaultPassage = selectedSnapshot.map(HistoryPreview.defaultPassage(for:)) ?? 0..<0
        previewStart = defaultPassage.lowerBound
    }

    private func adjacentEntry(for command: EditorCommand) -> DocumentUndoHistory.Entry? {
        guard command == .undo || command == .redo,
              let currentIndex = history.entries.firstIndex(where: { $0.id == history.currentID }) else { return nil }
        let index = currentIndex + (command == .undo ? -1 : 1)
        return history.entries.indices.contains(index) ? history.entries[index] : nil
    }

    // The browser stops its audition before asking history to restore the entry. Selection
    // and feedback depend on whether the restore succeeded.
    private func restore(_ entry: DocumentUndoHistory.Entry) -> Bool {
        stopPreview()
        guard history.restore(entry.id) else {
            let failure = "Couldn’t restore this version."
            message = failure
            announce(failure)
            return false
        }
        showCurrent()
        let result = "Restored \(entry.name)."
        message = result
        announce(result)
        return true
    }

    private func snapshot(for side: HistoryPreview.Side) -> DocumentUndoHistory.AudioSnapshot? {
        side == .selected ? selectedSnapshot : currentSnapshot
    }

    private func play(_ side: HistoryPreview.Side) {
        guard canPlay(side), let source = snapshot(for: side) else { return }
        message = nil
        preview.play(side, snapshot: source, passage: passage) { [weak document] in
            if let timeline = document?.activeTimeline {
                timeline.halt()
            } else if let editor = (document as? SoundDocument)?.session,
                      ["Playing", "Rewinding", "Fast-forwarding"].contains(editor.transportLabel) {
                editor.halt()
            }
        }
    }
}
