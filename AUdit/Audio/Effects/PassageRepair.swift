import Foundation

/// Find short defects per channel and estimate the missing samples from
/// both sides. Look beyond block edges, but write only the current block.
/// Long silence, sustained distortion and file edges remain untouched.
enum PassageRepair {
    static func process(_ clip: AudioClip, clicks: Bool, settings: [String: Double]) throws -> AudioClip {
        let width = min(8192, max(1, Int(clip.sampleRate * (settings["widthMS"] ?? 2) / 1000)))
        let context = min(1024, max(32, Int(clip.sampleRate * 0.012)))
        let margin = width + context + 4
        let floor = pow(10, (settings["floorDB"] ?? -90) / 20)
        let peak = pow(10, (settings["peakDB"] ?? -0.1) / 20)
        let threshold = pow(10, (settings["thresholdDB"] ?? -42) / 20)
        let ratio = settings["contrast"] ?? 8
        let kind = settings["repairType"] ?? 0
        let channels = clip.channelCount
        return try clip.processing { output, start in
            let end = start + output.count / channels
            let lower = max(0, start - margin), upper = min(clip.frameCount, end + margin)
            let samples = clip.interleaved(lower..<upper)
            guard samples.allSatisfy(\.isFinite) else { throw AudioEditError.unreadableAudio }
            let count = upper - lower
            guard count > 8 else { return }
            for channel in 0..<channels {
                try Task.checkCancellation()
                let x = stride(from: channel, to: samples.count, by: channels).map { samples[$0] }
                // A mouth click produces a compact cluster of high curvature.
                // Compare the cluster with the clean shoulders on both sides.
                var curvature = [Double](repeating: 0, count: count)
                if clicks {
                    for i in 1..<(count - 1) { curvature[i] = abs(x[i] - (x[i - 1] + x[i + 1]) * 0.5) }
                }
                var i = 1
                while i < count - 1 {
                    let begin = i
                    if clicks {
                        guard curvature[i] > threshold else { i += 1; continue }
                        while i < count - 1 && curvature[i] > threshold { i += 1 }
                        guard i - begin <= width + 2, begin >= 4, i + 3 < count else { continue }
                        let left = curvature[max(1, begin - 32)..<begin]
                        let right = curvature[i..<min(i + 32, count - 1)]
                        let neighbour = (left.reduce(0, +) + right.reduce(0, +)) / Double(left.count + right.count)
                        guard (curvature[begin..<i].max() ?? 0) > ratio * max(threshold / ratio, neighbour) else { continue }
                    } else if kind != 2, abs(x[i]) <= floor {
                        while i < count && abs(x[i]) <= floor { i += 1 }
                        // A single zero crossing is normal in digital audio.
                        guard i - begin >= 2, i < count,
                              min(abs(x[begin - 1]), abs(x[i])) > 4 * floor else { continue }
                    } else if kind != 1, abs(x[i]) >= peak {
                        let level = x[i]
                        i += 1
                        while i < count && abs(x[i] - level) < 1e-7 { i += 1 }
                        // A plateau needs a shape that actually rises above
                        // the clip level. Do not flatten a sustained note.
                        guard i - begin >= 2, i - begin <= width, begin >= 2, i <= count - 2,
                              lower + begin < end, lower + i > start,
                              let peak = try? ClippingReconstruction.peak(Array(x[(begin - 2)..<(i + 2)]),
                                                                         level: abs(level)) else { continue }
                        for offset in peak.indices {
                            let frame = lower + begin + offset
                            if frame >= start, frame < end {
                                output[(frame - start) * channels + channel] = peak[offset]
                            }
                        }
                        continue
                    } else {
                        i += 1
                        continue
                    }
                    guard begin >= 2, i <= count - 2, i - begin <= width + (clicks ? 2 : 0),
                          lower + begin < end, lower + i > start else { continue }
                    let left = Array(x[max(0, begin - context)..<begin])
                    let right = Array(x[i..<min(count, i + context)].reversed())
                    let n = i - begin
                    let forward = predict(left, count: n)
                    let backward = predict(right, count: n)
                    for offset in 0..<n {
                        let frame = lower + begin + offset
                        guard frame >= start, frame < end else { continue }
                        let t = Double(offset + 1) / Double(n + 1)
                        let weight = t * t * (3 - 2 * t)
                        output[(frame - start) * channels + channel] =
                            forward[offset] * (1 - weight) + backward[n - 1 - offset] * weight
                    }
                }
            }
        }
    }

    /// Fit a regularised autoregressive model with the Levinson recursion.
    /// Limit reflection coefficients and predicted peaks to keep a poor fit
    /// on noise or a near-singular periodic input from running away.
    private static func predict(_ context: [Double], count: Int) -> [Double] {
        let order = min(24, context.count / 3)
        let last = context.last ?? 0
        let limit = 2 * (context.map(abs).max() ?? 0)
        guard order > 0, limit > 1e-12 else { return .init(repeating: last, count: count) }
        var correlation = [Double](repeating: 0, count: order + 1)
        for lag in 0...order {
            for j in lag..<context.count { correlation[lag] += context[j] * context[j - lag] }
        }
        var error = correlation[0] * 1.00001
        var coefficients = [Double]()
        for k in 1...order {
            var residual = correlation[k]
            for j in coefficients.indices { residual -= coefficients[j] * correlation[k - 1 - j] }
            let reflection = min(0.9999, max(-0.9999, residual / max(error, 1e-24)))
            let old = coefficients
            for j in old.indices { coefficients[j] -= reflection * old[old.count - 1 - j] }
            coefficients.append(reflection)
            error *= 1 - reflection * reflection
        }
        var samples = context
        for _ in 0..<count {
            var prediction = 0.0
            for j in coefficients.indices { prediction += coefficients[j] * samples[samples.count - 1 - j] }
            samples.append(min(limit, max(-limit, prediction)))
        }
        return Array(samples.suffix(count))
    }
}
