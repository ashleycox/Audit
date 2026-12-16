import AppKit
import SwiftUI
import Synchronization

final class TimelineDocument: ConcurrentDocument {
    private nonisolated let previewSave = ProjectPreviewSave()
    let analysisPresentationState = DocumentAnalysisPresentation()
    private(set) lazy var undoHistory = DocumentUndoHistory()
    nonisolated override init() { super.init() }
    // Pass a value snapshot from the UI-owned session to AppKit's background file callbacks.
    private nonisolated let snapshot = Mutex<TimelineProject?>(nil)
    var newProjectDefaults: UserDefaults = .standard
    private(set) var session: TimelineSession?
    private var preparingToClose = false
    private nonisolated let pendingCapture = PendingCaptureEdit()

    var canSaveProject: Bool { snapshot.withLock { $0?.missingMedia.isEmpty ?? true } }

    override class var autosavesInPlace: Bool { false }

    override func scheduleProjectRecovery() -> Bool {
        guard let timeline = session, timeline.preferences != nil else { return false }
        timeline.recoverySchedule.schedule(self, defaults: timeline.defaults)
        return true
    }

    override nonisolated var isDocumentEdited: Bool { super.isDocumentEdited || pendingCapture.active }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        let loaded = try TimelineArchive.read(from: url)
        snapshot.withLock { $0 = loaded }
    }

    override nonisolated func write(to url: URL, ofType typeName: String) throws {
        guard let contents = snapshot.withLock({ $0 }) else { throw CocoaError(.fileWriteUnknown) }
        try TimelineArchive.write(contents, to: url)
    }

    override nonisolated func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                                    originalContentsURL: URL?) throws {
        try previewSave.write(saveOperation, to: url) {
            try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: originalContentsURL)
        }
    }

    override func save(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
                       completionHandler completion: @escaping (Error?) -> Void) {
        let completionHandler = ActivityLedger.shared.saving(self, to: url, operation: operation, completion: completion)
        let target: SaveDestination
        do { target = try TimelineArchive.checkPackageDestination(url) }
        catch { completionHandler(error); return }
        let savesDocument = operation == .saveOperation || operation == .saveAsOperation
        let explicit = savesDocument || operation == .saveToOperation
        guard !explicit || !undoHistory.documentIsSaving else {
            completionHandler(TimelineFailure.invalid("A project save is already in progress.")); return
        }
        let point = savesDocument ? undoHistory.savePoint : nil
        if explicit {
            previewSave.begin(at: target)
            undoHistory.documentIsSaving = true
        }
        let save: (Bool) -> Void = { ready in
            guard ready else {
                self.undoHistory.documentIsSaving = false
                completionHandler(CocoaError(.userCancelled))
                return
            }
            super.save(to: url, ofType: typeName, for: operation) { [self] error in
                if explicit {
                    previewSave.finish()
                    undoHistory.documentIsSaving = false
                    if savesDocument, error == nil { undoHistory.markSaved(point) }
                }
                completionHandler(error)
            }
        }
        if savesDocument, (session?.defaults ?? newProjectDefaults).bool(forKey: ProjectListeningPreview.preferenceKey),
           let contents = snapshot.withLock({ $0 }), contents.duration > 0 {
            // Prepare the optional listening excerpt for saves that update the project document.
            // The archive can still be written without an excerpt.
            previewSave.prepare(contents, in: session, completion: save)
        } else { save(true) }
    }

    override func canClose(withDelegate delegate: Any, shouldClose selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard !preparingToClose, !previewSave.isPreparing else {
            declineClose(withDelegate: delegate, selector: selector, contextInfo: contextInfo)
            return
        }
        // Defer the close decision while captured audio is being committed. After it finishes, let
        // AppKit review the final document state.
        guard let finish = session?.finishCaptureForClose() else {
            super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
            return
        }
        preparingToClose = true
        Task { @MainActor in
            let ready = await finish.value
            preparingToClose = false
            if ready {
                super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
            } else {
                declineClose(withDelegate: delegate, selector: selector, contextInfo: contextInfo)
            }
        }
    }

    override func close() {
        previewSave.cancel()
        UndoHistoryWindows.close(self)
        AnalysisWindows.close(self)
        pendingCapture.clear()
        session?.close()
        super.close()
    }

    override func makeWindowControllers() {
        let timeline = TimelineSession(preferences: ProjectPreferences())
        if snapshot.withLock({ $0 == nil }) { timeline.load(DocumentDefaults.newProject(in: newProjectDefaults)) }
        attach(timeline)
        addWindowController(DocumentWindow.controller(for: TimelineView(session: timeline).defaultAppStorage(timeline.defaults), speech: timeline.speech, waveform: false))
    }

    func attach(_ timeline: TimelineSession) {
        if let saved = snapshot.withLock({ $0 }) { timeline.load(saved.disarmingInputs()) }
        snapshot.withLock { $0 = timeline.project }
        timeline.undoManager = undoManager
        timeline.undoHistory = undoHistory
        timeline.onChange = { [weak self, weak timeline] in
            guard let timeline else { return }
            self?.snapshot.withLock { $0 = timeline.project }
        }
        timeline.onRelink = { [weak self] in
            self?.undoHistory.refreshAfterRelink()
            self?.updateChangeCount(.changeDone)
        }
        timeline.onCaptureInOpenUndoGroup = { [weak self] in self?.pendingCapture.began(in: self?.undoManager) }
        timeline.analysisDocument = self
        session = timeline
        undoHistory.connect(to: undoManager, initiallySaved: fileURL != nil && !isDocumentEdited) { [weak timeline] in
            timeline.map { .timeline($0.project, position: $0.currentPosition(), selection: $0.selection) }
        } allowsRestore: { [weak timeline] in
            guard let timeline else { return false }
            return timeline.editingAvailable && !timeline.captureStarting
        }
    }

}
