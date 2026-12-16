import AppKit
import Testing
@testable import AUdit

@MainActor struct ContinuousEditingTests {
    @Test func producerChangesRevisionAtBlockBoundaryAndDrainsOnce() throws {
        let source = try AudioClip(samples: [[0, 1, 2, 3, 4, 5]], sampleRate: 10)
        let stream = LiveWaveform(.init(audio: source, anchor: 0, end: 6, channels: nil))
        let first = try #require(stream.read(offset: 0, count: 3))
        let trimmed = source.sliced(2..<6)
        let next = LiveWaveform.Source(audio: trimmed, anchor: -2, end: 4, channels: nil)
        #expect(stream.replace(next))
        let last = try #require(stream.read(offset: 3, count: 5))
        #expect(first.range == 0..<3)
        #expect(last.range == 1..<4)
        #expect(last.audio.sampleIdentity == trimmed.sampleIdentity)
        #expect(!stream.replace(next))
        #expect(stream.read(offset: 6, count: 1) == nil)
    }

    @Test(arguments: [1, 4, 8])
    func cutBeforeAcrossOrAfterTheClockAndUndo(_ frame: Int) throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let playback = SilentPlayback()
        let sound = try AudioClip.silence(frames: 20, sampleRate: 10, channels: 1)
        let editor = EditorSession(clip: sound, displayName: "audit-demo.wav",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: playback)
        defer { editor.close() }
        let undo = UndoManager()
        editor.undoManager = undo
        editor.play(rate: 1.25, from: 0, until: 15)
        playback.elapsedFrames = frame
        editor.select(3..<6)
        undo.beginUndoGrouping()
        editor.perform(.deleteSelection)
        undo.endUndoGrouping()
        #expect(playback.isRunning && playback.rate == 1.25)
        #expect(playback.start == (frame < 3 ? frame : max(3, frame - 3)))
        #expect(playback.finish == 12)
        undo.undo()
        #expect(playback.isRunning && playback.finish == 15)
        #expect(playback.start == (frame == 4 ? 6 : frame))
        undo.redo()
        #expect(playback.isRunning && playback.finish == 12)
    }

    @Test func projectEditsAndUndoFollowTheMixClock() async throws {
        let player = SilentTimelinePlayback()
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: player)
        defer { session.close() }
        let asset = UUID()
        let source = try AudioClip(samples: [[Float](repeating: 0.25, count: 48000)], sampleRate: 48000)
        let track = TimelineTrack(name: "Piano", regions: [.init(asset: asset, name: "Music", start: 0, source: 0..<48000)])
        session.load(.init(tracks: [track], assets: [asset: source]))
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        session.play(1.25, from: 0, until: 24000)
        await session.playbackRequest?.value
        try #require(player.isRunning)
        player.currentFrame = 6000
        undo.beginUndoGrouping()
        session.updateTrack(track.id, action: "Rename Track") { $0.name = "Music" }
        undo.endUndoGrouping()
        #expect(player.isRunning && player.bounds.lowerBound == 0)
        #expect(session.currentPosition() == 6000)
        session.selectedTracks = [track.id]
        session.selection = 200..<1200
        undo.beginUndoGrouping()
        #expect(session.deleteRange(all: false, action: "Delete"))
        undo.endUndoGrouping()
        await session.playbackRequest?.value
        #expect(player.isRunning && player.bounds.lowerBound == 6000)
        #expect(session.speed == 1.25 && session.auditionSpan?.finish == 24000)
        #expect(session.position == 6000 && session.selection == 200..<200)
        player.currentFrame = 9000
        undo.undo()
        await session.playbackRequest?.value
        #expect(player.isRunning && player.bounds.lowerBound == 9000)
        #expect(session.duration == 48000 && session.selection == 200..<1200)
    }
}
