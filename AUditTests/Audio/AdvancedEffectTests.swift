import Foundation
import Testing
@testable import AUdit

struct AdvancedEffectTests {
    @Test func frequencyBlendUsesTheInputBandAndScalesDryAudioOutsideIt() throws {
        let rate = 48_000.0
        // The 750 Hz tone is inside the analysis band and the 3 kHz tone is outside. Checking the 1.5 kHz
        // output alongside the 3 kHz dry level distinguishes spectral shifting from simple gain.
        let samples = (0..<24_000).map { frame -> Float in
            let phase = 2 * Double.pi * Double(frame) / rate
            return Float(0.2 * sin(750 * phase) + 0.4 * sin(3_000 * phase))
        }
        let source = try AudioClip(samples: [samples], sampleRate: rate)
        let wet = try CatalogEffect.frequencyBlend.render(source, values: ["from": 500, "to": 1_000, "pitch": 200,
                                                                           "dry": -100, "wet": 0, "feedback": -100, "sustain": 0])
        #expect(amplitude(wet, frequency: 1_500) > 0.06)
        #expect(amplitude(wet, frequency: 3_000) < 0.002)
        let dry = try CatalogEffect.frequencyBlend.render(source, values: ["from": 500, "to": 1_000, "wet": -100,
                                                                           "dry": -6, "fftSize": 2048, "overlap": 4])
        #expect(abs(amplitude(dry, frequency: 3_000) - amplitude(source, frequency: 3_000) * pow(10, -6.0 / 20)) < 1e-6)
    }

    @Test func frequencyBlendFeedsBackShiftedOutputOutsideTheInputBand() throws {
        let samples = (0..<24_576).map { Float(0.2 * sin(2 * .pi * Double($0) / 64)) }
        let source = try AudioClip(samples: [samples], sampleRate: 48_000)
        let settings: [String: Double] = ["from": 500, "to": 950, "pitch": 200, "dry": -100, "wet": 0, "feedback": -6, "sustain": 0]
        let output = try CatalogEffect.frequencyBlend.render(source, values: settings)
        #expect(amplitude(output, frequency: 3_000) > 0.02)
    }

    @Test func frequencyBlendSustainsTheMeasuredPitchAfterInputFallsSilent() throws {
        let rate = 48_000.0, hz = 777.0
        var samples = (0..<4096).map { Float(0.2 * sin(2 * .pi * hz * Double($0) / rate)) }
        samples.append(contentsOf: repeatElement(0, count: 16_384))
        let source = try AudioClip(samples: [samples], sampleRate: rate)
        let settings: [String: Double] = ["from": 740, "to": 820, "dry": -100, "wet": 0, "feedback": -100, "sustain": 99.5]
        let tail = try CatalogEffect.frequencyBlend.render(source, values: settings).sliced(8192..<16384)
        #expect(amplitude(tail, frequency: hz) > 4 * amplitude(tail, frequency: 750))
        #expect(amplitude(tail, frequency: hz) > 0.005)
    }

    @Test func frequencyBlendPreservesOppositeStereoPolarityAfterLeadingSilence() throws {
        let left = Array(repeating: Float.zero, count: 8192) + (0..<8192).map { Float(0.25 * sin(2 * .pi * Double($0) / 64)) }
        let source = try AudioClip(samples: [left, left.map { -$0 }], sampleRate: 48_000)
        let settings: [String: Double] = ["pitch": 200, "dry": -100, "wet": 0, "feedback": -100, "sustain": 0]
        let result = try CatalogEffect.frequencyBlend.render(source, values: settings)
        let output = result.interleaved(10_240..<14_336)
        #expect(output.map(abs).max()! > 0.05)
        #expect(stride(from: 0, to: output.count, by: 2).allSatisfy { abs(output[$0] + output[$0 + 1]) < 1e-8 })
    }

    @Test func linkedSpectralLimiterRetainsItsCeilingWhenAnotherChannelIsQuiet() async throws {
        let tone = (0..<4096).map { Float(0.4 * sin(2 * .pi * Double($0) / 64)) }
        let source = try AudioClip(samples: [tone, tone.map { $0 / 1000 }], sampleRate: 48_000)
        let preset = try #require(EffectPresetStore.factory(for: .basic(.noise))["Frequency peak limiter, -60dB"])
        let output = try await WaveEffect.noise.render(source, values: preset.merging(["noiseLinkEnabled": 1]) { _, new in new }, clipboard: nil)
        #expect(amplitude(output, frequency: 750) < 0.05)
    }

    @Test func noiseReductionCapsAttenuationAtTheChosenAmount() async throws {
        let samples = (0..<4096).map { Float(0.12 * sin(2 * .pi * Double($0) / 64)) }
        let source = try AudioClip(samples: [samples], sampleRate: 48_000)
        let settings = ["value": 400.0, "noiseMaximum": 6.0]
        let output = try await WaveEffect.noise.render(source, values: settings, clipboard: source)
        #expect(abs(amplitude(output, frequency: 750) - 0.12 * pow(10, -6.0 / 20)) < 1e-5)
    }

    @Test func linkedNoiseReductionRetainsChannelBalanceAndComplementaryAudio() async throws {
        let left = (0..<4096).map { Float(0.375 * sin(2 * .pi * Double($0) / 64)) }
        let right = left.map { -0.5 * $0 }
        let source = try AudioClip(samples: [left, right], sampleRate: 48_000)
        // Give the reference a different stereo balance from the input. Linked subtraction should preserve
        // the input's opposing-channel relationship, and adding the clean and removed outputs should
        // reconstruct each input sample.
        let reference = try AudioClip(samples: [left.map { $0 / 4 }, right.map { $0 / 2 }], sampleRate: 48_000)
        let controls: [String: Double] = ["value": 200, "noiseMaximum": 18, "noiseRecovery": 100, "noiseLinkEnabled": 1]
        let clean = try await WaveEffect.noise.render(source, values: controls, clipboard: reference).interleaved(0..<4096)
        let removed = try await WaveEffect.noise.render(source, values: controls.merging(["noiseOnly": 1]) { _, new in new },
                                                       clipboard: reference).interleaved(0..<4096)
        let input = source.interleaved(0..<4096)
        #expect(stride(from: 0, to: clean.count, by: 2).allSatisfy { abs(clean[$0] / 2 + clean[$0 + 1]) < 1e-12 })
        #expect(input.indices.allSatisfy { abs(input[$0] - clean[$0] - removed[$0]) < 1e-12 })
    }

    @Test func silentChannelDoesNotPreventLinkedNoiseReduction() async throws {
        let tone = (0..<4096).map { Float(0.125 * sin(2 * .pi * Double($0) / 64)) }
        let stereo = try AudioClip(samples: [tone, Array(repeating: 0, count: tone.count)], sampleRate: 48_000)
        let mono = try stereo.selectingChannels([0])
        let settings = ["value": 100.0, "noiseMaximum": 12.0, "noiseLinkEnabled": 1.0]
        let monoOutput = try await WaveEffect.noise.render(mono, values: settings, clipboard: mono)
        let stereoOutput = try await WaveEffect.noise.render(stereo, values: settings, clipboard: stereo)
        #expect(stereoOutput.samples(channel: 0, in: 0..<tone.count) == monoOutput.samples(channel: 0, in: 0..<tone.count))
    }

    @Test func spectralSeparationAndFrequencyFeedbackUseFrequencyContent() throws {
        let rate = 48_000.0
        let samples = (0..<48_000).map { Float(0.4 * sin(2 * .pi * 750 * Double($0) / rate)) }
        let stereo = try AudioClip(samples: [samples, samples], sampleRate: rate)
        let cut = try CatalogEffect.stereoCenter.render(stereo, values: ["from": 0, "to": rate / 2, "center": -100])
        #expect(cut.interleaved(4_000..<8_000).allSatisfy { abs($0) < 0.000_001 })
        let leftOnly = try AudioClip(samples: [samples, [Float](repeating: 0, count: samples.count)], sampleRate: rate)
        let sides = try CatalogEffect.stereoCenter.render(leftOnly, values: ["from": 0, "to": rate / 2, "center": -100])
        #expect(amplitude(sides, frequency: 750) > 0.39)
        let mono = try leftOnly.selectingChannels([0])
        let blend = try CatalogEffect.frequencyBlend.render(mono, values: ["pitch": 200, "feedback": -100, "sustain": 0,
                                                                            "from": 0, "to": rate / 2, "wet": 0, "dry": -100])
        #expect(amplitude(blend, frequency: 1_500) > 0.12)
        #expect(amplitude(blend, frequency: 750) < 0.02)
        let flat = Dictionary(uniqueKeysWithValues: CatalogEffect.spectrum.parameters.filter { $0.id.hasPrefix("band_") }.map { ($0.id, -6.0) })
        let filtered = try CatalogEffect.spectrum.render(mono, values: flat)
        #expect(abs(amplitude(filtered, frequency: 750) - 0.4 * pow(10, -6.0 / 20)) < 0.001)
    }

    @Test func variableSpeedAndPlaybackRateChangePitchAndTiming() throws {
        let rate = 48_000.0
        let samples = (0..<48_000).map { Float(0.25 * sin(2 * .pi * 375 * Double($0) / rate)) }
        var source = try AudioClip(samples: [samples], sampleRate: rate)
        source.cueFrames = [12_000]
        let fast = try CatalogEffect.doppler.render(source, values: ["start": 200, "middle": 200, "end": 200])
        #expect(fast.frameCount == 24_000)
        #expect(fast.cueFrames == [6_000])
        #expect(amplitude(fast, frequency: 750) > 0.24)
        let header = try CatalogEffect.playbackRate.render(source, values: ["rate": 96_000])
        #expect(header.frameCount == source.frameCount && header.sampleRate == 96_000)
        #expect(header.interleaved(0..<300) == source.interleaved(0..<300))
        #expect(header.cueFrames == source.cueFrames)
    }

    @Test func voiceOverUsesTheClipboardForDuckingAndMixing() throws {
        let rate = 10_000.0
        let bed = try AudioClip(samples: [[Float](repeating: 0.25, count: 10_000)], sampleRate: rate)
        var speech = [Float](repeating: 0, count: 10_000)
        for i in 4_000..<6_000 { speech[i] = 0.5 }
        let voice = try AudioClip(samples: [speech], sampleRate: rate)
        let output = try CatalogEffect.voiceOver.render(bed, values: ["duck": -20, "voice": 0, "fadeOut": 0.05,
                                                                      "fadeIn": 0.05, "hold": 0.01], clipboard: voice)
        #expect(output.frameCount == bed.frameCount)
        #expect(output.interleaved(3_000..<3_001)[0] == 0.25)
        #expect(abs(output.interleaved(5_000..<5_001)[0] - 0.525) < 1e-9)
        #expect(output.interleaved(7_000..<7_001)[0] == 0.25)
    }

    @Test func routeMatrixAndBandCompressorActIndependently() throws {
        let multi = try AudioClip(samples: [[0.1, 0.2], [0.3, 0.4], [0.5, 0.6]], sampleRate: 48_000)
        let mixed = try CatalogEffect.multichannel.render(multi, values: ["mix_2_2": 0, "mix_2_0": 100])
        #expect(mixed.samples(channel: 2, in: 0..<2) == multi.samples(channel: 0, in: 0..<2))
        #expect(mixed.samples(channel: 1, in: 0..<2) == multi.samples(channel: 1, in: 0..<2))
        let rate = 48_000.0
        let samples = (0..<48_000).map { index -> Float in
            let angle = 2 * .pi * Double(index) / rate
            return Float(0.6 * sin(angle * 80) + 0.10 * sin(angle * 10_000))
        }
        let source = try AudioClip(samples: [samples], sampleRate: rate)
        let processed = try CatalogEffect.multiband.render(source, values: ["lowThreshold": -24, "lowRatio": 16,
                                                                            "midRatio": 1, "highRatio": 1,
                                                                            "attack": 1, "release": 30])
        #expect(amplitude(processed, frequency: 80) < 0.17)
        #expect(amplitude(processed, frequency: 10_000) > 0.085)
    }

    @Test func peakModesAndNoiseResidualRetainChannelsAndEndpoints() throws {
        let stereo = try AudioClip(samples: [[0, -0.5, 0.25], [0.25, -0.125, 0]], sampleRate: 48_000)
        let linked = try AudioEffects.normalize(stereo, peakDB: 0)
        let independent = try AudioEffects.normalize(stereo, peakDB: 0, independentChannels: true)
        #expect(linked.samples(channel: 0, in: 0..<3) == [0, -1, 0.5])
        #expect(linked.samples(channel: 1, in: 0..<3) == [0.5, -0.25, 0])
        #expect(independent.samples(channel: 1, in: 0..<3) == [1, -0.5, 0])

        let length = 937
        let source = try AudioClip(samples: [(0..<length).map { Float(0.24 * cos(Double($0) * 0.11)) }], sampleRate: 48_000)
        let profile = source.sliced(0..<137)
        let original = source.interleaved(0..<length)
        for size in [256, 1_024] {
            for overlap in [2, 4, 8] {
                let clean = try AudioEffects.reduceNoise(source, using: profile, strength: 0.8, fftSize: size, overlap: overlap)
                let residual = try AudioEffects.reduceNoise(source, using: profile, strength: 0.8, fftSize: size, overlap: overlap, noiseOnly: true)
                let cleanPCM = clean.interleaved(0..<length)
                let removedPCM = residual.interleaved(0..<length)
                #expect(cleanPCM.count == length && removedPCM.count == length)
                #expect(removedPCM.contains { abs($0) > 0.005 })
                let error = original.indices.map { abs(cleanPCM[$0] + removedPCM[$0] - original[$0]) }.max()!
                #expect(error < 1e-11)
            }
        }
    }

    private func amplitude(_ clip: AudioClip, frequency: Double) -> Double {
        let range = (clip.frameCount / 4)..<(clip.frameCount * 3 / 4)
        let samples = clip.samples(channel: 0, in: range)
        var real = 0.0, imaginary = 0.0
        for (i, sample) in samples.enumerated() {
            let phase = 2 * Double.pi * frequency * Double(i) / clip.sampleRate
            real += Double(sample) * cos(phase)
            imaginary += Double(sample) * sin(phase)
        }
        return 2 * hypot(real, imaginary) / Double(samples.count)
    }
}
