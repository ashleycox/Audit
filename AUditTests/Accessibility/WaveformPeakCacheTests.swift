import Foundation
import Testing
@testable import AUdit

struct WaveformPeakCacheTests {
    @Test func cachedCellsMatchRawSamplesAcrossPixelBoundariesAndZoomLevels() async throws {
        let samples = (0..<32_768).map { frame in sin(Double(frame) * 0.319) * 0.75 }
        // Place a nonfinite value in one channel and two distinct peaks in the other to exercise activity and
        // extrema independently at several pixel widths.
        var stereo: [Double] = []
        for (frame, sample) in samples.enumerated() {
            stereo.append(frame == 9_193 ? .nan : sample)
            stereo.append(frame == 7_001 || frame == 21_500 ? -1 : sample * 0.2)
        }
        let clip = try AudioClip(stored: stereo.withUnsafeBytes { Data($0) }, frames: samples.count, rate: 48_000, channels: 2)
        let cache = WaveformPeakCache()
        for (range, width, threshold) in [(0..<32_768, 2, -6), (0..<32_768, 131, -6), (101..<31_598, 59, -30), (8_000..<9_601, 909, -30)] {
            let peaks = try await cache.peaks(clip: clip, range: range, width: width, activityDB: threshold)
            var bins = Array(repeating: Array(repeating: WaveformPeaks.Bin(), count: width), count: 2)
            var signals = Array(repeating: WaveformPeaks.Signal(), count: 2)
            let factor = Double(width) / Double(range.count)
            for frame in range {
                let bin = min(width - 1, Int(Double(frame - range.lowerBound) * factor))
                for channel in 0..<2 {
                    let value = stereo[frame * 2 + channel]
                    if value.isFinite {
                        bins[channel][bin].low = min(bins[channel][bin].low, Float(value))
                        bins[channel][bin].high = max(bins[channel][bin].high, Float(value))
                        signals[channel].measure(value, at: frame, threshold: pow(10, Double(threshold) / 20))
                    } else { signals[channel].hasNonfiniteSamples = true }
                }
            }
            #expect(peaks.channels == bins)
            #expect(peaks.signals == signals)
        }
    }

    @Test func movedSourceTilesRetainTheirPeaksAndReportAdjustedPositions() async throws {
        var samples = [Float](repeating: 0, count: 65_536)
        samples[32_801] = -1
        let clip = try AudioClip(samples: [samples], sampleRate: 48_000)
        let cache = WaveformPeakCache()
        _ = try await cache.peaks(clip: clip, range: 0..<clip.frameCount, width: 4)
        let builds = await cache.builtTiles
        #expect(builds == 4)
        let pad = try AudioClip.silence(frames: 791, sampleRate: 48_000, channels: 1)
        let shifted = try clip.replacing(0..<0, with: pad)
        let moved = try await cache.peaks(clip: shifted, range: 0..<shifted.frameCount, width: 51)
        #expect(moved.signals[0].peakFrame == 33_592)
        #expect(moved.signals[0].firstAboveThreshold == 33_592)
        #expect(await cache.builtTiles == builds)
        let restored = try await cache.peaks(clip: clip, range: 0..<clip.frameCount, width: 17)
        #expect(restored.signals[0].peakFrame == 32_801)
        #expect(await cache.builtTiles == builds)
    }

    @Test func cachedTimelinePeaksRespectEachRegionsFade() async throws {
        let frames = 24_576
        let clip = try AudioClip(samples: [Array(repeating: 1, count: frames)], sampleRate: 48_000)
        let id = UUID()
        var region = TimelineRegion(asset: id, name: "Fade", start: 1_000, source: 0..<frames, fadeIn: frames)
        let track = TimelineTrack(name: "Track", regions: [region], format: .mono)
        let project = TimelineProject(tracks: [track], assets: [id: clip])
        let rising = try await RegionDrawing.bins(for: region, track: track, project: project, visible: region.start..<region.end, width: 3)
        #expect(rising[0][0].high < 0.34 && rising[0][2].high == 1)
        region.fadeIn = 0
        region.fadeOut = frames
        let falling = try await RegionDrawing.bins(for: region, track: track, project: project, visible: region.start..<region.end, width: 3)
        #expect(falling[0][0].high == 1 && falling[0][2].high < 0.34)
    }

    @Test func tinyCacheCanEvictTilesWithoutChangingOutput() async throws {
        let clip = try AudioClip(samples: [Array(repeating: 0.7, count: 49_152)], sampleRate: 44_100)
        let cache = WaveformPeakCache(byteLimit: 2_048)
        let first = try await cache.peaks(clip: clip, range: 0..<clip.frameCount, width: 3)
        let count = await cache.builtTiles
        let second = try await cache.peaks(clip: clip, range: 0..<clip.frameCount, width: 2)
        #expect(first.signals == second.signals)
        #expect(second.channels[0].map(\.high) == [0.7, 0.7])
        #expect(await cache.builtTiles > count)
    }

    @Test func fullTilesSurviveFineCacheEvictionAtExactPixelEdges() async throws {
        // Two small overview pages fit, but the first detailed tiles do
        // not. A 13-pixel request splits several previously cached tiles.
        let frames = 66 * 8_192
        var values = [Double](repeating: 0, count: frames * 2)
        let width = 13
        let scale = Double(width) / Double(frames)
        var bins = Array(repeating: Array(repeating: WaveformPeaks.Bin(), count: width), count: 2)
        var signals = Array(repeating: WaveformPeaks.Signal(), count: 2)
        for pixel in 1..<width {
            let edge = Int(ceil(Double(pixel) / scale))
            for frame in (edge - 1)...edge {
                let column = Int(Double(frame) * scale)
                for channel in 0..<2 {
                    let sample = Double(pixel) * (frame == edge ? 1 : -1) / Double(channel + 16)
                    values[frame * 2 + channel] = sample
                    bins[channel][column].low = min(bins[channel][column].low, Float(sample))
                    bins[channel][column].high = max(bins[channel][column].high, Float(sample))
                    signals[channel].measure(sample, at: frame, threshold: 0.001)
                }
            }
        }
        let clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 2)
        let cache = WaveformPeakCache(byteLimit: 32_768)
        _ = try await cache.peaks(clip: clip, range: 0..<frames, width: 1)
        let builds = await cache.builtTiles
        let peaks = try await cache.peaks(clip: clip, range: 0..<frames, width: width)
        #expect(peaks.channels == bins)
        #expect(peaks.signals == signals)
        #expect(await cache.builtTiles == builds)
        #expect(await cache.usage.bytes <= 32_768)
    }

    @Test func splitTilesWithInvalidSamplesPreserveFiniteExtremaAndActivity() async throws {
        let frames = 4 * 16_384
        var values = [Double](repeating: 0, count: frames)
        values[17_001] = .nan
        values[18_000] = -0.125
        values[22_000] = 0.25
        values[29_999] = .infinity
        let clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 1)
        let cache = WaveformPeakCache(byteLimit: 8_192)
        let first = try await cache.peaks(clip: clip, range: 0..<frames, width: 1)
        let next = try await cache.peaks(clip: clip, range: 0..<frames, width: 3)
        #expect(next.channels[0] == [.init(low: -0.125), .init(high: 0.25), .init()])
        #expect(next.signals == first.signals)
        #expect(next.signals[0].hasNonfiniteSamples)
        #expect(next.signals[0].firstAboveThreshold == 18_000)
        #expect(next.signals[0].lastAboveThreshold == 22_000)
    }

    @Test func shortProjectionFailsBeforeUsingItsSamples() async throws {
        let clip = try AudioClip(samples: [Array(repeating: 1, count: 16_384)], sampleRate: 48_000)
        let cache = WaveformPeakCache()
        let projection = WaveformPeakCache.Projection(fadeIn: nil, fadeOut: nil, mono: true, layout: nil, gainDB: 0)
        await #expect(throws: AudioEditError.self) {
            _ = try await cache.peaks(clip: clip, range: 0..<clip.frameCount, width: 1, projection: projection) { _ in [] }
        }
    }
}
