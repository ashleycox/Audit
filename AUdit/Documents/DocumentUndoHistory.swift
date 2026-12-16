import AppKit
import Observation

/// Describes the document states reachable through AppKit's undo manager.
/// Audio snapshots share the storage already retained by the editor's undo operations.
@MainActor @Observable
final class DocumentUndoHistory: NSObject {
    enum AudioSnapshot: Sendable {
        case waveform(AudioClip, position: Int, selection: Range<Int>)
        case timeline(TimelineProject, position: Int, selection: Range<Int>)
    }

    struct Entry: Identifiable {
        let id: UUID
        let name: String
        let date: Date?
        let snapshot: AudioSnapshot
        fileprivate let revision: UUID
    }

    struct SavePoint: Equatable {
        fileprivate let id: UUID
        fileprivate let revision: UUID
    }

    private static let historyKey = UndoManager.UserInfoKey(rawValue: "AUditDocumentHistory")
    private(set) var entries: [Entry] = []
    private(set) var savedID: UUID?
    private var currentIndex = 0
    private var pending: SavePoint?
    @ObservationIgnored private weak var manager: UndoManager?
    @ObservationIgnored private var snapshot: () -> AudioSnapshot? = { nil }
    @ObservationIgnored private var allowsRestore: () -> Bool = { false }

    var currentID: UUID? { entries.indices.contains(currentIndex) ? entries[currentIndex].id : nil }
    var liveSnapshot: AudioSnapshot? { snapshot() }
    var documentIsSaving = false
    private(set) var lastEditDescription: String?

    var canRestore: Bool {
        guard !documentIsSaving, pending == nil, let manager, canNavigate(manager),
              entries.count > 1, allowsRestore() else { return false }
        return matchesStack(manager)
    }

    func connect(to manager: UndoManager?, initiallySaved: Bool, snapshot: @escaping () -> AudioSnapshot?,
                 allowsRestore: @escaping () -> Bool) {
        NotificationCenter.default.removeObserver(self)
        self.manager = manager
        self.snapshot = snapshot
        self.allowsRestore = allowsRestore
        lastEditDescription = nil
        resetToLiveState()
        if initiallySaved { savedID = currentID }
        guard let manager else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(groupClosed(_:)), name: .NSUndoManagerDidCloseUndoGroup, object: manager)
        center.addObserver(self, selector: #selector(didUndo(_:)), name: .NSUndoManagerDidUndoChange, object: manager)
        center.addObserver(self, selector: #selector(didRedo(_:)), name: .NSUndoManagerDidRedoChange, object: manager)
    }

    /// Tag the native action after registering its inverse and before changing the editor.
    /// AppKit carries the tag across Undo and Redo and propagates it out of nested groups.
    func recordEdit(in manager: UndoManager?) {
        guard let manager, self.manager === manager, manager.isUndoRegistrationEnabled,
              !manager.isUndoing, !manager.isRedoing, manager.groupingLevel > 0 else { return }
        if pending == nil, currentIndex + 1 < entries.count {
            removeEntries(in: (currentIndex + 1)..<entries.count)
        }
        let point = SavePoint(id: pending?.id ?? UUID(), revision: UUID())
        if savedID == point.id { savedID = nil }
        pending = point
        manager.setActionUserInfoValue(point.id, forKey: Self.historyKey)
    }

    /// Retain a save's identity even if its AppKit group closes while writing.
    var savePoint: SavePoint? {
        if let pending { return pending }
        guard entries.indices.contains(currentIndex) else { return nil }
        let entry = entries[currentIndex]
        return SavePoint(id: entry.id, revision: entry.revision)
    }

    /// Keep the UUIDs attached to the real undo groups. Their original dates
    /// and audio come from the archive, not from replaying the editing tools.
    func restoreSessionEntries(_ states: [WaveformSession.State]) {
        guard states.count == entries.count else { resetToLiveState(); savedID = currentID; return }
        entries = zip(entries, states).map { entry, state in
            Entry(id: entry.id, name: state.name, date: state.date,
                  snapshot: .waveform(state.audio, position: state.position, selection: state.selection), revision: entry.revision)
        }
        savedID = currentID
        lastEditDescription = nil
    }

    func markSaved(_ point: SavePoint?) {
        savedID = point.flatMap { point in
            point == pending || entries.contains(where: { $0.id == point.id && $0.revision == point.revision })
                ? point.id : nil
        }
    }

    // Relinking repairs the opened project before its first editable state.
    func refreshAfterRelink() { resetToLiveState() }

    func prepareForPresentation() {
        guard let manager, canNavigate(manager) else { return }
        if pending != nil { resetToLiveState() }
        reconcile(with: manager)
    }

    @discardableResult func restore(_ id: UUID) -> Bool {
        prepareForPresentation()
        guard canRestore, let manager, let target = entries.firstIndex(where: { $0.id == id }),
              target != currentIndex else { return false }
        while currentIndex != target {
            guard canRestore, entries.indices.contains(target), entries[target].id == id else { return false }
            let previous = currentIndex
            if target < currentIndex { manager.undo() }
            else { manager.redo() }
            // Stop if a native undo or redo does not advance the history cursor. This avoids
            // repeating an unavailable transition.
            guard currentIndex != previous else { return false }
        }
        return currentID == id
    }

    private func resetToLiveState() {
        pending = nil
        savedID = nil
        currentIndex = 0
        entries = liveSnapshot.map {
            [Entry(id: UUID(), name: "Starting State", date: nil, snapshot: $0, revision: UUID())]
        } ?? []
    }

    @objc private func groupClosed(_ notification: Notification) {
        guard let manager, canNavigate(manager) else { return }
        if let point = pending {
            pending = nil
            guard undoID(in: manager) == point.id, let liveSnapshot else { resetToLiveState(); return }
            let name = manager.undoActionName
            lastEditDescription = name.isEmpty ? "Edit" : name
            entries.append(Entry(id: point.id, name: name.isEmpty ? "Edit" : name, date: .now,
                                 snapshot: liveSnapshot, revision: point.revision))
            currentIndex = entries.count - 1
        }
        reconcile(with: manager)
    }

    @objc private func didUndo(_ notification: Notification) {
        if let manager { lastEditDescription = manager.redoActionName.isEmpty ? "Undid edit" : "Undid \(manager.redoActionName)" }
        guard let manager, currentIndex > 0, redoID(in: manager) == currentID else { resetToLiveState(); return }
        currentIndex -= 1
        reconcile(with: manager)
    }

    @objc private func didRedo(_ notification: Notification) {
        if let manager { lastEditDescription = manager.undoActionName.isEmpty ? "Redid edit" : "Redid \(manager.undoActionName)" }
        guard let manager, entries.indices.contains(currentIndex + 1),
              undoID(in: manager) == entries[currentIndex + 1].id else { resetToLiveState(); return }
        currentIndex += 1
        reconcile(with: manager)
    }

    private func canNavigate(_ manager: UndoManager) -> Bool {
        manager.groupingLevel == 0 && !manager.isUndoing && !manager.isRedoing
    }

    // Compare adjacent browser entries with identifiers from AppKit's undo and redo groups.
    // Matching names alone cannot disambiguate repeated edits.
    private func matchesStack(_ manager: UndoManager) -> Bool {
        let hasTrackedUndo = currentIndex > 0
        let hasTrackedRedo = entries.indices.contains(currentIndex + 1)
        return (!hasTrackedUndo || undoID(in: manager) == currentID)
            && (!hasTrackedRedo || redoID(in: manager) == entries[currentIndex + 1].id)
    }

    private func reconcile(with manager: UndoManager) {
        // The history browser mirrors AppKit's undo stack and must reset if another action changed
        // the stack independently.
        guard !entries.isEmpty else { return }
        guard matchesStack(manager) else { resetToLiveState(); return }
        let dropped = max(0, currentIndex - manager.undoCount)
        if dropped > 0 {
            removeEntries(in: 0..<dropped)
            currentIndex -= dropped
        }
        let retained = currentIndex + 1 + min(manager.redoCount, entries.count - currentIndex - 1)
        if retained < entries.count { removeEntries(in: retained..<entries.count) }
    }

    private func removeEntries(in range: Range<Int>) {
        if let savedID, entries[range].contains(where: { $0.id == savedID }) { self.savedID = nil }
        entries.removeSubrange(range)
    }

    private func undoID(in manager: UndoManager) -> UUID? {
        manager.undoActionUserInfoValue(forKey: Self.historyKey) as? UUID
    }

    private func redoID(in manager: UndoManager) -> UUID? {
        manager.redoActionUserInfoValue(forKey: Self.historyKey) as? UUID
    }
}

extension NSDocument {
    var documentUndoHistory: DocumentUndoHistory? {
        if let sound = self as? SoundDocument { return sound.undoHistory }
        return (self as? TimelineDocument)?.undoHistory
    }
}
