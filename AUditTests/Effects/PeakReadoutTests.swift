import Testing
@testable import AUdit

@MainActor struct PeakReadoutTests {
    @Test func reportsFirstLoudestFrameWithinChosenRangeAndChannels() async throws {
        let clip = try AudioClip(samples: [[1, 0.125, 0.25, -0.5, 1], [1, -0.5, -0.25, 0.25, 1]],
                                 sampleRate: 48_000)
        // The full-scale frames sit outside the selection. Inside it, both channels reach the same absolute
        // peak at different frames, so limiting the channel set changes which peak is reported.
        let values = try await SoundAnalysis.statistics(clip, range: 1..<4)
        #expect(SelectionPeakReadout.describe(values, channels: [0, 1], rate: clip.sampleRate).contains("frame 1, channel 2"))
        #expect(SelectionPeakReadout.describe(values, channels: [0], rate: clip.sampleRate).contains("frame 3, channel 1"))
        let silent = try AudioClip.silence(frames: 8, sampleRate: 48_000, channels: 1)
        let silence = try await SoundAnalysis.statistics(silent, range: 2..<7)
        #expect(SelectionPeakReadout.describe(silence, channels: [0], rate: silent.sampleRate) == "Silence (−∞ dBFS)")
    }
}
