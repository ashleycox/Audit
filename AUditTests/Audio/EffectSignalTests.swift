import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct EffectSignalTests {
    @Test func centreReductionAcceptsABandEndingAboveNyquist() async throws {
        let rate = 8_000.0
        let tone = (0..<4096).map { Float(0.5 * sin(2 * .pi * Double($0) / 8)) }
        let input = try AudioClip(samples: [tone, tone], sampleRate: rate)
        let result = try await WaveEffect.reduceVocals.render(input, values: ["restoreStereo": 1], clipboard: nil)
        // Measure inside the steady tone to avoid filter startup. Equal left and right samples should mostly
        // cancel even when the requested band exceeds this fixture's Nyquist limit.
        let output = result.interleaved(1024..<3072)
        #expect(output.map(abs).max()! < 0.025)
        #expect(result.frameCount == input.frameCount)
    }

    struct LoudnessReference {
        let rate: Int
        let levels: [Double]
        let ranges: [Double]
    }

    // The prior scalar shelf and high-pass recurrence measured these exact input samples.
    // Entries follow combined, right, left. The extra 123 frames form an incomplete final hop.
    @Test(arguments: [
        LoudnessReference(rate: 8_000, levels: [-16.993915872879, -19.590242969414, -18.373962783844],
                          ranges: [1.269859302079, 6.630355945265, 6.610151574185]),
        LoudnessReference(rate: 44_100, levels: [-15.262985326163, -17.745171170996, -16.731328332904],
                          ranges: [1.166550629690, 6.634104953683, 6.634753066373]),
        LoudnessReference(rate: 96_000, levels: [-14.103073016136, -16.380377729174, -15.740788607835],
                          ranges: [0.998243692000, 6.633792349455, 6.635046487307])
    ])
    func kWeightingMatchesScalarLoudnessAcrossBlockBoundaries(_ reference: LoudnessReference) throws {
        let gains = [0.0, 1.0 / 4096, 0.5, 0.125, 0.03125, 1, 0.015625, 0.5]
        let frames = reference.rate * gains.count + 123
        var values = [Double]()
        values.reserveCapacity(frames * 2)
        for i in 0..<frames {
            let segment = min(gains.count - 1, i / reference.rate)
            values.append(Double(i % 97 - 48) / 128 * gains[segment])
            values.append(Double(i % 37 - 18) / 64 * gains[gains.count - 1 - segment])
        }
        let clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: frames, rate: Double(reference.rate), channels: 2)
        let measured = try LevelAnalysis.readings(clip, channels: [1, 0], loudness: true, includeRange: true)
        let readings = [measured.combined] + measured.channels
        #expect(readings.map(\.peak) == [0.375, 0.28125, 0.375])
        for index in readings.indices {
            let level = try #require(readings[index].level)
            let range = try #require(readings[index].range)
            #expect(abs(level - reference.levels[index]) < 1e-9)
            #expect(abs(range - reference.ranges[index]) < 1e-9)
        }
    }

    @Test func surroundLoudnessKeepsIndependentChannelHistoriesAndTheLFEWeight() throws {
        let tone = (0..<12_801).map { Float(($0 % 31) - 15) / 32 }
        let gains = [0.125, 0.25, 0.5, 1.0, 0.25, 0.5]
        let channels = gains.map { gain in tone.map { $0 * Float(gain) } }
        let clip = try AudioClip(samples: channels, sampleRate: 8000)
        let measured = try LevelAnalysis.readings(clip, channels: Array(0..<6), loudness: true, includeRange: false)
        let mono = try AudioClip(samples: [tone], sampleRate: 8000)
        let reference = try #require(LevelAnalysis.measure(mono, loudness: true).level)
        let weights = [1.0, 1, 1, 0, 1.41, 1.41]
        let weightedPower = gains.indices.reduce(0.0) { $0 + weights[$1] * gains[$1] * gains[$1] }
        #expect(abs(try #require(measured.combined.level) - reference - 10 * log10(weightedPower)) < 1e-9)
        for index in gains.indices {
            let level = try #require(measured.channels[index].level)
            #expect(abs(level - reference - 20 * log10(gains[index])) < 1e-9)
        }
    }

    @Test func volumeTargetsAndEQHaveTheExpectedResponse() throws {
        let rate = 48_000.0
        let tone = (0..<48_000).map { Float(0.1 * sin(2 * .pi * 1_000 * Double($0) / rate)) }
        let source = try AudioClip(samples: [tone], sampleRate: rate)
        let loudness = try #require(LevelAnalysis.measure(source, loudness: true).level)
        #expect(abs(loudness + 23) < 0.06)
        let matched = try CatalogEffect.loudness.render(source, values: ["target": -18])
        #expect(abs(try #require(LevelAnalysis.measure(matched, loudness: true).level) + 18) < 0.01)
        let rms = try CatalogEffect.matchVolume.render(source, values: ["target": -24])
        #expect(abs(try #require(LevelAnalysis.measure(rms, loudness: false).level) + 24) < 0.01)
        let boosted = try CatalogEffect.parametric.render(source, values: ["frequency": 1_000, "gain": 6])
        let peak = boosted.interleaved(20_000..<30_000).map(abs).max()!
        #expect(abs(peak - 0.1 * pow(10, 0.3)) < 0.000_1)
        let stopped = try CatalogEffect.bandstop.render(source, values: ["frequency": 1_000])
        #expect(stopped.interleaved(20_000..<30_000).map(abs).max()! < 0.000_01)
    }

    @Test(arguments: [CatalogEffect.bandpass, .bandstop], [1, 6])
    func bandEdgesStayAtHalfPowerNearNyquist(_ effect: CatalogEffect, stages: Int) throws {
        let source = try filterTones([13_000, 21_000])
        let output = try effect.render(source, values: ["rangeMode": 1, "fromHz": 13_000, "toHz": 21_000,
                                                        "sections": Double(stages)])
        for gain in filterGains(of: output, relativeTo: source) {
            #expect(abs(gain - 1 / sqrt(2)) < 0.000_1)
        }
    }

    @Test(arguments: [WaveEffect.lowpass, .highpass], [1, 4, 20])
    func basicCutoffStaysAtHalfPowerWhenTheSlopeChanges(_ effect: WaveEffect, poles: Int) async throws {
        let source = try filterTones([18_000])
        let output = try await effect.render(source, values: ["value": 18_000, "poles": Double(poles)], clipboard: nil)
        let gain = try #require(filterGains(of: output, relativeTo: source).first)
        #expect(abs(gain - 1 / sqrt(2)) < 0.000_1)
    }

    @Test func sweptBandKeepsItsHistoryAndMovesToTheFinalEdges() throws {
        let source = try filterTones([1_000], frames: 48_000)
        let settings = ["rangeMode": 1.0, "fromHz": 700, "toHz": 1_400, "sweep": 1,
                        "endFromHz": 5_000, "endToHz": 10_000, "sections": 4]
        let output = try CatalogEffect.bandpass.render(source, values: settings)
        let start = try #require(filterGains(of: output, relativeTo: source, frames: 1_200..<2_400).first)
        let end = try #require(filterGains(of: output, relativeTo: source).first)
        #expect(start > 0.9)
        #expect(end < 0.01)
    }

    @Test func parametricNotchAndShelfApplyTogetherWithOutputGain() throws {
        let source = try filterTones([1_000, 12_000])
        let output = try CatalogEffect.parametric.render(source, values: ["bandCount": 2, "master": -3,
            "filterShape": Double(ParametricFilterShape.notch.rawValue), "frequency": 1000, "q": 4,
            "eq.1.filterShape": Double(ParametricFilterShape.highShelf.rawValue), "eq.1.frequency": 1500,
            "eq.1.gain": 6])
        // The lower tone sits at the notch, while the higher one sees a six-decibel shelf and a three-decibel
        // master reduction. Both bands must be measured to prove their gains compose.
        let gains = filterGains(of: output, relativeTo: source)
        #expect(gains[0] < 0.000_01)
        #expect(abs(20 * log10(gains[1]) - 3) < 0.01)
    }

    @Test func parametricNotchUsesEnteredBandwidthInHertzNearNyquist() throws {
        let lower = 12_000.0, upper = 17_000.0, rate = 48_000.0
        let centre = rate / .pi * atan(sqrt(tan(.pi * lower / rate) * tan(.pi * upper / rate)))
        let filter = CatalogEffect.parametric
        let source = try filterTones([lower, upper])
        let values = ["filterShape": Double(ParametricFilterShape.notch.rawValue), "widthUnits": 1,
                      "frequency": centre, "width": upper - lower]
        let output = try filter.render(source, values: values)
        for gain in filterGains(of: output, relativeTo: source) {
            #expect(abs(gain - 1 / sqrt(2)) < 0.000_1)
        }
    }

    @Test func parametricControlsFollowEachBandsFilterType() {
        let effect = EffectDefinition.catalog(.parametric)
        let values = ["bandCount": 2.0, "widthUnits": 1, "filterShape": Double(ParametricFilterShape.lowShelf.rawValue),
                      "eq.1.filterShape": Double(ParametricFilterShape.highCut.rawValue)]
        let parameters = Set(effect.visibleParameters(for: 2, values: values).map(\.id))
        #expect(parameters.contains("shelfSlope"))
        #expect(parameters.contains("gain"))
        #expect(!parameters.contains("q"))
        #expect(!parameters.contains("width"))
        #expect(parameters.contains("eq.1.q"))
        #expect(!parameters.contains("eq.1.gain"))
    }

    private func filterTones(_ frequencies: [Double], frames: Int = 12_000) throws -> AudioClip {
        let rate = 48_000.0
        let tones = frequencies.map { frequency in
            (0..<frames).map { Float(0.2 * sin(2 * .pi * frequency * Double($0) / rate)) }
        }
        return try AudioClip(samples: tones, sampleRate: rate)
    }

    private func filterGains(of wet: AudioClip, relativeTo dry: AudioClip, frames: Range<Int>? = nil) -> [Double] {
        let interval = frames ?? (dry.frameCount - 2_400)..<dry.frameCount
        return (0..<dry.channelCount).map { channel in
            let input = dry.samples(channel: channel, in: interval)
            let output = wet.samples(channel: channel, in: interval)
            let inputPower = input.reduce(0.0) { $0 + Double($1) * Double($1) }
            let outputPower = output.reduce(0.0) { $0 + Double($1) * Double($1) }
            return sqrt(outputPower / inputPower)
        }
    }

    @Test func pitchTempoAndRateAreIndependent() throws {
        let rate = 48_000.0
        let samples = (0..<48_000).map { Float(0.2 * sin(2 * .pi * 440 * Double($0) / rate)) }
        let source = try AudioClip(samples: [samples], sampleRate: rate)
        let octave = try CatalogEffect.pitch.render(source, values: ["semitones": 12])
        let fast = try CatalogEffect.time.render(source, values: ["speed": 200])
        let resampled = try CatalogEffect.resample.render(source, values: ["rate": 24_000])
        #expect(octave.frameCount == source.frameCount)
        #expect(fast.frameCount == source.frameCount / 2)
        #expect(resampled.frameCount == source.frameCount / 2)
        func estimateFrequency(_ clip: AudioClip) -> Double {
            let interval = (clip.frameCount / 4)..<(clip.frameCount * 3 / 4)
            let values = clip.interleaved(interval)
            let crossings = zip(values, values.dropFirst()).count { $0.0 <= 0 && $0.1 > 0 }
            return Double(crossings) * clip.sampleRate / Double(interval.count)
        }
        #expect(abs(estimateFrequency(octave) - 880) <= 5)
        #expect(abs(estimateFrequency(fast) - 440) <= 5)
        #expect(abs(estimateFrequency(resampled) - 440) <= 5)
    }

    @Test func restorationAndChannelRoutingPreserveOtherSamples() throws {
        var left = [Float](repeating: 0, count: 20_000)
        var right = left
        for i in 1_000..<3_000 { left[i] = 0.25 }
        right[14_000] = -0.5
        let source = try AudioClip(samples: [left, right], sampleRate: 10_000)
        let trimmed = try CatalogEffect.trimSilence.render(source, values: ["threshold": -60, "keep": 0])
        #expect(trimmed.frameCount == 13_001)
        #expect(trimmed.samples(channel: 0, in: 0..<1) == [0.25])
        #expect(trimmed.samples(channel: 1, in: 13_000..<13_001) == [-0.5])
        let clean = try CatalogEffect.popClick.render(source, values: [:])
        #expect(clean.samples(channel: 1, in: 13_999..<14_002) == [0, 0, 0])
        #expect(clean.samples(channel: 0, in: 0..<source.frameCount) == left)
        let swapped = try CatalogEffect.channelMixer.render(source, values: ["ll": 0, "rr": 0, "rl": 100, "lr": 100])
        #expect(swapped.samples(channel: 0, in: 0..<source.frameCount) == right)
        let replaced = try source.replacingChannels([1], with: source.selectingChannels([0]))
        #expect(replaced.samples(channel: 0, in: 0..<source.frameCount) == left)
        #expect(replaced.samples(channel: 1, in: 0..<source.frameCount) == left)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 10_000, channels: 2))
        let solo = try #require(AudioTransport.buffer(clip: source, range: 13_999..<14_002, reverse: false,
                                                     format: format, selectedChannels: IndexSet(integer: 0)))
        #expect(Array(UnsafeBufferPointer(start: solo.floatChannelData![1], count: 3)) == [0, 0, 0])
    }

    @Test func crossfadeHasExactEndpointsAndLength() throws {
        let left = try AudioClip(samples: [[0, 1, 1, 1]], sampleRate: 48_000)
        let right = try AudioClip(samples: [[-1, -1, -1, 0]], sampleRate: 48_000)
        let joined = try AudioEffects.crossfade(left, with: right, frames: 3, equalPower: false)
        #expect(joined.samples(channel: 0, in: 0..<joined.frameCount) == [0, 1, 0, -1, 0])
        let plain = try AudioEffects.crossfade(left, with: right, frames: 0)
        #expect(plain.frameCount == 8)
        #expect(throws: AudioEditError.self) { try AudioEffects.crossfade(left, with: right, frames: 5) }
    }
}
