import Foundation

enum WaveformProcessors {
    static func render(_ effect: CatalogEffect, clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        switch effect {
        case .autoGain:
            let ceiling = pow(10, settings["maximum"]! / 20), peakTarget = pow(10, settings["target"]! / 20)
            let response = settings["response"]!, silence = settings["silence"]!
            let release = response > 0 ? exp(-1 / (clip.sampleRate * response / 1000)) : 0
            let floor = silence <= -160 ? 0 : pow(10, silence / 20)
            let update = Int((clip.sampleRate * settings["interval"]! / 1000).rounded())
            var envelope = peakTarget, gain = 1.0, target = 1.0
            return try clip.processing { values, first in
                for start in stride(from: 0, to: values.count, by: clip.channelCount) {
                    let indices = start..<(start + clip.channelCount)
                    if update > 0 {
                        let frame = first + start / clip.channelCount
                        // Fixed-interval Auto Gain updates on the selection timeline, independent
                        // of how the sample store divides the render into blocks.
                        if frame.isMultiple(of: update) {
                            let end = frame + min(update, clip.frameCount - frame)
                            var peak = 0.0
                            for at in stride(from: frame, to: end, by: 8192) {
                                try Task.checkCancellation()
                                for sample in clip.interleaved(at..<(at + min(8192, end - at))) { peak = max(peak, abs(sample)) }
                            }
                            if peak >= floor { target = min(ceiling, peakTarget / max(1e-15, peak)) }
                        }
                        gain = release * gain + (1 - release) * target
                    } else {
                        let peak = indices.reduce(0.0) { max($0, abs(values[$1])) }
                        if peak >= floor {
                            envelope = max(peak, envelope * release)
                            target = min(ceiling, peakTarget / max(1e-15, envelope))
                            gain = target < gain ? target : release * gain + (1 - release) * target
                        }
                    }
                    for i in indices { values[i] *= gain }
                }
            }
        case .shapeVolume:
            let gainCurve = try EffectEnvelope.volume.read(settings)
            let amplitude = settings["shapeLaw"] == 0
            let curve = amplitude ? EffectCurve(points: gainCurve.points.map {
                EnvelopePoint($0.x, $0.y <= -160 ? 0 : pow(10, $0.y / 20))
            }, logarithmic: false) : gainCurve
            let last = Double(max(1, clip.frameCount - 1))
            return try clip.processing { values, start in
                for i in 0..<(values.count / clip.channelCount) {
                    let value = curve.value(at: 100 * Double(start + i) / last)
                    let gain = amplitude ? value : (value <= -160 ? 0 : pow(10, value / 20))
                    for ch in 0..<clip.channelCount { values[i * clip.channelCount + ch] *= gain }
                }
            }
        case .maxMatch:
            guard clip.channelCount == 2 else { throw AudioEditError.unsupportedEncoding("MaxMatch requires stereo audio.") }
            var power = [Double](repeating: 0, count: 2), peak = power
            for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
                try Task.checkCancellation()
                let samples = clip.interleaved(start..<min(start + 8_192, clip.frameCount))
                for i in samples.indices {
                    let channel = i % 2
                    power[channel] += samples[i] * samples[i]
                    peak[channel] = max(peak[channel], abs(samples[i]))
                }
            }
            let maximum = max(power[0], power[1])
            guard maximum > 0 else { return clip }
            let relative = power.map { $0 > 0 ? sqrt(maximum / $0) : 0 }
            let limit = max(peak[0] * relative[0], peak[1] * relative[1])
            return try clip.processing { samples, _ in
                for i in samples.indices { samples[i] *= relative[i % 2] / limit }
            }
        case .interpolate:
            guard clip.frameCount > 2 else { return clip }
            let first = clip.interleaved(0..<1)
            let end = clip.interleaved((clip.frameCount - 1)..<clip.frameCount)
            let last = Double(clip.frameCount - 1)
            return try clip.processing { values, start in
                for i in values.indices {
                    let channel = i % clip.channelCount
                    let t = Double(start + i / clip.channelCount) / last
                    values[i] = first[channel] + (end[channel] - first[channel]) * t
                }
            }
        case .offset:
            let delta = (0..<clip.channelCount).map { ch in (settings["separateOffsets"] == 1 ? settings["offset.\(ch)"]! : settings["offset"]!) / 100 }
            if delta.allSatisfy({ $0 == 0 }) { return clip }
            return try clip.processing { values, _ in for i in values.indices { values[i] += delta[i % delta.count] } }
        case .smoother:
            let length = settings["sampleLength"] == 1 ? Int(settings["length"]!.rounded()) : 2 * Int(settings["radius"]!.rounded()) + 1
            let before = (length - 1) / 2, after = length - 1 - before, gain = pow(10, settings["outputGain"]! / 20)
            return try clip.processing { values, first in
                let frames = values.count / clip.channelCount
                // Include source samples beyond the edges of each processed block so the averaging
                // window crosses block boundaries. Shorten the window only at the clip's ends.
                let left = max(0, first - before), right = min(clip.frameCount, first + frames + after)
                let source = clip.interleaved(left..<right)
                var running = [Double](repeating: 0, count: clip.channelCount)
                var from = left, to = left
                for i in 0..<frames {
                    let lower = max(left, first + i - before), upper = min(right, first + i + after + 1)
                    while to < upper {
                        for ch in running.indices { running[ch] += source[(to - left) * clip.channelCount + ch] }
                        to += 1
                    }
                    while from < lower {
                        for ch in running.indices { running[ch] -= source[(from - left) * clip.channelCount + ch] }
                        from += 1
                    }
                    for ch in running.indices { values[i * clip.channelCount + ch] = gain * running[ch] / Double(to - from) }
                }
            }
        default: throw AudioEditError.invalidParameter
        }
    }
}
