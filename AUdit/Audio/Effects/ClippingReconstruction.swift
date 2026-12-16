import Foundation

/// Estimate a short flat top from the samples and slopes on both sides. An
/// overload finding is only a candidate, so leave uncertain segments untouched.
enum ClippingReconstruction {
    static func context(for range: Range<Int>, in extent: Range<Int>, rate: Double) -> Range<Int>? {
        guard !range.isEmpty, extent.lowerBound >= 0, range.clamped(to: extent) == range,
              Double(range.count) <= 0.01 * rate,
              range.lowerBound - extent.lowerBound >= 2, extent.upperBound - range.upperBound >= 2 else { return nil }
        return (range.lowerBound - 2)..<(range.upperBound + 2)
    }

    static func replacement(in clip: AudioClip, channel: Int, range: Range<Int>, extent: Range<Int>) throws -> AudioClip {
        guard extent.upperBound <= clip.frameCount, (0..<clip.channelCount).contains(channel),
              let context = context(for: range, in: extent, rate: clip.sampleRate) else {
            throw ToolFailure.problem("Repair Clipping needs a short finding with intact samples on both sides.")
        }
        let input = try clip.selectingChannels([channel]).interleaved(context)
        // Reflect negative peaks for the fit. The negative PCM limit has magnitude 1, while the
        // positive limit depends on the source format.
        let sign = input[2] < 0 ? -1.0 : 1.0
        let limit = sign < 0 ? 1.0 : clip.positiveFullScale
        let estimated = try peak(input, level: limit)
        return try clip.sliced(range).processing { samples, start in
            for frame in 0..<(samples.count / clip.channelCount) {
                samples[frame * clip.channelCount + channel] = estimated[start + frame]
            }
        }
    }

    /// The automatic restorer also recognises lower clipping thresholds on
    /// recordings that were attenuated after the overload. Use the observed
    /// plateau level, with the same clean-shoulder checks as a manual repair.
    static func peak(_ input: [Double], level limit: Double) throws -> [Double] {
        guard input.count >= 5, limit.isFinite, limit > 0 else { throw AudioEditError.invalidRange }
        let count = input.count - 4
        let sign = input[2] < 0 ? -1.0 : 1.0
        let left = sign * input[1], right = sign * input[input.count - 2]
        let rise = left - sign * input[0], fall = right - sign * input[input.count - 1]
        let flat = input[2..<(input.count - 2)]
        guard input.allSatisfy(\.isFinite), flat.allSatisfy({ abs(sign * $0 - limit) <= 1e-7 }),
              abs(left) < limit, abs(right) < limit, abs(input[0]) < limit, abs(input[input.count - 1]) < limit,
              rise > 0, fall > 0 else {
            throw ToolFailure.problem("This passage does not have a flat clipped peak with enough clean audio to estimate its shape.")
        }
        let distance = Double(count + 1)
        // Bound extrapolation to twice the clipping level for badly distorted inputs.
        let estimated = (1...count).map { index in
            let t = Double(index) / distance, u = 1 - t
            let value = u * u * ((1 + 2 * t) * left + t * distance * rise)
                + t * t * ((3 - 2 * t) * right + u * distance * fall)
            return sign * min(2 * limit, max(limit, value))
        }
        guard estimated.contains(where: { abs($0) > limit + 1e-7 }) else {
            throw ToolFailure.problem("The surrounding samples do not support a reconstructed peak here.")
        }
        return estimated
    }
}
