import Foundation
import Testing
@testable import AUdit

@MainActor struct CueEditingTests {
    typealias Cue = AudioClip.Cue

    @Test func pasteKeepsSourceAndDestinationNamesAcrossUndoAndRedo() throws {
        var destination = try AudioClip.silence(frames: 10, sampleRate: 48_000, channels: 1)
        destination.cuePoints = [Cue(frame: 1, name: "Intro"), Cue(frame: 4, name: "Join"), Cue(frame: 9, name: "Outro")]
        var incoming = try AudioClip.silence(frames: 3, sampleRate: 48_000, channels: 1)
        incoming.cuePoints = [Cue(frame: 0, name: "Voice"), Cue(frame: 1, name: "Breath"), Cue(frame: 3, name: "End")]
        let saved = EditorSession.clipboard
        let editor = EditorSession(clip: destination, displayName: "Paste")
        defer { EditorSession.clipboard = saved; editor.close() }
        EditorSession.clipboard = incoming
        let history = UndoManager()
        history.groupsByEvent = false
        editor.undoManager = history
        // Paste exactly at the existing Join cue. Incoming cues at both insertion edges exercise boundary
        // affinity while undo and redo must restore the original names and positions.
        editor.select(4..<4)
        history.beginUndoGrouping()
        editor.perform(.paste)
        history.endUndoGrouping()
        let pasted = [Cue(frame: 1, name: "Intro"), Cue(frame: 4, name: "Voice"), Cue(frame: 5, name: "Breath"),
                      Cue(frame: 7, name: "Join"), Cue(frame: 12, name: "Outro")]
        #expect(editor.clip.cuePoints == pasted)
        #expect(editor.cues == [1, 4, 5, 7, 12])
        editor.perform(.undo)
        #expect(editor.clip.cuePoints == destination.cuePoints)
        editor.perform(.redo)
        #expect(editor.clip.cuePoints == pasted)
    }

    @Test func effectChainFollowsReversedBoundariesIncludingEndOfFile() async throws {
        var clip = try AudioClip.silence(frames: 10, sampleRate: 48_000, channels: 1)
        clip.cuePoints = [Cue(frame: 1, name: "Intro"), Cue(frame: 2, name: "In"),
                          Cue(frame: 4, name: "Accent"), Cue(frame: 10, name: "Out")]
        let editor = EditorSession(clip: clip, displayName: "Reverse")
        defer { editor.close() }
        editor.select(2..<10)
        editor.process(name: "Reverse and filter") { selected in
            let reversed = try AudioEffects.reverse(selected)
            return try await WaveEffect.lowpass.render(reversed, values: [:], clipboard: nil)
        }
        try await finish(editor)
        #expect(editor.clip.cuePoints == [Cue(frame: 1, name: "Intro"), Cue(frame: 2, name: "Out"),
                                         Cue(frame: 8, name: "Accent"), Cue(frame: 10, name: "In")])
    }

    @Test func durationChangesMoveFullChannelCuesAndKeepSharedCuesOnMaskedEdits() async throws {
        var clip = try AudioClip.silence(frames: 16, sampleRate: 48_000, channels: 2)
        clip.cuePoints = [Cue(frame: 1, name: "Intro"), Cue(frame: 8, name: "Middle"), Cue(frame: 14, name: "Tail")]
        let editor = EditorSession(clip: clip, displayName: "Tempo")
        let masked = EditorSession(clip: clip, displayName: "Left")
        defer { editor.close(); masked.close() }
        masked.setChannelScope(IndexSet(integer: 0))
        for session in [editor, masked] {
            session.select(4..<12)
            session.process(name: "Doppler") { selected in
                try CatalogEffect.doppler.render(selected, values: ["start": 200, "middle": 200, "end": 200])
            }
            try await finish(session)
        }
        #expect(editor.clip.frameCount == 12)
        #expect(editor.clip.cuePoints == [Cue(frame: 1, name: "Intro"), Cue(frame: 6, name: "Middle"), Cue(frame: 10, name: "Tail")])
        #expect(masked.clip.frameCount == clip.frameCount)
        #expect(masked.clip.cuePoints == clip.cuePoints)
    }

    @Test func silenceTrimmingRemovesOnlyCuesAttachedToDiscardedFrames() async throws {
        var clip = try AudioClip(samples: [[1, 1, 0, 0, 1, 1, 0, 0, 1]], sampleRate: 48_000)
        clip.cuePoints = [Cue(frame: 0, name: "Intro"), Cue(frame: 3, name: "Silence"),
                          Cue(frame: 5, name: "Beat"), Cue(frame: 8, name: "After")]
        let editor = EditorSession(clip: clip, displayName: "Trim silence")
        defer { editor.close() }
        editor.select(2..<8)
        editor.process(name: "Trim Silence") { try CatalogEffect.trimSilence.render($0, values: ["keep": 0]) }
        try await finish(editor)
        #expect(editor.clip.frameCount == 5)
        #expect(editor.clip.cuePoints == [Cue(frame: 0, name: "Intro"), Cue(frame: 3, name: "Beat"), Cue(frame: 4, name: "After")])
    }

    @Test func muteAndMixRetainNamedCuesInsideTheAffectedInterval() throws {
        var original = try AudioClip(samples: [[1, 1, 1, 1, 1]], sampleRate: 48_000)
        original.cuePoints = [Cue(frame: 2, name: "Beat"), Cue(frame: 5, name: "End")]
        let editor = EditorSession(clip: original, displayName: "Mute")
        defer { editor.close() }
        editor.select(1..<5)
        editor.perform(.mute)
        #expect(editor.clip.cuePoints == original.cuePoints)
        #expect(editor.clip.interleaved(0..<5) == [1, 0, 0, 0, 0])
        var addition = original
        addition.cuePoints = [Cue(frame: 1, name: "Voice"), Cue(frame: 2, name: "Count")]
        let mixed = try ChannelEditing.mix(original, with: addition)
        #expect(mixed.cuePoints == [Cue(frame: 1, name: "Voice"), Cue(frame: 2, name: "Beat"), Cue(frame: 5, name: "End")])
    }

    private func finish(_ editor: EditorSession) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while editor.isBusy, clock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(!editor.isBusy)
    }
}
