import AppKit
import Testing
@testable import AUdit

@MainActor struct SlowPlaybackTests {
    private let defaults: UserDefaults
    private let speech: EditorSpeech

    init() throws {
        defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }

    @Test(arguments: [true, false])
    func waveformPlaysFromTheKeypressFrameAtHalfSpeed(forward: Bool) throws {
        let playback = SilentPlayback()
        let clip = try AudioClip(samples: [[Float](repeating: 0, count: 20)], sampleRate: 10)
        let editor = EditorSession(clip: clip, displayName: "Slow playback", speech: speech, defaults: defaults, audio: playback)
        defer { editor.close() }
        // Start normal playback at five and expose frame eight through the key event. Slow playback must
        // begin at the event frame in either direction.
        editor.play(rate: 1, from: 5)
        playback.eventFrame = 8
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: forward ? "l" : "j", charactersIgnoringModifiers: forward ? "l" : "j",
            isARepeat: false, keyCode: forward ? 37 : 38))

        try #require(editor.startHeldPlayback(forward ? .playSlowForward : .playSlowBackward, event: event))
        #expect(playback.start == 8 && playback.finish == (forward ? 20 : 0))
        #expect(playback.rate == (forward ? 0.5 : -0.5))
        #expect(editor.speechState == .playing)

        playback.eventFrame = forward ? 9 : 7
        editor.releaseSlowPlayback(at: 1)
        #expect(!playback.isRunning && editor.position == playback.eventFrame)
        #expect(editor.speechState == .paused)
    }

    @Test func waveformSlowPlaybackRemainsAtHalfSpeedWhenNormalSpeedChanges() throws {
        let player = SilentPlayback()
        let clip = try AudioClip(samples: [[Float](repeating: 0, count: 20)], sampleRate: 10)
        let editor = EditorSession(clip: clip, displayName: "Slow playback", speech: speech, defaults: defaults, audio: player)
        defer { editor.close() }
        editor.seek(to: 10)

        editor.perform(.playSlowBackward)
        editor.perform(.speedSlower)
        editor.releaseSlowPlayback(at: nil)
        #expect(player.isRunning && player.rate == -0.5)

        editor.perform(.play)
        #expect(player.rate == 0.8)
    }

    @Test(arguments: [true, false])
    func timelineStartsAtTheKeypressFrameAndPausesAtRelease(forward: Bool) async throws {
        let playback = SilentTimelinePlayback()
        let session = TimelineSession(speech: speech, defaults: defaults, transport: playback)
        defer { session.close() }
        session.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: 20)]))
        session.seek(5)
        session.perform(.play)
        await session.playbackRequest?.value
        playback.eventFrame = 8

        try #require(session.perform(forward ? .playSlowForward : .playSlowBackward, at: 1, holdingSlowPlayback: true))
        await session.playbackRequest?.value
        #expect(session.speed == (forward ? 0.5 : -0.5))
        #expect(playback.bounds == (forward ? 8..<20 : 0..<8))

        playback.eventFrame = forward ? 9 : 7
        session.releaseSlowPlayback(at: 2)
        #expect(!playback.isRunning && session.position == playback.eventFrame)
        #expect(session.status == "Paused")
    }

    @Test func releasingAChordCancelsTimelinePlaybackThatIsPreparing() async throws {
        let playback = SilentTimelinePlayback()
        let session = TimelineSession(speech: speech, defaults: defaults, transport: playback)
        defer { session.close() }
        session.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: 20)]))
        session.seek(8)

        try #require(session.perform(.playSlowBackward, at: nil, holdingSlowPlayback: true))
        let request = try #require(session.playbackRequest)
        session.releaseSlowPlayback(at: nil)
        await request.value

        #expect(session.playbackRequest == nil && session.status == "Paused")
        #expect(!playback.isRunning && session.position == 8)
    }

    @Test func releasingAnOldChordLeavesReplacementPlaybackRunning() async throws {
        let playback = SilentTimelinePlayback()
        let session = TimelineSession(speech: speech, defaults: defaults, transport: playback)
        defer { session.close() }
        session.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: 20)]))
        session.seek(8)
        try #require(session.perform(.playSlowBackward, at: nil, holdingSlowPlayback: true))
        session.perform(.play)

        session.releaseSlowPlayback(at: nil)
        await session.playbackRequest?.value
        #expect(playback.isRunning && session.speed == 1)
    }
}
