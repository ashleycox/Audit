import AppKit
import Testing
@testable import AUdit

@MainActor struct RecordDictationTests {
    private actor Input: DictationCapture {
        var takes: [AudioClip]
        var starts: [RecordingRoute] = []
        var anchors: [Int] = []
        var pauses: [Bool] = []
        init(_ takes: [AudioClip]) { self.takes = takes }
        func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                            leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) async throws {
            starts.append(route)
            anchors.append(frame)
        }
        func setPaused(_ paused: Bool) { pauses.append(paused) }
        func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool) { (0, 0, false) }
        func finish() throws -> CaptureResult {
            guard !takes.isEmpty else { throw AudioEditError.invalidRange }
            return CaptureResult(takes: [.init(track: UUID(), audio: takes.removeFirst(), inserts: [])],
                                 warning: nil, recoveryFolder: FileManager.default.temporaryDirectory, origin: nil, masterInserts: [])
        }
        func discardActiveResources() {}
    }

    @Test func commandOverwritesAtThePlaybackMarkerAndResumesWithTheSameInput() async throws {
        var original = try AudioClip(samples: [[1, 2, 3, 4, 5, 6], [10, 20, 30, 40, 50, 60]], sampleRate: 48_000)
        original.cuePoints = [.init(frame: 5, name: "End cue")]
        let short = try AudioClip(samples: [[7, 8]], sampleRate: 48_000)
        let long = try AudioClip(samples: [[9, 10, 11, 12]], sampleRate: 48_000)
        let input = Input([short, long])
        let dictation = WaveDictation(input: input)
        let route = RecordingRoute(source: .device("test"), firstChannel: 0, channels: 1)
        dictation.route = route
        let editor = EditorSession(clip: original, displayName: "Dictation", dictation: dictation)
        defer { editor.close() }
        let undo = UndoManager()
        editor.undoManager = undo
        undo.groupsByEvent = false
        // Choose the right channel, put the playhead outside the edit selection, and provide two takes of
        // unequal length. Distinct values expose where dictation starts, what it replaces, and how it
        // continues.
        editor.navigation.channelScope = [1]
        editor.select(0..<1)
        editor.seek(to: 2)
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: editor) { $0.seek(to: 0) }
        undo.endUndoGrouping()
        #expect(editor.canPerform(.undo))
        undo.beginUndoGrouping()
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        #expect(dictation.phase == .recording)
        let before = editor.waveformRevision
        for command: EditorCommand in [.changeVolume, .waveInvert, .deleteSelection, .undo, .editPluginChain] {
            #expect(!editor.canPerform(command))
            editor.perform(command)
        }
        #expect(editor.waveformRevision == before)
        editor.perform(.pauseRecording)
        _ = await dictation.operation?.value
        #expect(dictation.phase == .paused)
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        #expect(await input.pauses == [true, false])
        editor.perform(.stopRecording)
        _ = await dictation.operation?.value
        undo.endUndoGrouping()
        #expect(editor.position == 4)
        #expect(editor.selection == 0..<1)
        #expect(editor.clip.samples(channel: 1, in: 0..<6) == [10, 20, 7, 8, 50, 60])
        #expect(editor.clip.samples(channel: 0, in: 0..<6) == [1, 2, 3, 4, 5, 6])

        undo.beginUndoGrouping()
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        let finishing = try #require(dictation.finishCaptureForClose(in: editor))
        #expect(await finishing.value)
        undo.endUndoGrouping()
        #expect(await input.starts == [route, route])
        #expect(await input.anchors == [2, 4])
        #expect(editor.position == 8)
        #expect(editor.clip.samples(channel: 1, in: 0..<8) == [10, 20, 7, 8, 9, 10, 11, 12])
        #expect(editor.clip.samples(channel: 0, in: 0..<8) == [1, 2, 3, 4, 5, 6, 0, 0])
        #expect(editor.clip.cuePoints == original.cuePoints)
        undo.undo()
        #expect(editor.position == 4)
        #expect(editor.clip.frameCount == 6)
        undo.undo()
        #expect(editor.clip.interleaved(0..<6) == original.interleaved(0..<6))
    }

    @Test func transportRemainsAvailableInAnEmptySoundAndEditsWaitForTheTake() async throws {
        let take = try AudioClip(samples: [[0.125, -0.25, 0.5]], sampleRate: AudioClip.empty.sampleRate)
        let dictation = WaveDictation(input: Input([take]))
        dictation.route = .init(source: .system, firstChannel: 0, channels: 1)
        let editor = EditorSession(clip: .empty, displayName: "Blank sound", dictation: dictation)
        defer { editor.close() }
        editor.perform(.recordDictation)
        #expect(dictation.phase == .starting)
        #expect(!editor.canPerform(.insertSilence))
        _ = await dictation.operation?.value
        for command: EditorCommand in [.play, .playPause, .stop, .stopRecording, .pauseRecording, .readPosition, .readLevels] {
            #expect(editor.canPerform(command))
        }
        editor.perform(.stop)
        #expect(dictation.phase == .finishing)
        for command: EditorCommand in [.insertSilence, .recordDictation, .changeVolume, .deleteSelection, .undo, .cancelProcessing] {
            #expect(!editor.canPerform(command))
            editor.perform(command)
        }
        _ = await dictation.operation?.value
        #expect(editor.clip.interleaved(0..<3) == [0.125, -0.25, 0.5])
        #expect(editor.selection == 0..<3)
        #expect(editor.position == 3)
        #expect(editor.canPerform(.changeVolume))
    }

    @Test func firstInvocationOpensTheInputSheetAndEscapeLeavesTheDocumentUntouched() async throws {
        let document = SoundDocument()
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        let window = try #require(document.windowControllers.first?.window)
        window.orderBack(nil)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            document.close()
        }
        let editor = try #require(document.session)
        // Exercise both first-use routes with no saved input. Escape should dismiss the setup sheet before
        // either route starts a document edit.
        for command: EditorCommand in [.recordDictation, .dictationInput] {
            #expect(editor.canPerform(command))
            editor.perform(command)
            let panel = try #require(window.attachedSheet)
            #expect(panel.title == "Dictation Input")
            panel.contentView?.layoutSubtreeIfNeeded()
            let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                        context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                        isARepeat: false, keyCode: 53))
            #expect(panel.performKeyEquivalent(with: escape))
            let deadline = ContinuousClock.now + .seconds(2)
            while window.attachedSheet != nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            #expect(window.attachedSheet == nil)
            #expect(editor.dictation.route == nil)
            #expect(!editor.dictation.active)
            #expect(editor.waveformRevision == 0)
        }
    }

    @Test func playbackPunchesOutAndDictationPunchesBackInAtTheAudibleFrame() async throws {
        let silent = try AudioClip.silence(frames: 96_000, sampleRate: 48_000, channels: 1)
        let take = try AudioClip.silence(frames: 48, sampleRate: 48_000, channels: 1)
        let dictation = WaveDictation(input: Input([take, take]))
        dictation.route = .init(source: .system, firstChannel: 0, channels: 1)
        let playback = SilentPlayback()
        let editor = EditorSession(clip: silent, displayName: "Punch", dictation: dictation, audio: playback)
        defer { editor.close() }
        editor.seek(to: 4000)
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        editor.perform(.playPause)
        _ = await dictation.operation?.value
        #expect(!dictation.active)
        #expect(editor.transportLabel == "Playing")
        // Punch at a precise audible sample, even if the display has not
        // yet advanced. Do not use the system output device as a timer.
        try #require(playback.isRunning && playback.start == 4_048)
        playback.elapsedFrames = 960
        editor.perform(.recordDictation)
        _ = await dictation.operation?.value
        #expect(dictation.phase == .recording)
        let punch = editor.position
        #expect(punch == 5_008)
        editor.perform(.stopRecording)
        _ = await dictation.operation?.value
        #expect(editor.position == punch + 48)
        #expect(editor.clip.frameCount == silent.frameCount)
    }
}
