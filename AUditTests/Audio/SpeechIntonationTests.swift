import AVFAudio
import Testing
@testable import AUdit

struct SpeechIntonationTests {
    @Test func naturalRetainsTheOriginalSamplesAndIdentity() throws {
        let clip = try AudioClip(samples: [[0.1, 0.2, -0.1]], sampleRate: 24_000)
        #expect(try SpeechIntonation.natural.apply(to: clip).sampleIdentity == clip.sampleIdentity)
    }

    @Test(arguments: [SpeechIntonation.rising, .falling])
    func eachPhraseBendsInTheChosenDirectionAndKeepsItsTiming(contour: SpeechIntonation) throws {
        let rate = 24_000.0, length = 18_000, pause = 6_000
        // Generate both channels from steady tones with a shared silent pause. This provides known
        // frequencies for comparing the contours and an exact original frame for the cue.
        let frequencies = [300.0, 400.0]
        let channels = frequencies.map { frequency in
            let tone = (0..<length).map { Float(0.4 * sin(2 * Double.pi * Double($0) * frequency / rate)) }
            return tone + Array(repeating: 0, count: pause) + tone
        }
        var clip = try AudioClip(samples: channels, sampleRate: rate)
        clip.cuePoints = [.init(frame: length, name: "Pause")]
        let output = try contour.apply(to: clip)
        #expect(output.frameCount == clip.frameCount && output.channelCount == 2 && output.sampleRate == rate)
        #expect(output.cuePoints == clip.cuePoints)
        #expect(output.interleaved(length..<(length + pause)) == clip.interleaved(length..<(length + pause)))
        for start in [0, length + pause] {
            #expect(output.interleaved(start..<(start + 11_000)) == clip.interleaved(start..<(start + 11_000)))
            for channel in frequencies.indices {
                // Measure separate early and late windows of the bend by interpolating zero crossings.
                let early = frequency(output.samples(channel: channel, in: (start + length - 4_800)..<(start + length - 3_900)), rate: rate)
                let late = frequency(output.samples(channel: channel, in: (start + length - 1_440)..<(start + length - 480)), rate: rate)
                let sign = contour == .rising ? 1.0 : -1.0
                let earlyShift = sign * 12 * log2(early / frequencies[channel])
                let lateShift = sign * 12 * log2(late / frequencies[channel])
                #expect(earlyShift > -0.4 && earlyShift < 2.0)
                #expect(lateShift > max(1.8, earlyShift + 0.8) && lateShift < 3.8)
            }
        }
    }

    @Test func aVoiceInOneSurroundChannelLeavesOtherChannelsSilent() throws {
        let rate = 24_000.0
        let voice = (0..<12_000).map { Float(sin(2 * Double.pi * Double($0) * 300 / rate)) }
        let quiet = Array(repeating: Float(0), count: voice.count)
        let clip = try AudioClip(samples: [quiet, quiet, voice, quiet], sampleRate: rate)
        let result = try SpeechIntonation.rising.apply(to: clip)
        for channel in [0, 1, 3] {
            #expect(result.samples(channel: channel, in: 0..<result.frameCount).allSatisfy { $0 == 0 })
        }
        #expect(frequency(result.samples(channel: 2, in: 10_500..<11_500), rate: rate) > 325)
    }

    @Test func aBriefWordGapInsideTheContourKeepsItsExactSamples() throws {
        let rate = 24_000.0
        let samples = (0..<12_000).map { frame in
            (8_000..<9_000).contains(frame) ? Float(0) : Float(sin(2 * Double.pi * Double(frame) * 300 / rate))
        }
        let source = try AudioClip(samples: [samples], sampleRate: rate)
        let result = try SpeechIntonation.rising.apply(to: source)
        #expect(result.interleaved(8_000..<9_000) == source.interleaved(8_000..<9_000))
        #expect(result.interleaved(10_000..<11_500) != source.interleaved(10_000..<11_500))
    }

    private func frequency(_ samples: [Float], rate: Double) -> Double {
        var crossings: [Double] = []
        for index in samples.indices.dropFirst() where samples[index - 1] <= 0 && samples[index] > 0 {
            let fraction = Double(-samples[index - 1]) / Double(samples[index] - samples[index - 1])
            crossings.append(Double(index - 1) + fraction)
        }
        guard let first = crossings.first, let last = crossings.last, last > first else { return .nan }
        return rate * Double(crossings.count - 1) / (last - first)
    }

    @Test func silentAudioAndVeryShortSoundsKeepTheirSamples() throws {
        let quiet = try AudioClip.silence(frames: 8_000, sampleRate: 16_000, channels: 4)
        #expect(try SpeechIntonation.rising.apply(to: quiet).sampleIdentity == quiet.sampleIdentity)
        let click = try AudioClip(samples: [[0.5, 0.25]], sampleRate: 16_000)
        #expect(try SpeechIntonation.falling.apply(to: click).sampleIdentity == click.sampleIdentity)
    }

    @Test func cancellationInterruptsContourProcessing() async throws {
        let clip = try AudioClip.silence(frames: 8_000, sampleRate: 16_000, channels: 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpeechIntonation.rising.apply(to: clip)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(.enabled(if: AVSpeechSynthesisVoice(language: "en-US") != nil))
    func shapedSystemSpeechContainsHigherAndLowerVoicedEndings() async throws {
        let voice = try #require(AVSpeechSynthesisVoice(language: "en-US"))
        let original = try await SpeechAudio.synthesize("Mama. Mama.", voiceID: voice.identifier, rate: 0.42)
        let rising = try SpeechIntonation.rising.apply(to: original)
        let falling = try SpeechIntonation.falling.apply(to: original)
        #expect(rising.frameCount == original.frameCount && falling.frameCount == original.frameCount)
        let rate = original.sampleRate
        let count = Int(rate * 0.040)
        var clearlyBent = 0
        for frame in stride(from: 0, to: max(0, original.frameCount - count), by: count / 2) {
            let window = frame..<(frame + count)
            let source = original.samples(channel: 0, in: window)
            guard source != rising.samples(channel: 0, in: window), let fundamental = voicedFrequency(source, rate: rate),
                  let up = voicedFrequency(rising.samples(channel: 0, in: window), rate: rate),
                  let down = voicedFrequency(falling.samples(channel: 0, in: window), rate: rate) else { continue }
            let upShift = 12 * log2(up / fundamental), downShift = 12 * log2(down / fundamental)
            if (1...4.5).contains(upShift) && (-4.5 ... -1).contains(downShift) { clearlyBent += 1 }
        }
        #expect(clearlyBent > 0)
    }

    // Estimate the fundamental only in windows with a strong periodic component.
    private func voicedFrequency(_ samples: [Float], rate: Double) -> Double? {
        let end = samples.count / 2
        guard samples.map(abs).max() ?? 0 > 0.005 else { return nil }
        let low = max(1, Int(rate / 450)), high = min(end - 1, Int(rate / 65))
        var correlations: [Double] = []
        for lag in low...high {
            var dot = 0.0, left = 0.0, right = 0.0
            for frame in 0..<end {
                let a = Double(samples[frame]), b = Double(samples[frame + lag])
                dot += a * b
                left += a * a
                right += b * b
            }
            correlations.append(dot / sqrt(max(1e-40, left * right)))
        }
        guard let best = correlations.max(), best > 0.8 else { return nil }
        for index in 1..<(correlations.count - 1) where correlations[index] >= best * 0.96
            && correlations[index] >= correlations[index - 1] && correlations[index] >= correlations[index + 1] {
            return rate / Double(low + index)
        }
        return nil
    }
}
