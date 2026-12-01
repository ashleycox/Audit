import Foundation
import Testing
@testable import AUdit

struct DynamicsEffectTests {
    @Test func softKneeStartsCompressingBelowThreshold() async throws {
        let clip = try AudioClip(samples: [[Float](repeating: 0.25, count: 32)], sampleRate: 1000)
        let hard = try await WaveEffect.compressor.render(clip, values: ["value": -12], clipboard: nil)
        let soft = try await WaveEffect.compressor.render(clip, values: ["value": -12, "knee": 12], clipboard: nil)
        #expect(hard.interleaved(31..<32) == [0.25])
        #expect(soft.interleaved(31..<32)[0] < 0.23)
    }

    @Test func rmsDetectorSmoothsPowerBeforeComputingGain() async throws {
        let clip = try AudioClip(samples: [[0.5]], sampleRate: 1000)
        let settings = ["value": -9.0, "attack": 1, "ratio": 4]
        let peak = try await WaveEffect.compressor.render(clip, values: settings, clipboard: nil)
        let rms = try await WaveEffect.compressor.render(clip, values: settings.merging(["detector": 1]) { _, rms in rms }, clipboard: nil)
        // A one-sample fixture gives a closed-form RMS level after smoothing power. This distinguishes the
        // RMS detector from a peak detector that smooths amplitudes.
        let rmsLevel = 10 * log10((1 - exp(-1.0)) * 0.25)
        let expected = 0.5 * pow(10, -0.75 * (rmsLevel + 9) / 20)
        #expect(peak.interleaved(0..<1) == [0.5])
        #expect(abs(rms.interleaved(0..<1)[0] - expected) < 1e-12)
    }

    @Test func processedMixBlendsCompressorOutputWithOriginal() async throws {
        let clip = try AudioClip(samples: [[1.0, 0.125, 0.75]], sampleRate: 1000)
        let wet = try await WaveEffect.compressor.render(clip, values: ["attack": 0.1, "gain": 6], clipboard: nil)
        let result = try await WaveEffect.compressor.render(clip, values: ["attack": 0.1, "gain": 6, "dynamicsMix": 25], clipboard: nil)
        let expected = zip(clip.interleaved(0..<3), wet.interleaved(0..<3)).map { 0.75 * $0 + 0.25 * $1 }
        #expect(zip(result.interleaved(0..<3), expected).allSatisfy { abs($0 - $1) < 1e-12 })
    }

    @Test func compressorCanLeaveQuietChannelUncompressed() async throws {
        let clip = try AudioClip(samples: [[1], [0.0625]], sampleRate: 1000)
        let linked = try await WaveEffect.compressor.render(clip, values: ["attack": 0.1], clipboard: nil)
        let independent = try await WaveEffect.compressor.render(clip, values: ["attack": 0.1, "independent": 1], clipboard: nil)
        #expect(linked.interleaved(0..<1)[1] < 0.04)
        #expect(independent.interleaved(0..<1)[1] == 0.0625)
    }

    @Test func hardLimitPresetPreservesSampleCeilingAndLinkedBalance() throws {
        let clip = try AudioClip(samples: [[0.25, 1, -0.75, 0.25], [0.125, 0.125, 0.125, 0.125]], sampleRate: 1000)
        let preset = try #require(EffectPresetStore.factory(for: .catalog(.compression))["Hard limit at -6dB"])
        let result = try CatalogEffect.compression.render(clip, values: preset)
        let ceiling = pow(10, -6.0 / 20)
        #expect(result.frameCount == clip.frameCount)
        #expect(result.interleaved(0..<1) == clip.interleaved(0..<1))
        #expect(abs(result.interleaved(1..<2)[0] - ceiling) < 1e-12)
        #expect(abs(result.interleaved(1..<2)[1] - ceiling * 0.125) < 1e-12)
        #expect(abs(result.interleaved(2..<3)[0] + ceiling) < 1e-12)
        #expect(result.interleaved(3..<4) == clip.interleaved(3..<4))
    }

    @Test func limiterReleaseControlsRecoveryAfterPeak() throws {
        let clip = try AudioClip(samples: [[1, 0.25]], sampleRate: 1000)
        let result = try CatalogEffect.compression.render(clip, values: ["compressMode": 3, "threshold": -6, "release": 100])
        let ceiling = pow(10, -6.0 / 20)
        let expected = 0.25 * (1 - exp(-0.01) * (1 - ceiling))
        #expect(abs(result.interleaved(1..<2)[0] - expected) < 1e-12)
    }

    @Test func twoToOnePresetsHalveDecibelsAboveThreshold() throws {
        let sample = Float(pow(10, -4.0 / 20))
        let clip = try AudioClip(samples: [[Float](repeating: sample, count: 2000)], sampleRate: 1000)
        let presets = EffectPresetStore.factory(for: .catalog(.compression))
        for name in ["2:1, hard", "2:1, soft"] {
            let preset = try #require(presets[name])
            let result = try CatalogEffect.compression.render(clip, values: preset)
            let outputDB = 20 * log10(result.interleaved(1999..<2000)[0])
            #expect(abs(outputDB + 8) < 1e-6)
        }
    }

    @Test func zeroAnticipatoryAttackLeavesSampleBeforeThresholdCrossingUnchanged() throws {
        let clip = try AudioClip(samples: [[0.25, 1]], sampleRate: 1000)
        let result = try CatalogEffect.compression.render(clip, values: ["compressMode": 1, "threshold": -6,
                                                                        "multiplier": -20, "attack": 0, "anticipate": 1])
        #expect(result.interleaved(0..<1) == [0.25])
        #expect(abs(result.interleaved(1..<2)[0] - 0.1) < 1e-12)
    }

    @Test func gateHysteresisKeepsQualifiedSoundOpenBelowOpeningThreshold() async throws {
        let clip = try AudioClip(samples: [[0.375, 0.1875, 0.375, 0.375, 0.1875, 0.0625, 0.1875]], sampleRate: 1000)
        let result = try await WaveEffect.gate.render(clip, values: ["value": -12, "hysteresis": 6,
                                                                      "attack": 1, "release": 1, "ignoreMS": 2], clipboard: nil)
        #expect(result.interleaved(0..<7) == [0, 0, 0.375, 0.375, 0.1875, 0, 0])
    }

    @Test func gateQualifiesSoundAcrossProcessingBlockBoundary() async throws {
        var samples = [Float](repeating: 0.0625, count: 8198)
        samples.replaceSubrange(8189..<8195, with: [Float](repeating: 0.5, count: 6))
        let clip = try AudioClip(samples: [samples], sampleRate: 1000)
        let result = try await WaveEffect.gate.render(clip, values: ["value": -12, "attack": 1, "release": 1, "ignoreMS": 6], clipboard: nil)
        #expect(result.interleaved(8188..<8196) == [0, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0])
    }

    @Test func multibandBlendKeepsOriginalAndProcessedBandsPhaseAligned() throws {
        let rate = 48_000.0
        let samples = (0..<9600).map { Float(0.25 * sin(2 * Double.pi * Double($0) / 48)) }
        let clip = try AudioClip(samples: [samples], sampleRate: rate)
        let settings = ["activeBands": 4.0, "low": 250, "high": 1000, "upperSplit": 3000,
                        "lowRatio": 1, "midRatio": 1, "highRatio": 1, "upperRatio": 1,
                        "lowGain": 6.020599913279624, "midGain": 6.020599913279624,
                        "highGain": 6.020599913279624, "upperGain": 6.020599913279624]
        let wet = try CatalogEffect.multiband.render(clip, values: settings).interleaved(4800..<9600)
        let mixed = try CatalogEffect.multiband.render(clip, values: settings.merging(["dynamicsMix": 50]) { _, mix in mix })
            .interleaved(4800..<9600)
        #expect(abs(sqrt(mixed.reduce(0.0) { $0 + $1 * $1 } / Double(mixed.count)) - 0.375 / sqrt(2)) < 1e-7)
        #expect(zip(mixed, wet).allSatisfy { abs($0 - 0.75 * $1) < 1e-12 })
    }

    @Test func quietVocalsPresetRaisesQuietMidBand() throws {
        let samples = (0..<9600).map { Float(0.01 * sin(2 * Double.pi * Double($0) / 48)) }
        let clip = try AudioClip(samples: [samples], sampleRate: 48_000)
        let preset = try #require(EffectPresetStore.factory(for: .catalog(.multiband))["Raise quiet vocals"])
        let result = try CatalogEffect.multiband.render(clip, values: preset)
        #expect(result.interleaved(4800..<9600).map(abs).max()! > 0.014)
    }
}
