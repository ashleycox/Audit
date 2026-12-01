import Foundation

enum NoiseGateEffect {
    static func render(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let threshold = pow(10, settings["value"]! / 20), floor = 1 - settings["reduction"]! / 100
        if floor == 1 { return clip }
        let closeThreshold = threshold * pow(10, -settings["hysteresis"]! / 20)
        let required = max(1, Int((clip.sampleRate * settings["ignoreMS"]! / 1000).rounded()))
        let hold = Int((clip.sampleRate * settings["hold"]! / 1000).rounded())
        let closeStep = (1 - floor) / max(1, clip.sampleRate * settings["attack"]! / 1000)
        let openStep = (1 - floor) / max(1, clip.sampleRate * settings["release"]! / 1000)
        let channels = clip.channelCount
        let block = max(1, min(8192, 65536 / channels))
        var cached = 0..<0, data: [Double] = []
        func aboveThreshold(_ samples: [Double], at index: Int, threshold: Double) -> Bool {
            samples[index..<(index + channels)].contains { abs($0) >= threshold }
        }
        // Qualification looks ahead in the original clip, outside the current output block. Cache
        // source reads so consecutive checks can share one block.
        func firstQuietFrame(in range: Range<Int>) throws -> Int {
            for frame in range {
                if !cached.contains(frame) {
                    try Task.checkCancellation()
                    cached = frame..<(frame + min(block, clip.frameCount - frame))
                    data = clip.interleaved(cached)
                }
                let index = (frame - cached.lowerBound) * channels
                if !aboveThreshold(data, at: index, threshold: threshold) { return frame }
            }
            return range.upperBound
        }
        var qualified = false, holdRemaining = 0, nextCandidate = 0, gain = floor
        return try clip.processing { samples, first in
            let blockEnd = first + samples.count / channels
            for i in stride(from: 0, to: samples.count, by: channels) {
                let frame = first + i / channels
                if qualified {
                    qualified = aboveThreshold(samples, at: i, threshold: closeThreshold)
                } else if frame >= nextCandidate, clip.frameCount - frame >= required,
                          aboveThreshold(samples, at: i, threshold: threshold) {
                    let end = frame + required
                    let localEnd = min(end, blockEnd)
                    let localQuiet = ((frame + 1)..<localEnd).first {
                        !aboveThreshold(samples, at: ($0 - first) * channels, threshold: threshold)
                    }
                    let quiet = try localQuiet ?? firstQuietFrame(in: localEnd..<end)
                    qualified = quiet == end
                    if !qualified { nextCandidate = quiet + 1 }
                }
                let open = qualified || holdRemaining > 0
                holdRemaining = qualified ? hold : max(0, holdRemaining - 1)
                gain = open ? min(1, gain + openStep) : max(floor, gain - closeStep)
                for ch in 0..<channels { samples[i + ch] *= gain }
            }
        }
    }
}
