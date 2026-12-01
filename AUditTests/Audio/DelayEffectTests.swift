import Testing
@testable import AUdit

struct DelayEffectTests {
    @Test func dottedEighthEchoUsesTempoAndCanMuteTheSource() async throws {
        var input = try AudioClip(samples: [[1]], sampleRate: 8_000)
        input.cueFrames = [0, 1]
        input.sourceFormat = AudioClip.SourceFormat(fileExtension: "wav", formatID: 0, bits: 24,
                                                   floatingPoint: false, metadata: ["Title": "Echo"], channelLayout: nil)
        let output = try await WaveEffect.echo.render(input, values: [
            "echoTiming": 1, "echoTempo": 120, "echoNote": 4, "feedback": 0,
            "wet": 50, "sourceLevel": 0, "tail": 1
        ], clipboard: nil)
        // At 120 beats per minute a dotted eighth is 375 ms, or 3,000 frames at 8 kHz. With the source muted,
        // the only nonzero frame should be the delayed return.
        #expect(output.frameCount == 3_001)
        #expect(output.cueFrames == input.cueFrames)
        #expect(output.sourceFormat == input.sourceFormat)
        #expect(output.interleaved(0..<3_000).allSatisfy { $0 == 0 })
        #expect(output.interleaved(3_000..<3_001) == [0.5])
    }

    @Test func successiveEchoTapsCrossOutputBlockBoundaries() async throws {
        let input = try AudioClip(samples: [[1, 0.5]], sampleRate: 8_192)
        let output = try await WaveEffect.echo.render(input, values: [
            "echoSeries": 1, "value": 1_000, "feedback": 0, "wet": 50, "echoCount": 3, "tail": 1
        ], clipboard: nil)
        #expect(output.frameCount == 24_578)
        #expect(output.interleaved(8_191..<8_195) == [0, 0.5, 0.25, 0])
        #expect(output.interleaved(16_383..<16_387) == [0, 0.25, 0.125, 0])
        #expect(output.interleaved(24_575..<24_578) == [0, 0.125, 0.0625])
    }

    @Test func aMutedReturnStillRespectsTheSourceLevel() async throws {
        let input = try AudioClip(samples: [[1, 0.5]], sampleRate: 8_000)
        for (effect, wet) in [(WaveEffect.echo, "wet"), (.reverb, "value")] {
            let output = try await effect.render(input, values: [wet: 0, "sourceLevel": 50, "tail": 1], clipboard: nil)
            #expect(output.frameCount == 2)
            #expect(output.interleaved(0..<2) == [0.5, 0.25])
        }
    }

    @Test func reverbPreDelayShiftsOnlyReflections() async throws {
        let count = 2_048, preDelay = 160
        let input = try AudioClip(samples: [[1] + [Float](repeating: 0, count: count - 1)], sampleRate: 8_000)
        let immediate = try await WaveEffect.reverb.render(input, values: ["sourceLevel": 0], clipboard: nil)
        let delayed = try await WaveEffect.reverb.render(input, values: ["preDelay": 20], clipboard: nil)
        #expect(delayed.frameCount == count)
        #expect(delayed.interleaved(0..<1) == [1])
        #expect(delayed.interleaved(1..<preDelay).allSatisfy { $0 == 0 })
        #expect(immediate.interleaved(0..<(count - preDelay)) == delayed.interleaved(preDelay..<count))
    }

    @Test func reverbTailRetainsDecayFromAnImpulseShorterThanOneReflection() async throws {
        var input = try AudioClip(samples: [[1]], sampleRate: 8_000)
        input.cueFrames = [0, 1]
        let output = try await WaveEffect.reverb.render(input, values: ["decay": 0.5, "tail": 1], clipboard: nil)
        #expect(output.frameCount > 4_001)
        #expect(output.cueFrames == input.cueFrames)
        let decay = output.interleaved(400..<4_000)
        #expect(decay.filter { abs($0) > 1e-8 }.count > decay.count / 2)
        #expect(output.interleaved((output.frameCount - 1)..<output.frameCount) == [0])
    }

    @Test func reverbStereoWidthChangesTheWetImage() async throws {
        let input = try AudioClip(samples: [[1], [0]], sampleRate: 8_000)
        let mono = try await WaveEffect.reverb.render(input, values: ["stereoWidth": 0, "tail": 1], clipboard: nil)
        let wide = try await WaveEffect.reverb.render(input, values: ["stereoWidth": 100, "tail": 1], clipboard: nil)
        let reflection = 1..<wide.frameCount
        #expect(mono.interleaved(0..<1) == [1, 0])
        #expect(mono.samples(channel: 0, in: reflection) == mono.samples(channel: 1, in: reflection))
        #expect(wide.samples(channel: 0, in: reflection) != wide.samples(channel: 1, in: reflection))
    }

    @Test func reverbDampingReducesHighFrequencyEnergyInTheDecay() async throws {
        let input = try AudioClip(samples: [[1]], sampleRate: 48_000)
        let damped = try await WaveEffect.reverb.render(input, values: ["damping": 500, "tail": 1], clipboard: nil)
        let bright = try await WaveEffect.reverb.render(input, values: ["damping": 20_000, "tail": 1], clipboard: nil)
        func brightness(_ clip: AudioClip) -> Double {
            let late = clip.interleaved(4_800..<14_400)
            let energy = late.reduce(0) { $0 + $1 * $1 }
            let changeEnergy = zip(late, late.dropFirst()).reduce(0.0) { sum, pair in
                let change = pair.0 - pair.1
                return sum + change * change
            }
            return changeEnergy / energy
        }
        #expect(brightness(damped) < brightness(bright) / 10)
    }

    @Test func multichannelReverbKeepsOtherChannelsSilent() async throws {
        let input = try AudioClip(samples: [[0], [1], [0]], sampleRate: 8_000)
        let output = try await WaveEffect.reverb.render(input, values: ["tail": 1], clipboard: nil)
        let reflection = 1..<output.frameCount
        #expect(output.samples(channel: 1, in: reflection).contains { $0 != 0 })
        #expect(output.samples(channel: 0, in: reflection).allSatisfy { $0 == 0 })
        #expect(output.samples(channel: 2, in: reflection).allSatisfy { $0 == 0 })
    }

    @Test func echoAndReverbShowOnlyControlsThatApplyToTheTarget() {
        let echo = EffectDefinition.basic(.echo)
        let fixed = echo.visibleParameters(for: 1, values: [:]).map(\.id)
        let tempo = echo.visibleParameters(for: 2, values: ["echoTiming": 1]).map(\.id)
        #expect(fixed.contains("value"))
        #expect(!fixed.contains("echoTempo") && !fixed.contains("echoNote") && !fixed.contains("pingPong"))
        #expect(!tempo.contains("value"))
        #expect(tempo.contains("echoTempo") && tempo.contains("echoNote") && tempo.contains("pingPong"))
        let reverb = EffectDefinition.basic(.reverb)
        #expect(!reverb.visibleParameters(for: 3, values: [:]).contains { $0.id == "stereoWidth" })
        #expect(reverb.visibleParameters(for: 2, values: [:]).contains { $0.id == "stereoWidth" })
    }
}
