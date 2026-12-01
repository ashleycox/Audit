import AppKit

@MainActor
final class RecordingQuitReview {
    private var pending: Task<Void, Never>?

    /// AppKit checks for edited documents before starting its normal Quit review.
    /// A take in progress may be the only change to an otherwise saved document.
    @discardableResult
    func request(documents: @escaping () -> [NSDocument], standalone: @escaping () -> Task<Bool, Never>? = { nil },
                 proceed: @escaping () -> Void) -> Task<Void, Never>? {
        // Repeated Quit requests share the same review so two callers cannot race AppKit's
        // save prompts.
        if let pending { return pending }

        func captures() -> [Task<Bool, Never>] {
            let takes = documents().compactMap { document in
                if let sound = document as? SoundDocument { return sound.finishCaptureForClose() }
                return document.activeTimeline?.finishCaptureForClose()
            }
            return takes + [standalone()].compactMap { $0 }
        }
        let initial = captures()
        guard !initial.isEmpty else {
            proceed()
            return nil
        }
        pending = Task {
            var batch = initial
            while !batch.isEmpty {
                var ready = true
                for capture in batch {
                    if await !capture.value { ready = false }
                }
                // An unsuccessful capture finish leaves the app open. All finish tasks in
                // the batch are awaited before deciding whether to continue.
                guard ready else { pending = nil; return }
                // Another document can start capturing while a previous take is finishing.
                batch = captures()
            }
            pending = nil
            proceed()
        }
        return pending
    }
}
