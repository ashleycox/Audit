import Foundation

enum SimilarityStretch {
    /// Match a single splice location across all channels so a stereo image
    /// retains its phase relationships. Storage is bounded by the search window.
    static func render(_ clip: AudioClip, speed: Double, windowMS: Double, searchMS: Double, overlapPercent: Double) throws -> AudioClip {
        guard speed != 1, clip.frameCount > 0 else { return clip }
        guard let frames = Int(exactly: (Double(clip.frameCount) / speed).rounded()) else { throw AudioEditError.invalidRange }
        let channels = clip.channelCount
        let window = max(1, min(clip.frameCount, Int((clip.sampleRate * windowMS / 1000).rounded())))
        let overlap = min(window - 1, max(1, Int((Double(window) * overlapPercent / 100).rounded())))
        let hop = window - overlap
        let search = Int((clip.sampleRate * searchMS / 1000).rounded())
        guard (window + search) <= 8_388_608 / channels else { throw AudioEditError.unsupportedEncoding("Use a shorter similarity window or search at this channel count.") }
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: channels)
        var tail = [Double](repeating: 0, count: overlap * channels)
        for start in stride(from: 0, to: frames, by: hop) {
            try Task.checkCancellation()
            let nominal = min(max(0, clip.frameCount - window), Int((Double(start) * speed).rounded()))
            let lower = max(0, nominal - search), upper = min(max(0, clip.frameCount - window), nominal + search)
            let end = min(clip.frameCount, upper + window)
            let input = clip.interleaved(lower..<end)
            var chosen = nominal
            if start > 0 && overlap > 0 && lower < upper {
                // Sample the overlap sparsely for scoring. The coarse search then refines near its
                // best candidate to avoid checking every offset across wide search windows.
                let sampleStride = max(1, overlap / 96)
                func score(_ candidate: Int) -> Double {
                    var dot = 0.0, power = 0.0
                    for i in stride(from: 0, to: overlap, by: sampleStride) {
                        let offset = ((candidate - lower) + i) * channels
                        for ch in 0..<channels {
                            let value = input[offset + ch]
                            dot += value * tail[i * channels + ch]
                            power += value * value
                        }
                    }
                    return power > 1e-20 ? dot / sqrt(power) : 0
                }
                var best = score(nominal)
                func consider(_ candidate: Int) {
                    let value = score(candidate)
                    if value > best + 1e-12 || (abs(value - best) <= 1e-12 && abs(candidate - nominal) < abs(chosen - nominal)) {
                        chosen = candidate
                        best = value
                    }
                }
                let step = max(1, (upper - lower) / 256)
                for candidate in stride(from: lower, through: upper, by: step) { consider(candidate) }
                if step > 1 {
                    let centre = chosen
                    for candidate in max(lower, centre - step)...min(upper, centre + step) { consider(candidate) }
                }
            }
            let length = min(hop, frames - start)
            let offset = (chosen - lower) * channels
            var segment = Array(input[offset..<(offset + window * channels)])
            if start > 0 && overlap > 0 {
                for i in 0..<overlap {
                    let gain = 0.5 - 0.5 * cos(.pi * Double(i) / Double(overlap))
                    for ch in 0..<channels {
                        let k = i * channels + ch
                        segment[k] = tail[k] * (1 - gain) + segment[k] * gain
                    }
                }
            }
            tail = Array(segment[(hop * channels)...])
            try segment.withUnsafeBytes { data in
                try spool.append(UnsafeRawBufferPointer(rebasing: data[..<(length * channels * MemoryLayout<Double>.stride)]))
            }
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.map { $0.moved(to: min(frames, Int((Double($0.frame) / speed).rounded()))) }
        return result
    }
}
