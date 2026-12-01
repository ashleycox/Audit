import AppKit
import Testing
@testable import AUdit

@MainActor
struct RecordingCloseTests {
    private func session(track: TimelineTrack,
                         finish: @escaping @Sendable (isolated RecordingSession) async throws -> CaptureResult) -> TimelineSession {
        let speech = EditorSpeech(defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                  voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, finishCapture: finish)
        session.load(TimelineProject(tracks: [track]))
        session.recording = true
        return session
    }

    @Test func closingAnActiveTakeMarksTheProjectEditedAndSavesTheRecordedSamples() async throws {
        let track = TimelineTrack(name: "Speech")
        let audio = try AudioClip(samples: [[0.125, -0.25, 0.5], [-0.5, 0.25, -0.125]], sampleRate: 48_000)
        let result = CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                                   recoveryFolder: .temporaryDirectory, origin: 12, masterInserts: [])
        let session = session(track: track) { _ in result }
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        #expect(!document.isDocumentEdited)
        let finishing = try #require(session.finishCaptureForClose())
        #expect(await finishing.value)
        #expect(document.isDocumentEdited)
        // The take starts at project frame 12 with three samples. The close request must await placement,
        // mark the document dirty, and expose those frames to the subsequent native save.
        #expect(session.selection == 12..<15)
        let package = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        defer { try? FileManager.default.removeItem(at: package) }
        try document.write(to: package, ofType: "com.tbmw.audit.project")
        let reopened = try TimelineArchive.read(from: package)
        let region = try #require(reopened.tracks.first?.regions.first)
        #expect(region.start == 12)
        #expect(region.source == 0..<3)
        #expect(reopened.assets[region.asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
        document.undoManager?.undo()
        #expect(session.project.tracks[0].regions.isEmpty)
        #expect(!document.isDocumentEdited)
    }

    @Test func closingAfterStopWaitsForTheSameTake() async throws {
        let track = TimelineTrack(name: "Music")
        let audio = try AudioClip(samples: [[-0.5, 0.25, 0.5]], sampleRate: 48_000)
        let (results, send) = AsyncStream<CaptureResult>.makeStream()
        let session = session(track: track) { _ in
            for await result in results { return result }
            throw AudioEditError.invalidRange
        }
        defer { session.close() }
        #expect(session.perform(.stop))
        #expect(session.busy)
        let closing = try #require(session.finishCaptureForClose())
        send.yield(CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                                 recoveryFolder: .temporaryDirectory, origin: -1, masterInserts: []))
        send.finish()
        #expect(await closing.value)
        #expect(session.project.tracks[0].regions.map(\.source) == [1..<3])
        #expect(session.selection == 0..<2)
        #expect(!session.busy)
    }

    @Test func anOpenUndoGroupExposesTheTakeToSaveReviewBeforeTheGroupEnds() async throws {
        let track = TimelineTrack(name: "Speech")
        let audio = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let result = CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                                   recoveryFolder: .temporaryDirectory, origin: 0, masterInserts: [])
        let session = session(track: track) { _ in result }
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        let undo = try #require(document.undoManager)
        undo.groupsByEvent = false
        // Leave an undo group open across finalization. A newly captured take must already make the document
        // eligible for review even while that group is pending.
        undo.beginUndoGrouping()
        let finishing = try #require(session.finishCaptureForClose())
        #expect(await finishing.value)
        #expect(undo.groupingLevel == 1)
        #expect(document.isDocumentEdited)
        undo.endUndoGrouping()
        #expect(document.isDocumentEdited)
        undo.undo()
        #expect(!document.isDocumentEdited)
        #expect(session.project.tracks[0].regions.isEmpty)
    }

    private final class CloseReply: NSObject {
        let callback: (NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
        init(_ callback: @escaping (NSDocument, Bool, UnsafeMutableRawPointer?) -> Void) { self.callback = callback }
        @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
            callback(document, shouldClose, contextInfo)
        }
    }

    @Test func savedMixStillOffersToKeepTracksAndForwardsTheNativeCloseDecision() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try AudioFiles.write(AudioClip(samples: [[0.25]], sampleRate: 48_000), to: url, encoding: .wave)
        let document = try SoundDocument(contentsOf: url, ofType: "com.microsoft.waveform-audio")
        document.makeWindowControllers()
        defer { document.close() }
        let undo = try #require(document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        document.performTrackCommand(.addMonoTrack)
        undo.endUndoGrouping()
        document.mixSaveChoice = { _ in (.mix, false) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            document.save(to: url, ofType: "com.microsoft.waveform-audio", for: .saveOperation) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let context = Unmanaged.passUnretained(document).toOpaque()
        func review() async -> Bool {
            await withCheckedContinuation { continuation in
                let reply = CloseReply { reviewed, allowed, received in
                    #expect(reviewed === document)
                    #expect(received == context)
                    continuation.resume(returning: allowed)
                }
                document.canClose(withDelegate: reply, shouldClose: #selector(CloseReply.document(_:shouldClose:contextInfo:)), contextInfo: context)
            }
        }
        document.layeredCloseChoice = { .cancel }
        #expect(await !review())
        #expect(document.needsProjectDestination && document.isDocumentEdited)
        document.layeredCloseChoice = { .discardArrangement }
        #expect(await review())
        #expect(try AudioFiles.read(url).samples(channel: 0, in: 0..<1) == [0.25])
        document.layeredCloseChoice = { .project }
        document.projectDestination = { _ in nil }
        #expect(await !review())
        #expect(document.needsProjectDestination)
        let projectURL = url.deletingPathExtension().appendingPathExtension("auditproject")
        defer { try? FileManager.default.removeItem(at: projectURL) }
        document.projectDestination = { _ in projectURL }
        #expect(await review())
        #expect(document.fileURL == projectURL && !document.needsProjectDestination)
        #expect(try TimelineArchive.read(from: projectURL).tracks.count == 2)
    }

    @Test func failedTakeDeclinesTheNativeCloseRequestAndPreservesTheProject() async throws {
        let track = TimelineTrack(name: "Speech")
        let session = session(track: track) { _ in throw TimelineFailure.invalid("Cannot read the flushed take.") }
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        let context = Unmanaged.passUnretained(document).toOpaque()
        let permitted = await withCheckedContinuation { continuation in
            let reply = CloseReply { reviewed, allowed, received in
                #expect(reviewed === document)
                #expect(received == context)
                continuation.resume(returning: allowed)
            }
            document.canClose(withDelegate: reply, shouldClose: #selector(CloseReply.document(_:shouldClose:contextInfo:)),
                              contextInfo: context)
        }
        #expect(!permitted)
        #expect(session.errorMessage == "Cannot read the flushed take.")
        #expect(session.project.tracks[0].regions.isEmpty)
        #expect(!session.busy)
        #expect(!document.isDocumentEdited)
    }
}
