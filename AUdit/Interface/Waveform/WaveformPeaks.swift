import Foundation

struct WaveformPeaks: Sendable {
    struct Bin: Equatable, Sendable {
        var low: Float = 0
        var high: Float = 0
    }

    struct Signal: Equatable, Sendable {
        var peak: Double = 0
        var peakFrame = 0
        var firstAboveThreshold: Int?
        var lastAboveThreshold: Int?
        var hasNonfiniteSamples = false

        // Record the largest amplitude and the earliest and latest frames where the signal
        // crosses the activity threshold. The caller handles invalid samples before updating
        // these values.
        mutating func measure(_ sample: Double, at frame: Int, threshold: Double) {
            let magnitude = abs(sample)
            if magnitude > peak {
                peak = magnitude
                peakFrame = frame
            }
            if magnitude > threshold {
                if firstAboveThreshold == nil { firstAboveThreshold = frame }
                lastAboveThreshold = frame
            }
        }

        mutating func merge(_ other: Self, frameOffset: Int) {
            if other.peak > peak {
                peak = other.peak
                peakFrame = other.peakFrame + frameOffset
            }
            if firstAboveThreshold == nil, let first = other.firstAboveThreshold {
                firstAboveThreshold = first + frameOffset
            }
            if let last = other.lastAboveThreshold { lastAboveThreshold = last + frameOffset }
            hasNonfiniteSamples = hasNonfiniteSamples || other.hasNonfiniteSamples
        }
    }

    static let empty = Self(channels: [], signals: [])
    var channels: [[Bin]]
    var signals: [Signal]

    @concurrent static func build(clip: AudioClip, range: Range<Int>, width: Int, activityDB: Int = -60) async throws -> Self {
        try await WaveformPeakCache.shared.peaks(clip: clip, range: range, width: width, activityDB: activityDB)
    }
}
