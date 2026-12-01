import Accelerate
import Foundation

enum SpeechIntonation: String, CaseIterable, Codable, Sendable {
    case natural, rising, falling

    var title: String {
        switch self {
        case .natural: "Natural"
        case .rising: "Rising phrase endings"
        case .falling: "Falling phrase endings"
        }
    }

    func apply(to clip: AudioClip) throws -> AudioClip {
        guard self != .natural, clip.frameCount > 0 else { return clip }
        try Task.checkCancellation()
        let block = max(1, min(8192, 65536 / clip.channelCount))
        var peak = 0.0
        for start in stride(from: 0, to: clip.frameCount, by: block) {
            try Task.checkCancellation()
            let samples = clip.interleaved(start..<min(start + block, clip.frameCount))
            peak = max(peak, vDSP.maximumMagnitude(samples))
        }
        guard peak > 0 else { return clip }

        // Relative gating also works with very quiet synthesized voices. Use the loudest
        // channel so a pause on one side cannot end a phrase that continues on the other.
        let threshold = peak * 0.004
        let pause = max(1, Int(clip.sampleRate * 0.16))
        let length = max(1, Int(clip.sampleRate * 0.26))
        let minimum = max(1, Int(clip.sampleRate * 0.06))
        var spans: [AudioClip] = []
        var copiedThrough = 0
        try activeRuns(in: clip, frames: 0..<clip.frameCount, threshold: threshold, pause: pause, block: block) { phrase in
            guard phrase.count >= minimum else { return }
            let ending = max(phrase.lowerBound, phrase.upperBound - length)..<phrase.upperBound
            // Keep the original samples of brief word gaps inside the bend as well.
            let wordGap = max(1, Int(clip.sampleRate * 0.025))
            try activeRuns(in: clip, frames: ending, threshold: threshold, pause: wordGap, block: block) { voiced in
                guard voiced.count >= wordGap else { return }
                if copiedThrough < voiced.lowerBound { spans.append(clip.sliced(copiedThrough..<voiced.lowerBound)) }
                spans.append(try bend(clip, range: voiced, ending: ending))
                copiedThrough = voiced.upperBound
            }
        }
        guard !spans.isEmpty else { return clip }
        // Reattach any tail after the final bend. Unprocessed audio between bends and after the
        // last phrase keeps its original position.
        if copiedThrough < clip.frameCount { spans.append(clip.sliced(copiedThrough..<clip.frameCount)) }
        var output = try AudioClip.joining(spans, sampleRate: clip.sampleRate, channels: clip.channelCount)
        output.sourceFormat = clip.sourceFormat
        output.cuePoints = clip.cuePoints
        return output
    }

    private func activeRuns(in clip: AudioClip, frames: Range<Int>, threshold: Double, pause: Int, block: Int,
                            visit: (Range<Int>) throws -> Void) throws {
        var first: Int?
        var last = frames.lowerBound
        for start in stride(from: frames.lowerBound, to: frames.upperBound, by: block) {
            try Task.checkCancellation()
            let samples = clip.interleaved(start..<min(start + block, frames.upperBound))
            for index in samples.indices where abs(samples[index]) > threshold {
                let frame = start + index / clip.channelCount
                if let beginning = first, frame - last >= pause {
                    try visit(beginning..<last)
                    first = nil
                }
                if first == nil { first = frame }
                last = frame + 1
            }
        }
        if let first { try visit(first..<last) }
    }

    private func bend(_ clip: AudioClip, range: Range<Int>, ending: Range<Int>) throws -> AudioClip {
        let rate = clip.sampleRate
        let direction = self == .rising ? 3.0 : -3.0
        let points = [0.0, 0.25, 0.5, 0.75, 1.0].map { fraction in
            let progress = (Double(range.lowerBound - ending.lowerBound) + fraction * Double(range.count)) / Double(ending.count)
            let bend = direction * progress * progress * (3 - 2 * progress)
            return EnvelopePoint(100 * fraction, 100 * pow(2, bend / 12))
        }
        // Resampling supplies a measurable pitch curve. Waveform-matched overlap/add
        // restores the exact duration and shares splice locations across channels.
        let pitched = try DopplerEffect.render(clip.sliced(range), curve: EffectCurve(points: points, logarithmic: false))
        let speed = Double(pitched.frameCount) / Double(range.count)
        let padding = try AudioClip.silence(frames: max(1, Int(rate * 0.05)), sampleRate: rate, channels: clip.channelCount)
        let padded = try AudioClip.joining([pitched, padding], sampleRate: rate, channels: clip.channelCount)
        let restored = try SimilarityStretch.render(padded, speed: speed, windowMS: 30, searchMS: 12, overlapPercent: 50)
        guard restored.frameCount >= range.count else { throw AudioEditError.invalidFormat }
        // An overlap at each join keeps the untouched speech and the shifted waveform continuous.
        let overlap = max(1, min(range.count / 4, Int(rate * 0.008)))
        return try restored.sliced(0..<range.count).processing { values, blockStart in
            let count = values.count / clip.channelCount
            let dryStart = range.lowerBound + blockStart
            let dry = clip.interleaved(dryStart..<(dryStart + count))
            for frame in 0..<count {
                let position = blockStart + frame
                let wet = min(1, Double(min(position, range.count - 1 - position)) / Double(overlap))
                for channel in 0..<clip.channelCount {
                    let index = frame * clip.channelCount + channel
                    values[index] = dry[index] + wet * (values[index] - dry[index])
                }
            }
        }
    }
}
