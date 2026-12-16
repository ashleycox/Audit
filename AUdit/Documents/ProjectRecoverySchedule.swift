import AppKit

/// NSDocumentController has one application-wide delay. Give each open
/// project its own deadline while leaving the recovery format, change tokens
/// and actual write to NSDocument. The first unsaved edit starts the clock.
/// Continued editing must not postpone recovery indefinitely.
@MainActor final class ProjectRecoverySchedule {
    private var pending: Task<Void, Never>?
    private(set) var interval: Int?
    private var writing = false
    private var closed = false

    func schedule(_ document: NSDocument, defaults: UserDefaults) {
        guard !closed, !writing else { return }
        guard document.hasUnautosavedChanges else { cancel(); return }
        let seconds = min(3600, max(5, defaults.object(forKey: "recoveryDelay") as? Int ?? 60))
        guard seconds != interval else { return }
        cancel()
        interval = seconds
        pending = Task { [weak self, weak document] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            guard let self, let document, !Task.isCancelled else { return }
            pending = nil
            interval = nil
            guard document.hasUnautosavedChanges else { return }
            writing = true
            document.autosave(withImplicitCancellability: true) { [weak self, weak document] error in
                guard let self, !self.closed, let document else { return }
                self.writing = false
                if let error, !((error as? CocoaError)?.code == .userCancelled) {
                    document.presentError(error)
                }
                // Edits may have arrived during the asynchronous save. Ask the
                // document to re-evaluate the current presentation and settings.
                if !self.closed { document.scheduleAutosaving() }
            }
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        interval = nil
    }

    func close() {
        closed = true
        cancel()
    }

    deinit { pending?.cancel() }
}
