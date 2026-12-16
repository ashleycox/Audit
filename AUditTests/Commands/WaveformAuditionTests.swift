import AVFAudio
import AppKit
import Testing
@testable import AUdit

@MainActor struct WaveformAuditionTests {
    private let domain = UUID().uuidString
    private let playback = SilentPlayback()
    private let defaults: UserDefaults
    private let editor: EditorSession

    init() throws {
        defaults = try #require(UserDefaults(suiteName: domain))
        let left = (0..<20).map { Float($0) / 32 }
        let source = try AudioClip(samples: [left, left.map { -$0 }], sampleRate: 10)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        editor = EditorSession(clip: source, displayName: "Audition", speech: speech, defaults: defaults, audio: playback)
        defaults.set(0.3, forKey: "markerPreviewSeconds")
    }

    private func close() {
        editor.close()
        defaults.removePersistentDomain(forName: domain)
    }

    @Test(arguments: [EditorCommand.play, .stop, .rewind, .fastForward, .markStart, .markFinish, .playPause, .playOne])
    func keyboardTransportUsesTheEventFrame(_ command: EditorCommand) throws {
        defer { close() }
        editor.select(4..<15)
        if command == .playOne { editor.perform(.playOne) }
        else { editor.play(rate: command == .play || command == .fastForward ? -1 : 1, from: 12) }
        playback.elapsedFrames = 1
        playback.eventFrame = 8
        // The playhead has advanced by the time the command runs. It should use the frame the
        // listener heard when pressing the key.
        try #require(playback.currentFrame != playback.eventFrame)
        let input = WaveformInput(frame: .zero)
        input.session = editor
        input.shortcuts = ShortcutStore(defaults: defaults)
        try input.shortcuts.assign(.init("b"), to: command)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        input.keyDown(with: event)
        #expect(editor.position == 8)
        switch command {
        case .play, .fastForward, .rewind:
            #expect(playback.start == 8 && playback.isRunning)
            #expect((playback.rate < 0) == (command == .rewind))
        case .stop, .playOne: #expect(!playback.isRunning && editor.transportLabel == "Stopped")
        case .playPause: #expect(!playback.isRunning && editor.transportLabel == "Paused")
        case .markStart: #expect(editor.selection == 8..<15 && playback.isRunning)
        case .markFinish: #expect(editor.selection == 4..<8 && playback.isRunning)
        default: Issue.record("Unexpected transport command")
        }
    }

    @Test func speedAndChannelChangesPreserveTheAudibleFrameAndSelectionFinish() {
        defer { close() }
        editor.select(4..<16)
        editor.perform(.playSelection)
        playback.elapsedFrames = 2
        editor.perform(.speedSlower)
        #expect(playback.start == 6 && playback.finish == 16 && playback.rate == 0.8)
        #expect(editor.speechState == .playing && editor.transportLabel == "Playing")
        playback.elapsedFrames = 1
        editor.perform(.toggleLeft)
        #expect(playback.start == 7 && playback.finish == 16 && playback.channels == IndexSet(integer: 1))
        editor.seek(to: 4)
        #expect(playback.start == 4 && playback.finish == 16)
    }

    @Test(arguments: [0, 3])
    func changingSpeedAndChannelsKeepsTheCurrentLoopPassAndStopCommand(passes: Int) throws {
        defer { close() }
        defaults.set(passes, forKey: EditorCommand.playTwo.rawValue + "Repeats")
        defaults.set(PlaybackRegion.selection.rawValue, forKey: EditorCommand.playTwo.rawValue + "Region")
        editor.select(4..<8)
        editor.perform(.playTwo)
        playback.elapsedFrames = 5
        editor.perform(.speedFaster)
        editor.perform(.toggleRight)
        let sequence = try #require(playback.sequence)
        #expect(sequence.segment(at: 0) == 5..<8)
        #expect(sequence.segment(at: 3) == 4..<8)
        if passes == 3 { #expect(sequence.streamLength == 7) }
        else { #expect(sequence.segment(at: 11) == 4..<8) }
        editor.perform(.playTwo)
        #expect(!playback.isRunning && editor.transportLabel == "Stopped")
    }

    @Test func ordinarySpeedChangesLeaveShuttleDirectionAndSpeedIntact() {
        defer { close() }
        defaults.set(1.0, forKey: "fastForwardSpeed")
        editor.perform(.fastForward)
        #expect(editor.speechState == .winding && editor.transportLabel == "Fast-forwarding")
        editor.perform(.speedSlower)
        #expect(playback.rate == 1 && editor.speechState == .winding)
        editor.perform(.toggleRight)
        #expect(playback.rate == 1 && editor.speechState == .winding)
        editor.perform(.play)
        #expect(playback.rate == 0.8 && editor.speechState == .playing)
    }

    @Test func factoryPreviewCutKeyAuditionsTheJoinWithoutChangingTheEdit() throws {
        defer { close() }
        defaults.set(true, forKey: "closeGapAfterDelete")
        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcuts(for: .previewCut) == [.init("p", .option)])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WaveformInput(frame: window.contentLayoutRect)
        view.session = editor
        view.shortcuts = store
        window.contentView = view
        try #require(window.makeFirstResponder(view))
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "π", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))

        let undo = UndoManager()
        editor.undoManager = undo
        let source = editor.clip.interleaved(0..<20)
        let clipboard = EditorSession.clipboard
        defer { EditorSession.clipboard = clipboard }
        EditorSession.clipboard = editor.clip.sliced(3..<4)
        editor.select(5..<12)
        editor.perform(.toggleLeft)
        view.keyDown(with: key)
        let sequence = try #require(playback.sequence)
        #expect(sequence.ranges == [2..<5, 12..<15])
        #expect(playback.channels == IndexSet(integer: 1))
        #expect(editor.clip.interleaved(0..<20) == source && editor.selection == 5..<12)
        #expect(!undo.canUndo && EditorSession.clipboard?.interleaved(0..<1) == editor.clip.interleaved(3..<4))
        #expect(view.accessibilityCustomActions()?.contains { $0.name == EditorCommand.previewCut.title } == true)
        #expect(!window.isVisible)
    }

    @Test func previewWithTheGapOpenPlaysSilenceForTheSelection() {
        defer { close() }
        defaults.set(false, forKey: "closeGapAfterDelete")
        editor.select(5..<12)
        editor.perform(.previewCut)
        #expect(playback.sequence == nil && playback.start == 2 && playback.finish == 15)
        #expect(playback.clip.interleaved(2..<5) == editor.clip.interleaved(2..<5))
        #expect(playback.clip.interleaved(5..<12) == [Double](repeating: 0, count: 14))
        #expect(playback.clip.interleaved(12..<15) == editor.clip.interleaved(12..<15))
        playback.elapsedFrames = 4
        editor.perform(.speedFaster)
        #expect(playback.start == 6 && playback.finish == 15 && playback.clip.interleaved(6..<7) == [0, 0])
        editor.perform(.play)
        #expect(playback.clip.interleaved(6..<7) == editor.clip.interleaved(6..<7))
    }

    @Test func cutPreviewUsesTheAvailableSideAtFileEdgesAndRequiresAnAudibleNeighbour() {
        defer { close() }
        defaults.set(true, forKey: "closeGapAfterDelete")
        // At either file edge only one neighbor remains to audition. Selecting the whole file or a collapsed
        // range removes that useful cut context and should disable the command.
        for (range, context) in [(0..<6, 6..<9), (12..<20, 9..<12)] {
            editor.select(range)
            editor.perform(.previewCut)
            #expect(playback.sequence?.ranges == [context])
        }
        editor.perform(.stop)
        for range in [0..<20, 5..<5] {
            editor.select(range)
            #expect(!editor.canPerform(.previewCut))
            editor.perform(.previewCut)
            #expect(!playback.isRunning)
        }
    }

    @Test(arguments: [true, false])
    func playheadAuditionShortcutUsesTheKeypressFrame(before: Bool) throws {
        defer { close() }
        editor.select(4..<15)
        editor.perform(.editRightChannel)
        editor.play(rate: 1, from: 6)
        playback.eventFrame = 12
        let view = WaveformInput(frame: .zero)
        view.session = editor
        view.shortcuts = ShortcutStore(defaults: defaults)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 1,
            windowNumber: 0, context: nil, characters: before ? "“" : "‘", charactersIgnoringModifiers: before ? "[" : "]",
            isARepeat: false, keyCode: before ? 33 : 30))
        view.keyDown(with: key)
        #expect(playback.start..<playback.finish == (before ? 2..<12 : 12..<20))
        #expect(playback.channels == IndexSet(integer: 1) && playback.isRunning)
        #expect(editor.position == 12 && editor.audiblePosition == 12 && editor.selection == 4..<15)
        playback.elapsedFrames = 1
        editor.perform(.stop)
        #expect(editor.position == 12 && editor.selection == 4..<15)
    }

    @Test(.timeLimit(.minutes(1)))
    func playheadAuditionCompletionKeepsTheEditingPosition() async throws {
        defer { close() }
        editor.seek(to: 5)
        editor.select(3..<8)
        editor.perform(.playAfterPlayhead)
        try #require(playback.isRunning && playback.finish == 15)
        await withCheckedContinuation { completion in
            playback.didStop = {
                playback.didStop = nil
                completion.resume()
            }
            playback.elapsedFrames = 10
            playback.isRunning = false
        }
        #expect(editor.transportLabel == "Paused" && editor.position == 5 && editor.selection == 3..<8)
    }

    @Test func changingAuditionSpeedKeepsItsEndpointAndTheEditingPosition() {
        defer { close() }
        editor.seek(to: 12)
        editor.perform(.playBeforePlayhead)
        playback.elapsedFrames = 3
        editor.perform(.speedSlower)
        #expect(playback.start == 5 && playback.finish == 12 && playback.rate == 0.8)
        editor.perform(.stop)
        #expect(editor.position == 12)
    }

    @Test func playheadAuditionRequiresAudioOnItsSide() {
        defer { close() }
        #expect(!editor.canPerform(.playBeforePlayhead) && editor.canPerform(.playAfterPlayhead))
        editor.seek(to: editor.clip.frameCount)
        #expect(editor.canPerform(.playBeforePlayhead) && !editor.canPerform(.playAfterPlayhead))
        editor.documentAllowsEdits = { false }
        #expect(!editor.canPerform(.playBeforePlayhead) && !editor.canPerform(.playAfterPlayhead))
    }

    @Test(arguments: [0, 8, 20])
    func aroundPlayheadAuditionKeepsAnEmptySelection(anchor: Int) throws {
        defer { close() }
        editor.seek(to: anchor)
        editor.select(anchor..<anchor)
        let input = WaveformInput(frame: .zero)
        input.session = editor
        input.shortcuts = ShortcutStore(defaults: defaults)
        // Use an assigned chord with collapsed brackets to exercise the real waveform route. The playhead
        // supplies the audition anchor and the file limits clamp its context from either end.
        try input.shortcuts.assign(.init("b"), to: .playAroundPlayhead)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        input.keyDown(with: event)
        #expect(playback.isRunning && playback.start == max(0, anchor - 10) && playback.finish == min(20, anchor + 10))
        editor.perform(.stop)
        #expect(editor.position == anchor && editor.selection == anchor..<anchor)
    }

    @Test func stopAndReturnKeepsTheOriginThroughSeekAndSpeedChanges() throws {
        defer { close() }
        editor.seek(to: 2)
        editor.select(4..<15)
        #expect(!editor.canPerform(.stopAndReturn))
        editor.perform(.playSelection)
        #expect(playback.start == 4)
        editor.seek(to: 6)
        playback.elapsedFrames = 1
        editor.perform(.speedSlower)
        try #require(playback.start == 7 && editor.canPerform(.stopAndReturn))
        editor.perform(.stopAndReturn)
        #expect(!playback.isRunning && editor.position == 2 && editor.selection == 4..<15 && editor.transportLabel == "Stopped")
        #expect(!editor.canPerform(.stopAndReturn))
    }
}

extension WaveformAuditionTests {
    @Test func speechSpeedSwitchKeepsTheSourceFrameAndWindBehaviour() {
        defer { close() }
        editor.play(rate: 1, from: 2)
        playback.elapsedFrames = 3
        editor.perform(.preserveSpeechPitch)
        #expect(editor.navigation.preserveSpeechPitch)
        #expect(playback.start == 5)
        editor.perform(.speedFaster)
        #expect(playback.rate == 1.25)
        playback.elapsedFrames = 2
        editor.perform(.markStart)
        #expect(editor.selection.lowerBound == 7)
        editor.perform(.stop)
        for _ in 0..<12 { editor.perform(.speedFaster) }
        #expect(editor.navigation.normalRate == 2)
        for _ in 0..<18 { editor.perform(.speedSlower) }
        #expect(editor.navigation.normalRate == 0.5)
        editor.perform(.preserveSpeechPitch)
        editor.perform(.speedSlower)
        #expect(editor.navigation.normalRate == 0.4)
    }

    @Test(arguments: [0.5, 0.8, 1.25, 2.0])
    func playbackCompensationPreservesThePitchOfATone(_ rate: Double) async throws {
        // The live player's faster or slower sample clock changes 440 Hz by
        // this exact factor. Exercise the same pitch unit offline and count
        // crossings away from its startup and tail transients.
        let cents = AudioTransport.correctionCents(for: rate)
        let actual = try await Self.frequency(at: rate, correction: Double(cents) / 100)
        #expect(abs(actual - 440) < 4)
        #expect(AudioTransport.correctionCents(for: -rate) == 0)
    }

    @concurrent private static func frequency(at rate: Double, correction: Double) async throws -> Double {
        let values = (0..<96_000).map { Float(0.2 * sin(2 * .pi * 440 * rate * Double($0) / 48_000)) }
        let source = try AudioClip(samples: [values], sampleRate: 48_000)
        let output = try TimePitchEffect.process(source, semitones: correction, speed: 1)
        let middle = output.samples(channel: 0, in: 24_000..<72_000)
        return Double(zip(middle, middle.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count)
    }
}

extension WaveformAuditionTests {
    @Test(.timeLimit(.minutes(1)))
    func pauseStopAndSelectionCompletionKeepIndependentDestinations() async throws {
        defer { close() }
        defaults.set(PlaybackRules.Stop.start.rawValue, forKey: "transport.stopRule")
        defaults.set(PlaybackRules.End.origin.rawValue, forKey: "transport.selectionEnd")
        editor.select(5..<11)
        editor.seek(to: 3)
        editor.perform(.playSelection)
        playback.elapsedFrames = 2
        editor.perform(.pause)
        #expect(editor.position == 7)
        editor.perform(.play)
        #expect(playback.start == 7)
        playback.elapsedFrames = 3
        editor.perform(.stop)
        #expect(editor.position == 7)
        editor.perform(.playSelection)
        try #require(playback.finish == 11)
        await withCheckedContinuation { completion in
            playback.didStop = { playback.didStop = nil; completion.resume() }
            playback.elapsedFrames = 6
            playback.isRunning = false
        }
        #expect(editor.position == 7)
        #expect(editor.selection == 5..<11)
    }
}

extension WaveformAuditionTests {
    @Test func pausesOnlySeparateWholePassesAndDoNotAdvanceTheSourceClock() throws {
        let source = try AudioClip(samples: [[0.5, 0.25, 0, 0.75, 0.125]], sampleRate: 8_000)
        let sequence = try PlaybackSequence.repeating([0..<2, 3..<5], count: 3, pauseFrames: 2)
        #expect(sequence.length == 16)
        #expect(sequence.segment(at: 4) == 5..<5)
        #expect(sequence.segment(at: 5) == 5..<5)
        #expect(sequence.segment(at: 6) == 0..<2)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let block = try #require(AudioTransport.buffer(clip: source, sequence: sequence, offset: 0, length: 16, format: format, selectedChannels: nil))
        let channel = try #require(block.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: channel, count: 16))
        #expect(samples == [0.5, 0.25, 0.75, 0.125, 0, 0, 0.5, 0.25, 0.75, 0.125, 0, 0, 0.5, 0.25, 0.75, 0.125])
        let loop = try PlaybackSequence.repeating([2..<4], count: 0, pauseFrames: 2, intro: 0..<2)
        #expect(loop.segment(at: 6) == 2..<4)
        #expect(loop.chunk(at: 5).silence == 1)
        #expect(loop.seeking(to: 4, after: 5)?.segment(at: 1) == 2..<4)
    }
}
