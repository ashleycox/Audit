import AppKit
import Testing
@testable import AUdit

@MainActor struct SpeechInsertionTests {
    private func editor(_ clip: AudioClip) throws -> EditorSession {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        return EditorSession(clip: clip, displayName: "Speech", speech: silent, defaults: defaults)
    }

    @Test func insertionTargetsThePlayheadAndPreservesOtherChannelsAndUndo() async throws {
        let original = try AudioClip(samples: [[1, 2, 3], [4, 5, 6], [7, 8, 9]], sampleRate: 48_000)
        let session = try editor(original)
        defer { session.close() }
        session.toggleChannel(1)
        session.seek(to: 1)
        session.select(1..<3)
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        let voice = try AudioClip(samples: [[0.25, -0.25]], sampleRate: 48_000)
        undo.beginUndoGrouping()
        // Keep the undo group open until the asynchronous insert commits. The fixture supplies completed
        // synthesis so this tests the edit and undo without an installed voice.
        try await withCheckedThrowingContinuation { continuation in
            session.insertGeneratedSpeech(render: { voice }) { continuation.resume(with: $0) }
        }
        undo.endUndoGrouping()
        #expect(session.selection == 1..<3 && session.position == 1)
        #expect(session.clip.samples(channel: 0, in: 0..<5) == [1, 0.25, -0.25, 2, 3])
        #expect(session.clip.samples(channel: 1, in: 0..<5) == [4, 5, 6, 0, 0])
        #expect(session.clip.samples(channel: 2, in: 0..<5) == [7, 0.25, -0.25, 8, 9])
        undo.undo()
        #expect(session.clip.interleaved(0..<3) == original.interleaved(0..<3))
        #expect(session.selection == 1..<3 && session.selectedChannels == [0, 2])
    }

    @Test func cancellingBeforeInsertionPreservesTheWaveform() async throws {
        let session = try editor(.empty)
        defer { session.close() }
        let result = await withCheckedContinuation { continuation in
            session.insertGeneratedSpeech(render: {
                try Task.checkCancellation()
                return try .silence(frames: 128, sampleRate: 44_100, channels: 1)
            }) { continuation.resume(returning: $0) }
            #expect(!session.canPerform(.generateTextToSpeech))
            session.perform(.cancelProcessing)
        }
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(!session.isBusy)
        #expect(ActivityLedger.shared.entries.first(where: { $0.title == "Generate Text to Speech" })?.state == .cancelled)
        #expect(session.clip.frameCount == 0 && session.waveformRevision == 0)
    }

    @Test func emptyVoiceOutputCannotCreateAnEdit() async throws {
        let session = try editor(.empty)
        defer { session.close() }
        let result = await withCheckedContinuation { continuation in
            session.insertGeneratedSpeech(render: { .empty }) { continuation.resume(returning: $0) }
        }
        #expect(throws: (any Error).self) { try result.get() }
        #expect(session.waveformRevision == 0)
        #expect(ActivityLedger.shared.entries.first(where: { $0.title == "Generate Text to Speech" })?.state == .failed)
    }
}
