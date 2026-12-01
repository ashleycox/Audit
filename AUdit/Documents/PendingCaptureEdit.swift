import AppKit
import Synchronization

/// A take can complete inside an event's open undo group, before AppKit counts the edit.
@MainActor final class PendingCaptureEdit {
    nonisolated init() {}

    private var observer: (any NSObjectProtocol)?
    private nonisolated let pending = Mutex(false)
    nonisolated var active: Bool { pending.withLock { $0 } }

    func began(in manager: UndoManager?) {
        // One observer is enough for a pending capture. Wait for the current undo group to close
        // before publishing the edit.
        guard observer == nil, let manager else { return }
        pending.withLock { $0 = true }
        observer = NotificationCenter.default.addObserver(forName: .NSUndoManagerDidCloseUndoGroup,
                                                         object: manager, queue: .main) { [weak self, weak manager] _ in
            MainActor.assumeIsolated {
                if manager?.groupingLevel == 0 { self?.clear() }
            }
        }
    }

    func clear() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        pending.withLock { $0 = false }
    }
}
