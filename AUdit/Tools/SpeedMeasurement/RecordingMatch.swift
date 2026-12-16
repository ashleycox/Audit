import Accelerate
import Foundation

/// Match short windows independently so the clocks can drift during a take.
/// A weak or ambiguous match remains visible for review, excluded from the
/// time map until the editor accepts or replaces it.
enum RecordingMatch {
    @concurrent static func measure(_ recording: AudioClip, against reference: AudioClip, channel: Int,
                                    referenceChannel: Int, search: Double, interval: Double, minimumConfidence: Double = 0.55) async throws -> [TimingAnchor] {
        let rate = recording.sampleRate
        guard rate == reference.sampleRate, (0..<recording.channelCount).contains(channel),
              (0..<reference.channelCount).contains(referenceChannel), (0.001...30).contains(search),
              (0.1...600).contains(interval), (0...1).contains(minimumConfidence) else { throw AudioEditError.invalidParameter }
        let total = min(recording.frameCount, reference.frameCount)
        guard total >= 128 else { throw TimelineFailure.invalid("Choose recordings with at least 128 overlapping frames.") }
        let length = min(max(128, Int(rate * 0.08)), total / 2)
        let radius = min(total, Int(search * rate))
        let count = max(2, Int(ceil(Double(total - length) / (interval * rate))) + 1)
        var points = [TimingAnchor]()
        for i in 0..<count {
            try Task.checkCancellation()
            let origin = Int(Double(total - length) * Double(i) / Double(count - 1))
            let window = reference.samples(channel: referenceChannel, in: origin..<(origin + length)).map(Double.init)
            let start = max(0, origin - radius)
            let end = min(recording.frameCount, origin + length + radius)
            let region = recording.samples(channel: channel, in: start..<end).map(Double.init)
            let estimate = try correlate(window, region)
            let centre = Double(length) / 2
            points.append(TimingAnchor(source: Double(start) + centre + estimate.lag, target: Double(origin) + centre,
                                       confidence: estimate.score, inverted: estimate.inverted, enabled: estimate.score >= minimumConfidence))
        }
        // Reject isolated confident matches to the wrong repetition. A slow
        // clock difference produces a slope, not a jump to another phrase.
        if points.count > 2 {
            let measured = points
            for i in 1..<(points.count - 1) where measured[i - 1].enabled && measured[i + 1].enabled {
                let expected = (measured[i - 1].delay + measured[i + 1].delay) * 0.5
                if abs(measured[i].delay - expected) > rate * max(0.002, interval * 0.005) {
                    points[i].enabled = false
                }
            }
        }
        return points
    }

    /// FFT convolution with the reversed, zero-mean reference gives the
    /// numerator at every lag. Sliding energy and DC sums supply the divisor.
    static func correlate(_ pattern: [Double], _ signal: [Double]) throws -> (lag: Double, score: Double, inverted: Bool) {
        let n = pattern.count
        guard n >= 3, signal.count >= n else { throw AudioEditError.invalidRange }
        let mean = vDSP.mean(pattern)
        let centred = pattern.reversed().map { $0 - mean }
        let energy = vDSP.sumOfSquares(centred)
        guard energy > 1e-16 else { return (0, 0, false) }
        let size = SpeedMeasurement.transformSize(for: n + signal.count - 1)
        guard size <= 1 << 23 else { throw TimelineFailure.invalid("Reduce the search time at this sample rate.") }
        func spectrum(_ samples: [Double]) throws -> (real: [Double], imaginary: [Double]) {
            try SpeedMeasurement.transform(samples + [Double](repeating: 0, count: size - samples.count))
        }
        var a = try spectrum(centred)
        let b = try spectrum(signal)
        for i in 0..<size {
            let real = a.real[i] * b.real[i] - a.imaginary[i] * b.imaginary[i]
            a.imaginary[i] = a.imaginary[i] * b.real[i] + a.real[i] * b.imaginary[i]
            a.real[i] = real
        }
        let products = try SpeedMeasurement.transform(a.real, imaginary: a.imaginary, direction: .INVERSE).real
        var sum = signal.prefix(n).reduce(0, +), power = signal.prefix(n).reduce(0) { $0 + $1 * $1 }
        var scores = [Double](repeating: 0, count: signal.count - n + 1)
        var peak = 0
        for i in scores.indices {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            if i > 0 {
                let x = signal[i - 1], y = signal[i + n - 1]
                sum += y - x
                power += y * y - x * x
            }
            let variance = power - sum * sum / Double(n)
            if variance > 1e-16 { scores[i] = products[n - 1 + i] / (Double(size) * sqrt(energy * variance)) }
            if abs(scores[i]) > abs(scores[peak]) { peak = i }
        }
        let magnitude = min(1, abs(scores[peak]))
        var rival = 0.0
        for i in scores.indices where abs(i - peak) > 4 { rival = max(rival, abs(scores[i])) }
        // Parabolic interpolation of the signed peak also handles inverted
        // recordings without mistaking the nearest sidelobe for an impulse.
        var fraction = 0.0
        if peak > 0, peak + 1 < scores.count {
            let x = scores[peak - 1], y = scores[peak], z = scores[peak + 1]
            let denominator = x - 2 * y + z
            if abs(denominator) > 1e-12 { fraction = max(-0.5, min(0.5, (x - z) * 0.5 / denominator)) }
        }
        return (Double(peak) + fraction, magnitude * min(1, max(0, magnitude - rival) * 4), scores[peak] < 0)
    }
}
