import AppKit
import Testing
@testable import AUdit

struct OperationIssueTests {
    @Test func wrappedDiskFailurePreservesTheOriginalErrorAndIdentifiesPublishedFiles() {
        let cause = POSIXError(.ENOSPC)
        let failure = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                              userInfo: [NSUnderlyingErrorKey: cause, NSLocalizedDescriptionKey: "The write failed."])
        let issue = OperationIssue(failure, context: .export, published: 2, suggestion: "Try again.")
        #expect(issue.message == "The write failed.")
        #expect(issue.recovery.contains("2 files were saved."))
        #expect(issue.recovery.contains("working disk"))
        #expect(issue.recovery.contains("unchanged"))
        let presented = OperationIssue.forPresentation(failure) as NSError
        #expect(presented.code == failure.code && presented.domain == failure.domain)
        #expect(presented.localizedRecoverySuggestion?.contains("Free space") == true)
        #expect(failure.localizedRecoverySuggestion == nil)
    }

    @Test func cancellationsDoNotBecomeWarnings() {
        for error: Error in [CancellationError(), CocoaError(.userCancelled), URLError(.cancelled)] {
            let issue = OperationIssue(error, context: .save)
            #expect(issue.cancelled && issue.recovery.isEmpty)
        }
    }

    @Test func failedRelinkAndInaccessibleDestinationGiveDifferentAdvice() {
        let missing = OperationIssue(CocoaError(.fileReadNoSuchFile), context: .relink)
        #expect(missing.recovery.contains("No media was replaced."))
        #expect(missing.recovery.contains("original recording"))
        let denied = OperationIssue(CocoaError(.fileWriteNoPermission), context: .save)
        #expect(denied.recovery.contains("Keep the document open"))
        #expect(denied.recovery.contains("folder"))
        #expect(OperationIssue(PluginError.unavailable("Echo")).recovery.contains("bypass"))
    }

    @MainActor @Test func rackFailureReportsTheAudioThatWasAlreadyWritten() throws {
        let ledger = ActivityLedger()
        let document = SoundDocument()
        defer { document.close() }
        let audio = URL.temporaryDirectory.appending(path: "audit-demo.wav")
        let complete = ledger.saving(document, to: audio, operation: .saveOperation) { _ in }
        complete(RackSaveIssue(audio: audio, underlying: POSIXError(.ENOSPC)))
        let task = try #require(ledger.entries.first)
        #expect(task.state == .failed && task.outputs == [audio])
        #expect(task.message.contains("editable effects rack"))
        #expect(task.recovery.contains("Free space"))
        #expect(!task.diagnostic().contains(audio.lastPathComponent))
    }
}
