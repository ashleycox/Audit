import Foundation

struct PreviewMeasurements: Sendable {
    static let effectsKey = "showEffectMeasurements"
    static let loudnessKey = "measureIntegratedLoudness"
    static let joinKey = "cutJoinThresholdDB"

    struct Levels: Sendable {
        let frames: Int
        let rate: Double
        let channels: [ChannelStatistics]
        let loudness: Double?
    }

    struct Join: Identifiable, Sendable {
        let id: Int
        let differences: [Double?]
    }

    let original: Levels
    let processed: Levels
    let joins: [Join]
    let joinThreshold: Double
    let channelNumbers: [Int]

    @concurrent static func measure(original: AudioClip, processed: AudioClip, includeLoudness: Bool,
                                    joins: [Int] = [], joinThreshold: Double = -24, channels: [Int] = []) async throws -> Self {
        let input = try await levels(original, loudness: includeLoudness)
        let output = try await levels(processed, loudness: includeLoudness)
        // A join measurement compares the samples immediately beside a cut. Exclude both clip
        // endpoints because they have only one adjacent sample.
        let transitions = joins.filter { $0 > 0 && $0 < processed.frameCount }.map { frame in
            let samples = processed.interleaved((frame - 1)..<(frame + 1))
            return Join(id: frame, differences: (0..<processed.channelCount).map { channel in
                let delta = abs(samples[channel] - samples[channel + processed.channelCount])
                return delta.isFinite ? delta : nil
            })
        }
        return Self(original: input, processed: output, joins: transitions, joinThreshold: joinThreshold, channelNumbers: channels)
    }

    @concurrent private static func levels(_ clip: AudioClip, loudness: Bool) async throws -> Levels {
        let channels: [ChannelStatistics]
        if clip.frameCount > 0 { channels = try await SoundAnalysis.statistics(clip, range: 0..<clip.frameCount) }
        else { channels = [] }
        let canMeasureLoudness = loudness && clip.channelCount <= 8 && (4_000...768_000).contains(clip.sampleRate)
            && Double(clip.frameCount) / clip.sampleRate >= 0.4
        let integrated = canMeasureLoudness ? try LevelAnalysis.measure(clip, loudness: true).level : nil
        return Levels(frames: clip.frameCount, rate: clip.sampleRate, channels: channels, loudness: integrated)
    }
}
