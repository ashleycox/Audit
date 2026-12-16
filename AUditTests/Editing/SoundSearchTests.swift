import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct SoundSearchTests {
    @Test func passageDetectionTracksTheChosenChannelsAcrossBufferBoundaries() async throws {
        var right = [Float](repeating: 0, count: 8210)
        // Place the first event across the 4,096-frame block boundary, then add another active frame within
        // the allowed quiet gap. These samples should form one passage across the gap and block boundary.
        right[4095] = 0.5
        right[4096] = 0.5
        right[4103] = 0.5
        right[8200] = 0.5
        let clip = try AudioClip(samples: [Array(repeating: 0, count: right.count), right], sampleRate: 48_000)
        #expect(try await SoundSearch.passages(in: clip, range: 0..<clip.frameCount, channels: [1], thresholdDB: -12, quietFrames: 10, firstOnly: false) == [4095, 8200])
        #expect(try await SoundSearch.passages(in: clip, range: 0..<clip.frameCount, channels: [0], thresholdDB: -12, quietFrames: 1, firstOnly: true).isEmpty)
        #expect(try await SoundSearch.passages(in: clip, range: 0..<0, channels: [1], thresholdDB: -12, quietFrames: 1, firstOnly: false).isEmpty)
        let crossing = try AudioClip(samples: [[1, 0.5, -0.2, -0.3, -0.4, 0.01]], sampleRate: 8000)
        #expect(SoundSearch.zeroCrossing(in: crossing, near: 3, channel: 0) == 2)
        #expect(SoundSearch.zeroCrossing(in: crossing, near: 6, channel: 0) == 6)
    }

    @Test func loopClockMapsEveryBoundaryBackToTheOriginalFile() throws {
        let plan = try PlaybackSequence([0..<2, 2..<4, 2..<4, 4..<4, 4..<6])
        #expect(plan.length == 8)
        #expect((0...8).map { plan.segment(at: $0).lowerBound } == [0, 1, 2, 3, 2, 3, 4, 5, 6])
        let forever = try PlaybackSequence([0..<2, 4..<7], repeatBeginningAt: 2)
        #expect([0, 1, 2, 4, 5, 1_000_001].map { forever.segment(at: $0).lowerBound } == [0, 1, 4, 6, 4, 4])
        #expect(try PlaybackSequence([]).segment(at: 0).isEmpty)
    }

    @Test func oneFrameLoopFillsOneStereoBufferAcrossPassBoundaries() throws {
        let clip = try AudioClip(samples: [[0.1, 0.25, 0.3], [0.2, 0.5, 0.4]], sampleRate: 48_000)
        let plan = try PlaybackSequence(Array(repeating: 1..<2, count: 999) + [2..<3])
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let block = try #require(AudioTransport.buffer(clip: clip, sequence: plan, offset: 500, length: 500, format: format, selectedChannels: [0]))
        let channels = try #require(block.floatChannelData)
        #expect(channels[0][0] == 0.25 && channels[0][498] == 0.25 && channels[0][499] == 0.3)
        #expect(channels[1][0] == 0 && channels[1][499] == 0)
    }

    @Test @MainActor func insertIntoEmptySoundAndUndo() throws {
        let session = EditorSession(clip: .empty, displayName: "Silence")
        defer { session.close() }
        let undo = UndoManager()
        session.undoManager = undo
        undo.beginUndoGrouping()
        session.insertSilence(seconds: 0.25)
        undo.endUndoGrouping()
        #expect(session.clip.frameCount == 11_025 && session.selection == 0..<11_025)
        undo.undo()
        #expect(session.clip.frameCount == 0 && session.selection.isEmpty)
        session.insertSilence(seconds: .nan)
        #expect(session.clip.frameCount == 0)
    }
}
