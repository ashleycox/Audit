import Foundation
import Testing
@testable import AUdit

struct EditComparisonTests {
    @Test func cutClosesGapWhileSilencePreservesFrames() async throws {
        let audio = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5, 0.625]], sampleRate: 8_000)
        let cut = try await compare(audio, selecting: 2..<4, ripple: true)
        let silence = try await compare(audio, selecting: 2..<4, ripple: false)

        #expect(cut.original.audio.interleaved(0..<5) == [0.125, 0.25, 0.375, 0.5, 0.625])
        #expect(cut.cut.preview.audio.interleaved(0..<3) == [0.125, 0.25, 0.625])
        #expect(cut.cut.shiftedFrames == 2)
        // The last source sample moves from frame four to frame two after a two-frame ripple cut. Fixed-time
        // silence leaves the same sample at its original position.
        #expect(cut.cut.preview.correspondingFrame(from: 4, in: cut.original) == 2)
        #expect(silence.cut.preview.audio.interleaved(0..<5) == [0.125, 0.25, 0, 0, 0.625])
        #expect(silence.cut.shiftedFrames == 0)
    }

    @Test func selectedChannelCutKeepsOtherChannelAtOriginalFrames() async throws {
        let audio = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5], [0.625, 0.75, 0.875, 0.9375]], sampleRate: 8_000)
        let result = try await EditComparison.prepare(.init(source: .waveform(audio, channels: [0]), selection: 1..<3,
                                                             ripple: true, before: 4, after: 4, unavailablePlugins: [],
                                                             measureLoudness: false, joinThreshold: -24))
        let output = try #require(waveform(result.cut.candidate))
        #expect(output.frameCount == 4)
        #expect(output.interleaved(0..<4) == [0.125, 0.625, 0.5, 0.75, 0, 0.875, 0, 0.9375])
        #expect(result.crossfade == nil)
    }

    @Test func waveformCrossfadeBlendsBothSidesAndKeepsRemainingMarkers() async throws {
        var audio = try AudioClip(samples: [[0.125, 0.125, 0.125, -0.625, -0.625, 0.375, 0.375, 0.375]], sampleRate: 8_000)
        audio.cuePoints = [.init(frame: 2, name: "Before"), .init(frame: 5, name: "After")]
        audio.namedRanges = [
            try #require(TimelineNamedRange(name: "Outgoing", frames: 1..<3)),
            try #require(TimelineNamedRange(name: "Incoming", frames: 5..<7))
        ]
        let result = try await compare(audio, selecting: 3..<5, ripple: true)
        let crossfade = try #require(result.crossfade)
        let output = try #require(waveform(crossfade.candidate))

        #expect(crossfade.crossfadeFrames == 3)
        #expect(crossfade.candidate.duration == 3)
        #expect(output.interleaved(0..<1) == [0.125])
        #expect(output.interleaved(2..<3) == [0.375])
        #expect(output.cuePoints.map(\.frame) == [0, 2])
        #expect(output.cuePoints.map(\.name) == ["After", "Before"])
        #expect(output.namedRanges.map(\.frames) == [1..<3, 0..<2])
    }

    @Test func projectMixKeepsUntargetedTracksAtTheirOriginalTime() async throws {
        let voice = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5, 0.625]], sampleRate: 8_000)
        let bed = try AudioClip(samples: [[0.125, 0, 0, 0.25, 0]], sampleRate: 8_000)
        let voiceID = UUID()
        let bedID = UUID()
        let voiceTrack = TimelineTrack(name: "Voice", regions: [.init(asset: voiceID, name: "Voice", start: 0, source: 0..<5)])
        let bedTrack = TimelineTrack(name: "Bed", regions: [.init(asset: bedID, name: "Bed", start: 0, source: 0..<5)])
        let project = TimelineProject(sampleRate: 8_000, tracks: [voiceTrack, bedTrack], assets: [voiceID: voice, bedID: bed])
        let result = try await EditComparison.prepare(.init(source: .project(project, tracks: [voiceTrack.id]), selection: 1..<3,
                                                             ripple: true, before: 1, after: 4, unavailablePlugins: [],
                                                             measureLoudness: false, joinThreshold: -24))

        #expect(result.cut.shiftedFrames == 2)
        #expect(result.cut.candidate.duration == 5)
        let peak = result.cut.preview.audio.interleaved(3..<4)
        #expect(peak == [0.25, 0.25])
    }

    private func compare(_ audio: AudioClip, selecting selection: Range<Int>, ripple: Bool) async throws -> EditComparison {
        try await EditComparison.prepare(.init(source: .waveform(audio, channels: [0]), selection: selection, ripple: ripple,
                                               before: 8, after: 8, unavailablePlugins: [], measureLoudness: false, joinThreshold: -24))
    }

    private func waveform(_ candidate: EditComparison.Candidate) -> AudioClip? {
        if case .waveform(let clip) = candidate { return clip }
        return nil
    }
}
