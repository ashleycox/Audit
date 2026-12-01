import Foundation

enum DopplerEffect {
    /// Integrate the inverse of a piecewise-linear source-speed envelope so the
    /// requested pitch and tempo are consistent throughout the new timeline.
    private struct Section {
        var length: Double, startSpeed: Double, endSpeed: Double
        var duration: Double { output(at: length) }
        func output(at x: Double) -> Double {
            let difference = endSpeed - startSpeed
            if abs(difference) < 1e-10 { return x / startSpeed }
            return length / difference * log1p(difference * x / (length * startSpeed))
        }
        func source(at t: Double) -> (position: Double, speed: Double) {
            let difference = endSpeed - startSpeed
            if abs(difference) < 1e-10 { return (t * startSpeed, startSpeed) }
            let exponential = expm1(difference * t / length)
            return (length * startSpeed * exponential / difference, startSpeed * (1 + exponential))
        }
    }

    static func render(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        try render(clip, curve: EffectEnvelope.speed.read(settings))
    }

    static func render(_ clip: AudioClip, curve: EffectCurve) throws -> AudioClip {
        if clip.frameCount == 0 || curve.points.allSatisfy({ $0.y == 100 }) { return clip }
        let length = Double(clip.frameCount)
        var sections: [Section] = [], times = [0.0]
        let positions = curve.points.map { $0.x / 100 * length }
        for i in 1..<curve.points.count {
            let section = Section(length: positions[i] - positions[i - 1], startSpeed: curve.points[i - 1].y / 100,
                                  endSpeed: curve.points[i].y / 100)
            guard section.length > 0 else { throw AudioEditError.invalidParameter }
            sections.append(section)
            times.append(times[i - 1] + section.duration)
        }
        guard let total = times.last, let frames = Int(exactly: total.rounded()) else { throw AudioEditError.invalidFormat }
        func section(at coordinate: Double, boundaries: [Double]) -> Int {
            var low = 0, high = sections.count
            while high - low > 1 {
                let mid = low + (high - low) / 2
                if coordinate >= boundaries[mid] { low = mid } else { high = mid }
            }
            return low
        }
        func map(_ frame: Int) -> (Double, Double) {
            let i = section(at: Double(frame), boundaries: times)
            let result = sections[i].source(at: Double(frame) - times[i])
            return (min(length, max(0, positions[i] + result.position)), result.speed)
        }
        let radius = 12, channels = clip.channelCount
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: channels)
        for offset in stride(from: 0, to: frames, by: 4_096) {
            try Task.checkCancellation()
            let upper = min(frames, offset + 4_096)
            let lowerSample = max(0, Int(map(offset).0) - radius)
            let upperSample = min(clip.frameCount, Int(map(upper - 1).0) + radius + 1)
            let input = clip.interleaved(lowerSample..<upperSample)
            var output = [Double](repeating: 0, count: (upper - offset) * channels)
            for i in offset..<upper {
                // A faster section skips source samples between output frames, so reduce the cutoff
                // before resampling to suppress aliasing.
                let (position, speed) = map(i), center = Int(position), cutoff = min(1, 1 / speed)
                let from = max(lowerSample, center - radius + 1), to = min(upperSample, center + radius + 1)
                var weight = 0.0
                for j in from..<to {
                    let distance = position - Double(j), angle = .pi * distance * cutoff
                    let sinc = abs(angle) < 1e-9 ? 1 : sin(angle) / angle
                    let w = cutoff * sinc * (0.5 + 0.5 * cos(.pi * distance / Double(radius)))
                    weight += w
                    for ch in 0..<channels { output[(i - offset) * channels + ch] += w * input[(j - lowerSample) * channels + ch] }
                }
                if weight != 0 { for ch in 0..<channels { output[(i - offset) * channels + ch] /= weight } }
            }
            try spool.append(output)
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.map { cue in
            let x = Double(cue.frame)
            let i = section(at: x, boundaries: positions)
            let t = times[i] + sections[i].output(at: x - positions[i])
            return cue.moved(to: min(frames, max(0, Int(t.rounded()))))
        }
        return result
    }
}
