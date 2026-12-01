import Foundation

enum RestorationEffects {
    static func reduceSilence(_ clip: AudioClip, trimEndsOnly: Bool, settings: [String: Double]) throws -> AudioClip {
        let threshold = pow(10, settings["threshold"]! / 20)
        let keep = max(0, Int((settings["keep"]! * clip.sampleRate).rounded()))
        let minimum = max(1, Int(((settings["minimum"] ?? 0) * clip.sampleRate).rounded()))
        var audibleStart: Int?, audibleEnd: Int?
        var silenceStart: Int?
        var retained: [Range<Int>] = []
        struct Blend { let start: Int, left: Int, right: Int, count: Int }
        var blends = [Blend](), removed = 0
        let fadeMode = settings["silenceFade"] ?? 0
        var keepFrom = 0
        func endSilence(at end: Int) {
            guard let start = silenceStart else { return }
            let retainedCount = min(keep, Int((Double(end - start) * ((settings["keepPercent"] ?? 100) / 100)).rounded()))
            if !trimEndsOnly, end - start >= minimum, end - start > retainedCount {
                let crossfade = fadeMode == 2 ? 0 : min(retainedCount, fadeMode == 1 ? retainedCount : Int((clip.sampleRate * 0.1).rounded()))
                if crossfade > 0 {
                    let offset = (retainedCount - crossfade) / 2
                    blends.append(.init(start: start - removed + offset, left: start + offset, right: end - retainedCount + offset, count: crossfade))
                }
                removed += end - start - retainedCount
                let left = retainedCount / 2, right = retainedCount - left
                if keepFrom < start + left { retained.append(keepFrom..<(start + left)) }
                keepFrom = end - right
            }
            silenceStart = nil
        }
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(clip.frameCount, start + 8_192)
            let values = clip.interleaved(range)
            for i in 0..<range.count {
                let first = i * clip.channelCount
                let audible = (first..<(first + clip.channelCount)).contains { abs(values[$0]) >= threshold }
                let frame = start + i
                if audible {
                    if audibleStart == nil { audibleStart = frame }
                    audibleEnd = frame + 1
                    endSilence(at: frame)
                } else if silenceStart == nil { silenceStart = frame }
            }
        }
        if trimEndsOnly {
            let edge = settings["edges"] ?? 0
            guard let first = audibleStart, let end = audibleEnd else {
                let remaining = min(clip.frameCount, keep)
                return clip.sliced(edge == 1 ? (clip.frameCount - remaining)..<clip.frameCount : 0..<remaining)
            }
            let lower = edge == 2 ? 0 : max(0, first - keep)
            let upper = edge == 1 ? clip.frameCount : end + min(keep, clip.frameCount - end)
            return clip.sliced(lower..<upper)
        }
        endSilence(at: clip.frameCount)
        if keepFrom < clip.frameCount { retained.append(keepFrom..<clip.frameCount) }
        // Build the edit from source ranges first. The recorded blends then run in the shortened
        // clip's coordinate space.
        let shortened = try clip.keeping(retained)
        guard !blends.isEmpty else { return shortened }
        var cursor = 0
        return try shortened.processing { samples, first in
            let channels = clip.channelCount, end = first + samples.count / channels
            while cursor < blends.count {
                let blend = blends[cursor], at = max(first, blend.start), until = min(end, blend.start + blend.count)
                if until <= at { break }
                let offset = at - blend.start, count = until - at
                let l = blend.left + offset, r = blend.right + offset
                let left = clip.interleaved(l..<(l + count)), right = clip.interleaved(r..<(r + count))
                for j in 0..<count {
                    let t = blend.count < 2 ? 0.5 : Double(offset + j) / Double(blend.count - 1)
                    for ch in 0..<channels {
                        samples[(at - first + j) * channels + ch] = (1 - t) * left[j * channels + ch] + t * right[j * channels + ch]
                    }
                }
                if until < blend.start + blend.count { break }
                cursor += 1
            }
        }
    }

    static func removeImpulses(_ clip: AudioClip, threshold: Double, tolerance: Double = 500) throws -> AudioClip {
        guard clip.frameCount >= 5 else { return clip }
        let limit = pow(10, threshold / 20)
        return try clip.processing { values, first in
            let frames = values.count / clip.channelCount
            let from = max(0, first - 2), to = min(clip.frameCount, first + frames + 2)
            let source = clip.interleaved(from..<to)
            for local in 0..<frames {
                let frame = first + local
                guard frame >= 2, frame + 2 < clip.frameCount else { continue }
                for ch in 0..<clip.channelCount {
                    let stride = clip.channelCount, base = (frame - from) * stride + ch
                    let older = source[base - 2 * stride], left = source[base - stride]
                    let right = source[base + stride], newer = source[base + 2 * stride]
                    let predicted = (left + right) / 2
                    let neighborhood = max(abs(left - older), abs(newer - right), abs(right - left) / 2)
                    if abs(source[base] - predicted) > max(limit, tolerance / 100 * neighborhood) {
                        values[local * stride + ch] = predicted
                    }
                }
            }
        }
    }
}
