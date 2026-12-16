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

extension EditComparisonTests {
    @Test func alignedMuteProvidesTheActualRemovedSamplesOnly() async throws {
        let clip = try AudioClip(samples: [[0.125, 0.25, -0.75, 0.5, 0.125]], sampleRate: 8_000)
        let muted = try await compare(clip, selecting: 1..<3, ripple: false)
        #expect(muted.cut.difference?.interleaved(0..<5) == [0, 0.25, -0.75, 0, 0])
        let cut = try await compare(clip, selecting: 1..<3, ripple: true)
        #expect(cut.cut.difference == nil)
    }

    @Test func suspectNavigationVisitsOnlyJoinsAboveTheThreshold() async throws {
        var clip = try AudioClip(samples: [[0.1, 0.2, 0.1, 0.15, 0.2, -0.9, 0.1, 0.15]], sampleRate: 8_000)
        clip.namedRanges = [try #require(TimelineNamedRange(name: "Jump", frames: 3..<5))]
        let query = EditComparison.Request(source: .waveform(clip, channels: [0]), selection: 0..<1, ripple: true,
                                            before: 3, after: 3, unavailablePlugins: [], measureLoudness: false, joinThreshold: -6)
        let result = try await EditComparison.suspect(query, nearby: [1..<2], forward: true, crossfade: false)
        #expect(result == 3..<5)
        #expect(clip.frameCount == 8)
    }

    @Test func auditionContextUsesEachClockAndClipsAtBothEnds() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let tool = AuditionContext.Tool.ends
        defaults.set(AuditionContext.Source.cut.rawValue, forKey: tool.key("source"))
        defaults.set(false, forKey: "cutPreviewLinked")
        defaults.set(0.2, forKey: "cutPreviewBefore")
        defaults.set(0.5, forKey: "cutPreviewAfter")
        defaults.set(true, forKey: tool.key("loop"))
        defaults.set(0.05, forKey: tool.key("pause"))
        let settings = AuditionContext(tool, defaults)
        let first = settings.span(around: 100..<100, in: 0..<900, rate: 1_000)
        #expect(first.shortened && first.range == 0..<600)
        let last = settings.span(around: 1_700..<1_700, in: 0..<1_800, rate: 2_000)
        #expect(last.shortened && last.range == 1_300..<1_800)
        let plan = try #require(try settings.sequence(for: first.range, rate: 1_000))
        #expect(plan.chunk(at: 600).silence == 50)
        #expect(plan.segment(at: 650).lowerBound == 0)
    }
}
