import Foundation

extension AudioEffects {
    /// Overlap the outgoing tail and incoming head. The overlap starts with
    /// the outgoing sample at unity and finishes with the incoming sample at unity.
    static func crossfade(_ original: AudioClip, with incoming: AudioClip, frames: Int,
                          equalPower: Bool = true) throws -> AudioClip {
        guard original.sampleRate == incoming.sampleRate, original.channelCount == incoming.channelCount else {
            throw AudioEditError.incompatibleFormat
        }
        guard (0...min(original.frameCount, incoming.frameCount)).contains(frames) else { throw AudioEditError.invalidRange }
        let join = original.frameCount - frames
        let outgoing = original.sliced(join..<original.frameCount)
        let mixed = try outgoing.processing { values, start in
            let count = values.count / original.channelCount
            let added = incoming.interleaved(start..<(start + count))
            for i in 0..<count {
                // A one-frame overlap has coincident endpoints. Use the midpoint gain so the
                // interpolation has no zero denominator.
                let progress = frames == 1 ? 0.5 : Double(start + i) / Double(frames - 1)
                let left = equalPower ? cos(progress * .pi / 2) : 1 - progress
                let right = equalPower ? sin(progress * .pi / 2) : progress
                for ch in 0..<original.channelCount {
                    let index = i * original.channelCount + ch
                    values[index] = values[index] * left + added[index] * right
                }
            }
        }
        let appendage = incoming.sliced(frames..<incoming.frameCount)
        let blend = try mixed.replacing(frames..<frames, with: appendage)
        var result = try original.replacing(join..<original.frameCount, with: blend)
        result.cuePoints = (original.cuePoints + incoming.cuePoints.map { $0.moved(to: join + $0.frame) })
            .sorted { $0.frame < $1.frame }
        return result
    }
}
