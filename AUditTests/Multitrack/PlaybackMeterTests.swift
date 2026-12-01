import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct PlaybackMeterTests {
    @Test func metersFollowAudibleTracksBalanceAndMasterGain() async throws {
        let audio = try AudioClip(samples: [[1, 0.5, 0.25, 0.125]], sampleRate: 20)
        let id = UUID()
        let clip = TimelineRegion(asset: id, name: "Impulse", start: 0, source: 0..<audio.frameCount)
        var right = TimelineTrack(name: "Right", regions: [clip])
        // Pan the only audible track all the way right and apply half gain on the master. The track peak
        // should remain at its own level while the left master channel is silent and the right falls by half.
        right.pan = 1
        var mutedClip = clip
        mutedClip.id = UUID()
        var silent = TimelineTrack(name: "Muted", regions: [mutedClip])
        silent.muted = true
        var project = TimelineProject(sampleRate: 20, tracks: [silent, right], assets: [id: audio])
        project.masterGainDB = 20 * log10(0.5)
        let mix = try await TimelinePlaybackSource.prepare(project)
        let reading = try await mix.levels(at: 1)
        #expect(reading.tracks[silent.id] == nil)
        #expect(reading.tracks[right.id] == 0.5)
        #expect(reading.master == [0, 0.25])
        #expect(try await mix.levels(at: audio.frameCount).master == [0, 0])
    }

    @Test func playbackCanStartAtTheLastFramesOfASparseDay() async throws {
        let frame = 24 * 3600 * 48_000
        let audio = try AudioClip(samples: [[0.25, -0.75, 0.5]], sampleRate: 48_000)
        let id = UUID()
        let track = TimelineTrack(name: "Late clip", regions: [.init(asset: id, name: "Click", start: frame, source: 0..<3)])
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        let source = try await TimelinePlaybackSource.prepare(project)
        #expect(source.master == nil && source.frozen.isEmpty)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 5))
        block.frameLength = 5
        #expect(try source.fill(block, within: (frame - 2)..<(frame + 3)))
        let channels = try #require(block.floatChannelData)
        #expect(Array(UnsafeBufferPointer(start: channels[0], count: 5)) == [0, 0, 0.25, -0.75, 0.5])
        #expect(source.cachedLevels(at: frame).master == [0.75, 0.75])
    }

    @MainActor @Test func renamingATrackKeepsPlaybackDataButChangingGainInvalidatesIt() async throws {
        let audio = try AudioClip(samples: [[1]], sampleRate: 20), id = UUID()
        let track = TimelineTrack(name: "First", regions: [.init(asset: id, name: "Note", start: 0, source: 0..<1)])
        let project = TimelineProject(sampleRate: 20, tracks: [track], assets: [id: audio])
        let session = TimelineSession()
        session.load(project)
        let source = try await TimelinePlaybackSource.prepare(project)
        session.cachedPlayback = source
        session.updateTrack(track.id, action: "Rename Track") { $0.name = "Lead" }
        #expect(session.cachedPlayback === source)
        session.updateTrack(track.id, action: "Track Gain") { $0.gainDB = -6 }
        #expect(session.cachedPlayback == nil)
    }

    @Test func anEditInAnotherRegionRetainsOnlyUnchangedCachedBlocks() async throws {
        let audio = try AudioClip(samples: [[1, 0.5, 0.25, 0.1]], sampleRate: 20), id = UUID()
        let left = TimelineRegion(asset: id, name: "First", start: 0, source: 0..<2)
        let right = TimelineRegion(asset: id, name: "Second", start: 2, source: 2..<4)
        let track = TimelineTrack(name: "Notes", regions: [left, right])
        var project = TimelineProject(sampleRate: 20, tracks: [track], assets: [id: audio])
        let original = try await TimelinePlaybackSource.prepare(project)
        _ = try await original.levels(at: 0)
        _ = try await original.levels(at: 2)
        project.tracks[0].regions[1].start = 3
        let updated = try await TimelinePlaybackSource.prepare(project, recent: original.recentAudio())
        #expect(updated.cachedLevels(at: 0).master == [1, 1])
        #expect(updated.cachedLevels(at: 2).master == [0, 0])
        #expect(try await updated.levels(at: 3).master == [0.25, 0.25])
    }

    @Test(arguments: [false, true])
    func progressiveNativeInsertAndDepthMatchTheRenderedMixIncludingTail(onMaster: Bool) async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let impulse: [Float] = [0.8] + [Float](repeating: 0, count: 199)
        let audio = try AudioClip(samples: [impulse, impulse.map { $0 * -0.5 }], sampleRate: 48_000), id = UUID()
        let region = TimelineRegion(asset: id, name: "Impulse", start: 0, source: 0..<200)
        let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                     subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        let insert = PluginInsert(descriptor: delay, channelTarget: onMaster ? nil : .right, parameters: [
            String(kDelayParam_DelayTime): 0.006, String(kDelayParam_Feedback): 30, String(kDelayParam_WetDryMix): 65
        ])
        var track = TimelineTrack(name: "Delayed", regions: [region], gainDB: -3, pan: -0.25, format: .stereo)
        track.depth = 0.5
        if !onMaster { track.inserts = [insert] }
        var project = TimelineProject(tracks: [track], assets: [id: audio])
        if onMaster { project.masterInserts = [insert] }
        let expected = try await frozenReference(project)
        let source = try #require(try await TimelineForwardPlayback.prepare(project))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 257))
        var output: [[Float]] = [[], []]
        while output[0].count < expected.frameCount + 515 {
            let start = output[0].count
            block.frameLength = block.frameCapacity
            #expect(try source.fill(block, within: start..<(start + 257)))
            let n = Int(block.frameLength)
            let data = try #require(block.floatChannelData)
            for side in 0..<2 { output[side] += UnsafeBufferPointer(start: data[side], count: n) }
            if n < 257 { break }
        }
        #expect(output[0].count == expected.frameCount)
        for side in 0..<2 {
            let reference = expected.samples(channel: side, in: 0..<expected.frameCount)
            let error = zip(reference, output[side]).map { abs($0 - $1) }.max() ?? 1
            #expect(error < 0.00001)
        }
    }

    @Test func forwardSeekReconstructsNativeEffectStateAcrossSeveralInputBlocks() async throws {
        let rate = 48_000.0, frames = 18_000
        let signal = (0..<frames).map { Float(0.4 * sin(Double($0) * 0.03)) }
        let audio = try AudioClip(samples: [signal], sampleRate: rate), id = UUID()
        let region = TimelineRegion(asset: id, name: "Tone", start: 0, source: 0..<frames)
        let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                     subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        var track = TimelineTrack(name: "Tone", regions: [region])
        track.inserts = [PluginInsert(descriptor: delay, parameters: [
            String(kDelayParam_DelayTime): 0.01, String(kDelayParam_Feedback): 35, String(kDelayParam_WetDryMix): 80
        ])]
        let project = TimelineProject(sampleRate: rate, tracks: [track], assets: [id: audio])
        let expected = try await frozenReference(project)
        let source = try #require(try await TimelineForwardPlayback.prepare(project))
        let range = 9_500..<14_000
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(range.count)))
        block.frameLength = block.frameCapacity
        #expect(try source.fill(block, within: range))
        #expect(block.frameLength == range.count)
        let data = try #require(block.floatChannelData)
        for side in 0..<2 {
            let reference = expected.samples(channel: side, in: range)
            let worst = reference.indices.max { abs(reference[$0] - data[side][$0]) < abs(reference[$1] - data[side][$1]) } ?? 0
            let error = abs(reference[worst] - data[side][worst])
            #expect(error < 0.00001, "Frame \(range.lowerBound + worst): expected \(reference[worst]), got \(data[side][worst]).")
        }
    }
    private func frozenReference(_ project: TimelineProject) async throws -> AudioClip {
        let source = try await TimelinePlaybackSource.prepare(project)
        return try AudioClip.make(frames: source.frameCount, sampleRate: project.sampleRate, channels: 2) { range in
            try source.planes(within: range, metering: false).audio
        }
    }

}
