import Foundation

struct ChannelLevels: Sendable, Identifiable {
    let channel: Int
    let peak: Float
    let rms: Float
    var id: Int { channel }

    static func windowSize(for rate: Double) -> Int { max(1, min(16_384, Int(rate / 20))) }

    static func label(_ value: Float) -> String {
        value > 0 ? (20 * log10(value)).formatted(.number.precision(.fractionLength(1))) : "−∞"
    }

    @concurrent static func measure(_ clip: AudioClip, channels: [Int], range: Range<Int>) async -> [Self] {
        var measured: [Self] = []
        // Preserve document channel numbers in the readings. Stop between channels if the
        // meter request has been superseded.
        for channel in channels where !Task.isCancelled {
            var peak: Float = 0
            var energy = 0.0
            let samples = clip.samples(channel: channel, in: range)
            for sample in samples where sample.isFinite { peak = max(peak, abs(sample)); energy += Double(sample) * Double(sample) }
            measured.append(Self(channel: channel, peak: peak, rms: Float(sqrt(energy / Double(max(1, samples.count))))))
        }
        return measured
    }
}
