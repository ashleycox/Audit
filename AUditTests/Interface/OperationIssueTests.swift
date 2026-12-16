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

    @MainActor @Test func failedLocalRackCanBeSavedAgainAfterTheAudioWasReplaced() async throws {
        let sound = try EverydayWorkflowTests.Sound()
        let ledger = ActivityLedger.shared
        defer { ledger.clear(ledger.entries(for: sound.document)); sound.close() }
        let step = RackStep(processor: .effect(.init(title: WaveEffect.invert.rawValue, values: [:])),
                            ranges: [1..<4], channels: [0])
        let edited = try await RackPlan(steps: [step]).render(sound.editor.clip)
        sound.editor.change(to: edited, playhead: 0, selected: 1..<4, name: "Invert")
        let rackFolder = sound.folder.appending(path: "Racks", directoryHint: .isDirectory)
        @MainActor func save() async -> Error? {
            await withCheckedContinuation { completion in
                sound.document.save(to: sound.file, ofType: "com.microsoft.waveform-audio", for: .saveOperation) {
                    completion.resume(returning: $0)
                }
            }
        }
        // Exercise AppKit's normal coordinated write, then fail only the
        // second publication. The original samples must survive for Retry.
        sound.document.writeRack = { _, _ in throw POSIXError(.ENOSPC) }
        let failure = await save()
        #expect(failure is RackSaveIssue)
        #expect(sound.document.isDocumentEdited && sound.document.canSaveAudioDocument)
        let saved = try AudioFiles.read(sound.file)
        #expect(saved.samples(channel: 0, in: 1..<4) == [-0.25, -0.5, 0.25])
        #expect(saved.samples(channel: 1, in: 0..<6) == sound.right)
        #expect(sound.editor.clip.rack?.dry.samples(channel: 0, in: 0..<6) == sound.left)
        sound.document.writeRack = { rack, url in
            try await WaveformSession.saveRack(rack, for: url, folder: rackFolder)
        }
        let retry = await save()
        #expect(retry == nil)
        #expect(!sound.document.isDocumentEdited)
        let reopened = try AudioFiles.read(sound.file)
        let rack = try #require(try WaveformSession.readRack(for: sound.file, audio: reopened, folder: rackFolder))
        #expect(rack.dry.samples(channel: 0, in: 0..<6) == sound.left)
        #expect(rack.plan.steps == [step])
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
