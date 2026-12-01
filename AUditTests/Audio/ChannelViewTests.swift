import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct ChannelViewTests {
    @Test func reorderedChannelsShareSparsePiecesAndPreserveCuesAndSpeakerLabels() throws {
        let words = [Double.leastNonzeroMagnitude, (0.5).nextUp, -0.0]
        let edge = try AudioClip(stored: words.withUnsafeBytes { Data($0) }, frames: 1, rate: 48_000, channels: 3)
        let silence = try AudioClip.silence(frames: 150_000, sampleRate: 48_000, channels: 3)
        var source = try AudioClip.joining([edge, silence, edge], sampleRate: 48_000, channels: 3)
        let labels = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center]
        source.sourceFormat = .init(fileExtension: "caf", formatID: kAudioFormatLinearPCM, bits: 64, floatingPoint: true,
                                    metadata: [:], channelLayout: StereoDownmix.layout(labels))
        source.cuePoints = [.init(frame: 1, name: "Cue")]
        let metrics = AudioWorkMetrics()
        // Select channels in reverse order and count scratch writes. The reordered view must share storage
        // while keeping the corresponding labels and the exact sample words.
        let view = try AudioWorkMetrics.$current.withValue(metrics) { try source.selectingChannels([2, 0]) }
        #expect(metrics.counts.scratchPCMBytes == 0)
        #expect(view.frameCount == 150_002 && view.cuePoints == source.cuePoints)
        #expect(StereoDownmix.labels(view) == [labels[2], labels[0]])
        #expect(view.interleaved(0..<1).map(\.bitPattern) == [words[2].bitPattern, words[0].bitPattern])
        #expect(view.interleaved(120_000..<120_001) == [0, 0])
        let reordered = try view.selectingChannels([1, 0]).sliced(150_001..<150_002)
        #expect(reordered.interleaved(0..<1).map(\.bitPattern) == [words[0].bitPattern, words[2].bitPattern])
        #expect(reordered.samples(channel: 1, in: 0..<1).first?.bitPattern == Float(-0.0).bitPattern)
        var spans = [(Range<Int>, UUID)]()
        view.forEachStoredSpan(in: 0..<view.frameCount) { range, store, _ in spans.append((range, store)) }
        #expect(spans.map(\.0) == [0..<1, 150_001..<150_002])
        #expect(spans.first?.1 == spans.last?.1)
    }

    @Test func selectedPackedPCMChannelsCrossDecodedBlockBoundaries() throws {
        let format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger, mBytesPerPacket: 12,
            mFramesPerPacket: 1, mBytesPerFrame: 12, mChannelsPerFrame: 3, mBitsPerChannel: 32, mReserved: 0)
        let words = (0..<(5_500 * 3)).map { Int32(16_777_217 + $0) }
        let store = try AudioSampleStore(snapshot: words.withUnsafeBytes { Data($0) }, offset: 0, frames: 5500, packing: PackedPCM(format))
        let source = AudioClip(store: store, frames: 5_500, rate: 48_000, channels: 3)
        let view = try source.selectingChannels([1, 2]).selectingChannels([1])
        let visible = 2_728..<2_736
        let expected = visible.map { Double(words[$0 * 3 + 2]) / 2_147_483_648 }
        #expect(view.interleaved(visible) == expected)
        #expect(view.samples(channel: 0, in: visible) == expected.map(Float.init))
        #expect(try source.selectingChannels([0, 1, 2]).sampleIdentity == source.sampleIdentity)
        #expect(throws: AudioEditError.self) { try source.selectingChannels([2, 2]) }
    }

    @Test func peakTilesDistinguishLeftAndRightChannelViews() async throws {
        let frames = 16_384
        let source = try AudioClip(samples: [Array(repeating: -0.25, count: frames), Array(repeating: 0.75, count: frames)],
                                   sampleRate: 48_000)
        let cache = WaveformPeakCache()
        let left = try source.selectingChannels([0])
        let right = try source.selectingChannels([1])
        let a = try await cache.peaks(clip: left, range: 0..<frames, width: 1)
        let b = try await cache.peaks(clip: right, range: 0..<frames, width: 1)
        #expect(a.channels[0][0].low == -0.25 && b.channels[0][0].high == 0.75)
        let count = await cache.builtTiles
        let trim = right.sliced(0..<frames)
        let second = try await cache.peaks(clip: trim, range: 0..<frames, width: 1)
        #expect(second.channels[0][0].high == 0.75)
        #expect(await cache.builtTiles == count)
    }
}
