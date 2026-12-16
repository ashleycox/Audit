import Foundation

struct ChannelLevels: Sendable, Identifiable {
    let channel: Int
    let peak: Float
    let rms: Float
    let value: Float
    var id: Int { channel }

    static func windowSize(for rate: Double) -> Int { max(1, min(16_384, Int(rate / 20))) }

    static func label(_ value: Float) -> String {
        value > 0 ? (20 * log10(value)).formatted(.number.precision(.fractionLength(1))) : "−∞"
    }

    @concurrent static func measure(_ clip: AudioClip, channels: [Int], range: Range<Int>,
                                    profile: MeterProfile = MeterProfile()) async -> [Self] {
        var measured: [Self] = []
        // Prime K weighting for 100 ms and include the full interpolation kernel
        // for true peak. Clamp only at the outer edges of the actual signal.
        let before = profile.style == .momentary ? Int(clip.sampleRate / 10) : profile.style == .truePeak ? 5 : 0
        let after = profile.style == .truePeak ? 6 : 0
        let start = max(0, range.lowerBound - before)
        let end = range.upperBound + min(after, clip.frameCount - range.upperBound)
        let selected = (range.lowerBound - start)..<(range.upperBound - start)
        for channel in channels where !Task.isCancelled {
            var peak: Float = 0
            var energy = 0.0
            var samples = clip.samples(channel: channel, in: start..<end)
            for index in samples.indices {
                if !samples[index].isFinite { samples[index] = 0 }
                guard selected.contains(index) else { continue }
                let sample = samples[index]
                peak = max(peak, abs(sample))
                energy += Double(sample) * Double(sample)
            }
            let rms = Float(sqrt(energy / Double(max(1, selected.count))))
            let value = switch profile.style {
            case .peak: peak
            case .rms: rms
            case .truePeak, .momentary: profile.measure(samples, rate: clip.sampleRate, within: selected)
            }
            measured.append(Self(channel: channel, peak: profile.style == .truePeak ? value : peak, rms: rms, value: value))
        }
        return measured
    }
}
