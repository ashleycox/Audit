import AppKit
import Testing
@testable import AUdit

@MainActor
struct RecordingQuitTests {
    @Test func quittingWithoutCaptureEntersNativeReviewImmediately() {
        let document = TimelineDocument()
        defer { document.close() }
        let review = RecordingQuitReview()
        var entered = 0
        let task = review.request(documents: { [document] }) { entered += 1 }
        #expect(task == nil)
        #expect(entered == 1)
    }

    @Test func repeatedQuitWaitsForTheCleanProjectsTakeBeforeNativeReview() async throws {
        let track = TimelineTrack(name: "Speech")
        let audio = try AudioClip(samples: [[0.25, -0.5]], sampleRate: 48_000)
        // Hold this take open with a stream. Deliver its result explicitly after the quit requests so native
        // review can be checked before and after finalization.
        let (values, finish) = AsyncStream<CaptureResult>.makeStream()
        let document = recording(track: track) { _ in
            for await value in values { return value }
            throw CancellationError()
        }
        defer { finish.finish(); document.close() }
        let review = RecordingQuitReview()
        var entered = 0
        #expect(!document.isDocumentEdited)
        let task = try #require(review.request(documents: { [document] }) {
            #expect(document.isDocumentEdited)
            #expect(document.session?.selection == 7..<9)
            entered += 1
        })
        review.request(documents: { [document] }) { Issue.record("Quit started a second document review.") }
        #expect(entered == 0)
        finish.yield(CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                                   recoveryFolder: .temporaryDirectory, origin: 7, masterInserts: []))
        await task.value
        #expect(entered == 1)
    }

    @Test func quittingAlsoFinishesCaptureStartedWhileAnotherTakeWasBeingCommitted() async throws {
        let audio = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        func take(_ name: String) -> TimelineDocument {
            let track = TimelineTrack(name: name)
            return recording(track: track) { _ in
                CaptureResult(takes: [.init(track: track.id, audio: audio, inserts: [])], warning: nil,
                              recoveryFolder: .temporaryDirectory, origin: 0, masterInserts: [])
            }
        }
        let first = take("One")
        let second = take("Two")
        defer { first.close(); second.close() }
        var open = [first]
        var reviewedBoth = false
        let review = RecordingQuitReview()
        let task = try #require(review.request(documents: { open }) {
            reviewedBoth = open.allSatisfy(\.isDocumentEdited)
        })
        open.append(second)
        await task.value
        #expect(reviewedBoth)
    }

    @Test func aFailedTakeLeavesTheAppOpenAndASecondQuitCanBeReviewed() async throws {
        let document = recording(track: TimelineTrack(name: "Speech")) { _ in
            // Inject failure during finalization. The first quit should remain in the app with the error visible,
            // and a later request can enter native review once the failed take is cleared.
            throw TimelineFailure.invalid("Cannot finish recording.")
        }
        defer { document.close() }
        let review = RecordingQuitReview()
        var entered = false
        let task = try #require(review.request(documents: { [document] }) { entered = true })
        await task.value
        #expect(!entered)
        #expect(document.session?.errorMessage == "Cannot finish recording.")
        review.request(documents: { [document] }) { entered = true }
        #expect(entered)
    }

    @Test func quittingWaitsForAStoppedDictationAndReviewsItsUndoableEdit() async throws {
        let (results, send) = AsyncStream<CaptureResult>.makeStream()
        let input = WaveInput {
            for await value in results { return value }
            throw CancellationError()
        }
        let sound = try DictatingSound(input: input)
        defer { send.finish(); sound.close() }
        let take = try AudioClip(samples: [[0.75, -0.5]], sampleRate: 48_000)
        await sound.start()
        #expect(!sound.document.isDocumentEdited)
        sound.editor.perform(.stopRecording)
        let review = RecordingQuitReview()
        var reviewed = false
        let task = try #require(review.request(documents: { [sound.document] }) {
            #expect(sound.document.isDocumentEdited)
            #expect(sound.editor.clip.interleaved(0..<4) == [0.125, 0.75, -0.5, -0.25])
            #expect(sound.undo.undoActionName == "Record Dictation")
            reviewed = true
        })
        #expect(!reviewed)
        send.yield(CaptureResult(takes: [.init(track: UUID(), audio: take, inserts: [])], warning: nil,
                                 recoveryFolder: sound.directory, origin: nil, masterInserts: []))
        await task.value
        #expect(reviewed)
        #expect(await input.finishes == 1)
        sound.undo.undo()
        #expect(sound.editor.clip.interleaved(0..<4) == [0.125, 0.25, 0.5, -0.25])
        #expect(!sound.document.isDocumentEdited)
        #expect(!sound.undo.canUndo)
    }

    @Test func quittingReviewsADictationCommittedInsideAnOpenUndoGroup() async throws {
        let take = try AudioClip(samples: [[0.75]], sampleRate: 48_000)
        let sound = try DictatingSound(input: WaveInput {
            CaptureResult(takes: [.init(track: UUID(), audio: take, inserts: [])], warning: nil,
                          recoveryFolder: .temporaryDirectory, origin: nil, masterInserts: [])
        })
        defer { sound.close() }
        await sound.start()
        sound.undo.beginUndoGrouping()
        let review = RecordingQuitReview()
        var reviewed = false
        let task = try #require(review.request(documents: { [sound.document] }) {
            #expect(sound.undo.groupingLevel == 1)
            #expect(sound.document.isDocumentEdited)
            reviewed = true
        })
        await task.value
        sound.undo.endUndoGrouping()
        #expect(reviewed)
        #expect(sound.document.isDocumentEdited)
    }

    @Test func closingAnUnplaceableDictationLeavesTheSoundOpenAndPreservesTheRawTake() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try AudioClip(samples: [[0.75]], sampleRate: 48_000)
        let input = WaveInput {
            CaptureResult(takes: [.init(track: UUID(), audio: take, inserts: [], advanceFrames: 1)], warning: nil,
                          recoveryFolder: folder, origin: nil, masterInserts: [])
        }
        var reported: String?
        let sound = try DictatingSound(input: input) { reported = $0.localizedDescription }
        defer { sound.close() }
        let raw = folder.appending(path: "Take.caf")
        try TimelinePCM.write(take, to: raw)
        let originalBytes = try Data(contentsOf: raw)
        await sound.start()
        let permitted = await withCheckedContinuation { continuation in
            let reply = CloseReply { reviewed, allowed in
                #expect(reviewed === sound.document)
                continuation.resume(returning: allowed)
            }
            sound.document.canClose(withDelegate: reply, shouldClose: #selector(CloseReply.reviewed(_:shouldClose:contextInfo:)),
                                    contextInfo: nil)
        }
        #expect(!permitted)
        #expect(reported?.contains(folder.path(percentEncoded: false)) == true)
        #expect(try Data(contentsOf: raw) == originalBytes)
        #expect(sound.editor.clip.interleaved(0..<4) == [0.125, 0.25, 0.5, -0.25])
        #expect(!sound.document.isDocumentEdited)
    }

    private actor WaveInput: DictationCapture {
        private let result: @Sendable () async throws -> CaptureResult
        private(set) var finishes = 0
        init(_ result: @escaping @Sendable () async throws -> CaptureResult) { self.result = result }
        func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                            leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) {}
        func setPaused(_ paused: Bool) {}
        func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool) { (0, 0, false) }
        func finish() async throws -> CaptureResult { finishes += 1; return try await result() }
        func discardActiveResources() {}
    }

    @MainActor private struct DictatingSound {
        let directory: URL
        let document: SoundDocument
        let editor: EditorSession
        let undo: UndoManager
        private let defaults: UserDefaults
        private let domain = UUID().uuidString

        init(input: WaveInput, presentError: @escaping @MainActor (Error) -> Void = { Issue.record("Unexpected recording error: \($0)") }) throws {
            let defaults = try #require(UserDefaults(suiteName: domain))
            self.defaults = defaults
            directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let url = directory.appending(path: "Dictation.wav")
            let clip = try AudioClip(samples: [[0.125, 0.25, 0.5, -0.25]], sampleRate: 48_000)
            try AudioFiles.write(clip, to: url, encoding: .wave)
            document = try SoundDocument(contentsOf: url, ofType: "com.microsoft.waveform-audio")
            document.makeWaveformEditor = { clip, name in
                let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
                let dictation = WaveDictation(input: input, presentError: presentError, prepareLead: { _, _ in nil })
                dictation.route = .init(source: .system, firstChannel: 0, channels: 1)
                return EditorSession(clip: clip, displayName: name, speech: speech, dictation: dictation, defaults: defaults)
            }
            document.makeWindowControllers()
            editor = try #require(document.session)
            undo = try #require(document.undoManager)
            undo.groupsByEvent = false
        }

        func start() async {
            editor.seek(to: 1)
            editor.perform(.recordDictation)
            #expect(await editor.dictation.operation?.value == true)
            #expect(editor.dictation.phase == .recording)
        }

        func close() {
            document.close()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private final class CloseReply: NSObject {
        let callback: (NSDocument, Bool) -> Void
        init(_ callback: @escaping (NSDocument, Bool) -> Void) { self.callback = callback }
        @objc func reviewed(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
            callback(document, shouldClose)
        }
    }

    private func recording(track: TimelineTrack,
                           finish: @escaping @Sendable (isolated RecordingSession) async throws -> CaptureResult) -> TimelineDocument {
        let speech = EditorSpeech(defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                  voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, finishCapture: finish)
        session.load(TimelineProject(tracks: [track]))
        session.recording = true
        let document = TimelineDocument()
        document.attach(session)
        return document
    }
}

extension RecordingQuitTests {
    @Test func interruptedDictationKeepsPlacedAudioAndItsWarningWhenClosing() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let take = try AudioClip(samples: [[0.25, 0.75]], sampleRate: 48_000)
        let capture = WaveInput {
            CaptureResult(takes: [.init(track: UUID(), audio: take, inserts: [])], warning: nil,
                          recoveryFolder: .temporaryDirectory, origin: nil, masterInserts: [])
        }
        let dictation = WaveDictation(input: capture, prepareLead: { _, _ in nil })
        dictation.route = RecordingRoute(source: .device("test"), firstChannel: 0, channels: 1)
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        let sound = try AudioClip.silence(frames: 4, sampleRate: 48_000, channels: 1)
        let editor = EditorSession(clip: sound, displayName: "audit-demo.wav", speech: speech, dictation: dictation, defaults: defaults)
        defer { editor.close() }
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        try #require(dictation.phase == .recording)
        let interruption = "The recording input stopped delivering audio."
        dictation.stop(in: editor, warning: interruption)
        let close = try #require(dictation.finishCaptureForClose(in: editor))
        #expect(await close.value == false)
        #expect(editor.clip.samples(channel: 0, in: 0..<4) == [0.25, 0.75, 0, 0])
        #expect(editor.notices.messages == [interruption])
        #expect(spoken.filter { $0 == interruption }.count == 1)
        #expect(dictation.phase == .idle)
    }
}
