import Foundation

struct ChannelStatistics: Sendable {
    var minimum = Double.infinity
    var maximum = -Double.infinity
    var peak = 0.0
    var peakFrame = 0
    var fullScale = 0
    var valid = 0
    var invalid = 0
    private var sum = 0.0
    private var energy = 0.0
    var mean: Double { valid == 0 ? 0 : sum / Double(valid) }
    var rms: Double { valid == 0 ? 0 : sqrt(energy / Double(valid)) }

    mutating func accept(_ value: Double, frame: Int) {
        // Keep nonfinite samples out of numerical statistics but count them so the report can
        // disclose excluded data.
        guard value.isFinite else { invalid += 1; return }
        if abs(value) > peak || valid == 0 { peak = abs(value); peakFrame = frame }
        minimum = min(minimum, value)
        maximum = max(maximum, value)
        if abs(value) >= 1 { fullScale += 1 }
        sum += value
        energy += value * value
        valid += 1
    }
}

struct AudioComparison: Sendable {
    let firstRate: Double
    let secondRate: Double
    let firstChannels: Int
    let secondChannels: Int
    let firstFrames: Int
    let secondFrames: Int
    var firstDifference: Int?
    var firstChannel: Int?
    var differingSamples = 0
    var peakDifference = 0.0
    var comparable: Bool { firstRate == secondRate && firstChannels == secondChannels }
    var identical: Bool { comparable && firstFrames == secondFrames && differingSamples == 0 }
}

enum SoundAnalysis {
    @concurrent static func statistics(_ clip: AudioClip, range: Range<Int>) async throws -> [ChannelStatistics] {
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= clip.frameCount else { throw AudioEditError.invalidRange }
        var channels = Array(repeating: ChannelStatistics(), count: clip.channelCount)
        for start in stride(from: range.lowerBound, to: range.upperBound, by: 8192) {
            try Task.checkCancellation()
            let end = start + min(8192, range.upperBound - start)
            let samples = clip.interleaved(start..<end)
            for i in samples.indices {
                channels[i % clip.channelCount].accept(samples[i], frame: start + i / clip.channelCount)
            }
        }
        return channels
    }

    @concurrent static func compare(_ first: AudioClip, _ second: AudioClip) async throws -> AudioComparison {
        var result = AudioComparison(firstRate: first.sampleRate, secondRate: second.sampleRate,
                                     firstChannels: first.channelCount, secondChannels: second.channelCount,
                                     firstFrames: first.frameCount, secondFrames: second.frameCount)
        // Only compare sample values when the two clips share a comparable shape. The report still
        // carries their metadata differences.
        guard result.comparable else { return result }
        let common = min(first.frameCount, second.frameCount)
        for start in stride(from: 0, to: common, by: 8192) {
            try Task.checkCancellation()
            let range = start..<(start + min(8192, common - start))
            let a = first.interleaved(range), b = second.interleaved(range)
            for i in a.indices where a[i] != b[i] {
                if result.firstDifference == nil {
                    result.firstDifference = start + i / first.channelCount
                    result.firstChannel = i % first.channelCount
                }
                result.differingSamples += 1
                let difference = abs(a[i] - b[i])
                result.peakDifference = difference.isFinite ? max(result.peakDifference, difference) : .infinity
            }
        }
        if result.firstDifference == nil, first.frameCount != second.frameCount {
            result.firstDifference = common
        }
        return result
    }
}
