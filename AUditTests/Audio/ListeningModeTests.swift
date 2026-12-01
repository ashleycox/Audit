import AVFAudio
import Testing
@testable import AUdit

@MainActor struct ListeningModeTests {
    @Test(arguments: PlaybackChannelMode.allCases)
    func stereoListeningModeRoutesOnlyTheAuditionBuffer(_ mode: PlaybackChannelMode) throws {
        let samples: [[Float]] = [[0.5, -1, 0.25], [0.25, 1, -0.75]]
        let clip = try AudioClip(samples: samples, sampleRate: 48_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AudioTransport.buffer(clip: clip, range: 0..<3, reverse: false, format: format))
        mode.apply(to: buffer)
        let planes = try #require(buffer.floatChannelData)
        let heard = (0..<2).map { Array(UnsafeBufferPointer(start: planes[$0], count: 3)) }
        switch mode {
        case .stereo: #expect(heard == samples)
        case .mono: #expect(heard == [[0.375, 0, -0.25], [0.375, 0, -0.25]])
        case .leftToBoth: #expect(heard == [samples[0], samples[0]])
        case .rightToBoth: #expect(heard == [samples[1], samples[1]])
        }
        // Build another buffer from the same clip after routing the audition. The route may modify the
        // playback buffer, but the new read must still return the source's stereo samples.
        let original = try #require(AudioTransport.buffer(clip: clip, range: 0..<3, reverse: false, format: format))
        let originalPlanes = try #require(original.floatChannelData)
        #expect((0..<2).map { Array(UnsafeBufferPointer(start: originalPlanes[$0], count: 3)) } == samples)
    }
}
