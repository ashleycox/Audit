import Foundation

enum SoundSearch {
    /// Detect the first sample of each passage preceded by the requested quiet interval.
    @concurrent static func passages(in clip: AudioClip, range: Range<Int>, channels: [Int],
                                     thresholdDB: Double, quietFrames: Int, firstOnly: Bool, skipInitialPassage: Bool = false) async throws -> [Int] {
        guard thresholdDB.isFinite, (-150...0).contains(thresholdDB), quietFrames > 0,
              !channels.isEmpty, channels.allSatisfy({ (0..<clip.channelCount).contains($0) }) else {
            throw AudioEditError.invalidParameter
        }
        let range = range.clamped(to: 0..<clip.frameCount)
        let threshold = pow(10, thresholdDB / 20)
        var quiet = skipInitialPassage ? 0 : quietFrames
        var matches: [Int] = []
        var offset = range.lowerBound
        while offset < range.upperBound {
            try Task.checkCancellation()
            let end = offset + min(4096, range.upperBound - offset)
            let block = channels.map { clip.samples(channel: $0, in: offset..<end) }
            for index in 0..<(end - offset) {
                // Test the magnitude in each selected channel. A signal in any one of them
                // qualifies as audio at this frame.
                if block.contains(where: { abs(Double($0[index])) >= threshold }) {
                    // Register the next onset only after the requested run of quiet frames. This
                    // prevents counting closely spaced peaks as separate passages.
                    if quiet == quietFrames {
                        matches.append(offset + index)
                        if firstOnly { return matches }
                    }
                    quiet = 0
                } else if quiet < quietFrames { quiet += 1 }
            }
            offset = end
        }
        return matches
    }

    static func zeroCrossing(in clip: AudioClip, near frame: Int, channel: Int, milliseconds: Double = 10) -> Int {
        guard frame > 0, frame < clip.frameCount else { return frame }
        return nearestZeroCrossing(in: clip, near: frame, channel: channel, milliseconds: milliseconds,
                                   within: 0...clip.frameCount) ?? frame
    }

    static func nearestZeroCrossing(in clip: AudioClip, near frame: Int, channel: Int, milliseconds: Double,
                                    within bounds: ClosedRange<Int>) -> Int? {
        guard (0...clip.frameCount).contains(frame), (0..<clip.channelCount).contains(channel) else { return nil }
        let ms = milliseconds.isFinite ? min(100, max(0.1, milliseconds)) : 10
        let radius = max(1, Int(min(65_536, clip.sampleRate * ms / 1_000)))
        let first = max(1, bounds.lowerBound, frame - radius)
        let last = min(clip.frameCount - 1, bounds.upperBound, frame + min(clip.frameCount - frame, radius))
        guard first <= last else { return nil }
        let samples = clip.samples(channel: channel, in: (first - 1)..<(last + 1))
        var nearest: Int?
        var distance = Int.max
        for index in 1..<samples.count {
            let current = samples[index], previous = samples[index - 1]
            if current == 0 || (previous != 0 && current.sign != previous.sign) {
                let candidate = first - 1 + index, delta = abs(candidate - frame)
                if delta < distance { nearest = candidate; distance = delta }
            }
        }
        return nearest
    }
}
