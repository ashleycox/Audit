import Foundation

enum AdvancedDynamics {
    static func process(_ effect: CatalogEffect, clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        switch effect {
        case .dynamics:
            let curve = try EffectEnvelope.dynamics.read(settings)
            return try clip.processing { values, _ in
                for i in values.indices where values[i].isFinite {
                    values[i] = curve.value(at: values[i] * 100, extrapolate: true) / 100
                }
            }
        case .multichannel:
            let count = clip.channelCount
            let routes = (0..<count).map { destination in
                (0..<count).compactMap { source -> (Int, Double)? in
                    let gain = settings["mix_\(destination)_\(source)"]! / 100
                    return gain == 0 ? nil : (source, gain)
                }
            }
            return try clip.processing { values, _ in
                var channels = [Double](repeating: 0, count: count)
                for i in stride(from: 0, to: values.count, by: count) {
                    // Preserve the complete input frame before mixing in place. Otherwise a route
                    // into an earlier destination could change the source seen by another
                    // destination.
                    for ch in 0..<count { channels[ch] = values[i + ch] }
                    for dst in 0..<count {
                        values[i + dst] = routes[dst].reduce(0.0) { $0 + channels[$1.0] * $1.1 }
                    }
                }
            }
        case .multiband: return try multiband(clip, settings: settings)
        default: throw AudioEditError.invalidParameter
        }
    }

    static func compress(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        switch settings["compressMode"] {
        case 0: try compressRatio(clip, threshold: settings["threshold"]!, settings: settings)
        case 3: try limit(clip, settings: settings)
        default: try multiply(clip, settings: settings)
        }
    }

    static func compressRatio(_ clip: AudioClip, threshold: Double, settings: [String: Double]) throws -> AudioClip {
        let mix = settings["dynamicsMix"]! / 100, dry = 1 - mix
        let ratio = settings["ratio"]!, outputGain = settings["gain"]!
        if mix == 0 || (ratio == 1 && outputGain == 0) { return clip }
        let makeup = pow(10, outputGain / 20)
        if ratio == 1 {
            let gain = dry + mix * makeup
            return try clip.processing { samples, _ in
                for index in samples.indices { samples[index] *= gain }
            }
        }
        let slope = 1 / ratio - 1, knee = settings["knee"]!
        let channels = clip.channelCount, independent = settings["independent"] == 1
        // RMS tracking smooths power separately, then uses the largest channel envelope in linked
        // mode. Peak-linked mode can take the largest sample before smoothing.
        let rms = settings["detector"] == 1, logarithmicScale = rms ? 10.0 : 20.0
        let detectors = independent || rms ? channels : 1
        let attack = timeCoefficient(milliseconds: settings["attack"]!, rate: clip.sampleRate)
        let release = timeCoefficient(milliseconds: settings["release"]!, rate: clip.sampleRate)
        let kneeStart = pow(10, (threshold - knee / 2) / logarithmicScale)
        let wetMakeup = mix * makeup, exponent = slope * logarithmicScale / 20
        var envelope = [Double](repeating: 0, count: detectors)
        func gain(at level: Double) -> Double {
            guard level > kneeStart else { return dry + wetMakeup }
            if knee == 0 { return dry + wetMakeup * pow(kneeStart / level, -exponent) }
            let distance = logarithmicScale * log10(level) - threshold
            return dry + wetMakeup * pow(10, slope * activeDistance(distance, knee: knee) / 20)
        }
        return try clip.processing { samples, _ in
            for offset in stride(from: 0, to: samples.count, by: channels) {
                var linkedLevel = 0.0
                for detector in 0..<detectors {
                    let magnitude = detectors == 1 ? peak(samples, at: offset, channels: channels) : abs(samples[offset + detector])
                    let level = rms ? magnitude * magnitude : magnitude
                    if level.isFinite {
                        let coefficient = level > envelope[detector] ? attack : release
                        envelope[detector] = coefficient * envelope[detector] + (1 - coefficient) * level
                    }
                    if independent {
                        samples[offset + detector] *= gain(at: envelope[detector])
                    } else {
                        linkedLevel = max(linkedLevel, envelope[detector])
                    }
                }
                if !independent {
                    let multiplier = gain(at: linkedLevel)
                    for channel in 0..<channels { samples[offset + channel] *= multiplier }
                }
            }
        }
    }

    private static func multiply(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let channels = clip.channelCount, independent = settings["independent"] == 1
        let boostLoud = settings["compressMode"] == 1
        let multiplier = settings["multiplier"]!, makeup = settings["gain"]!
        let mix = settings["dynamicsMix"]! / 100, dry = 1 - mix
        if mix == 0 || (multiplier == 0 && makeup == 0) { return clip }
        let attackFrames = Int((clip.sampleRate * settings["attack"]! / 1000).rounded())
        let releaseFrames = Int((clip.sampleRate * settings["release"]! / 1000).rounded())
        let attackStep = 1 / Double(max(1, attackFrames)), releaseStep = 1 / Double(max(1, releaseFrames))
        let detectors = independent ? channels : 1
        var envelope = [Double](repeating: 0, count: detectors), active = [Int](repeating: 0, count: detectors)
        let lookahead = settings["anticipate"] == 1 ? min(attackFrames, clip.frameCount) : 0
        let threshold = pow(10, settings["threshold"]! / 20), smooth = settings["smooth"] == 1
        let unityGain = dry + mix * pow(10, makeup / 20), multipliedGain = dry + mix * pow(10, (multiplier + makeup) / 20)
        func triggered(_ samples: [Double], at offset: Int, detector: Int) -> Bool {
            let level = independent ? abs(samples[offset + detector]) : peak(samples, at: offset, channels: channels)
            return boostLoud ? level >= threshold : level < threshold
        }
        // Count threshold crossings in the lookahead window as it advances.
        let block = max(1, min(8192, 65536 / channels))
        for start in stride(from: 0, to: lookahead, by: block) {
            try Task.checkCancellation()
            let chunk = clip.interleaved(start..<(start + min(block, lookahead - start)))
            for offset in stride(from: 0, to: chunk.count, by: channels) {
                for detector in 0..<detectors where triggered(chunk, at: offset, detector: detector) { active[detector] += 1 }
            }
        }
        return try clip.processing { samples, first in
            let frames = samples.count / channels
            let ahead = min(clip.frameCount, first + lookahead)
            let future = lookahead > 0 ? clip.interleaved(ahead..<(ahead + min(frames, clip.frameCount - ahead))) : []
            for offset in stride(from: 0, to: samples.count, by: channels) {
                for detector in 0..<detectors {
                    if offset < future.count && triggered(future, at: offset, detector: detector) { active[detector] += 1 }
                    let crossed = triggered(samples, at: offset, detector: detector)
                    let on = lookahead == 0 ? crossed : active[detector] > 0
                    if lookahead > 0 && crossed { active[detector] -= 1 }
                    envelope[detector] = on ? min(1, envelope[detector] + attackStep) : max(0, envelope[detector] - releaseStep)
                    let progress = envelope[detector]
                    let gain: Double
                    switch progress {
                    case 0: gain = unityGain
                    case 1: gain = multipliedGain
                    default:
                        let shaped = smooth ? progress * progress * (3 - 2 * progress) : progress
                        gain = dry + mix * pow(10, (multiplier * shaped + makeup) / 20)
                    }
                    if independent { samples[offset + detector] *= gain }
                    else { for channel in 0..<channels { samples[offset + channel] *= gain } }
                }
            }
        }
    }

    private static func limit(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let channels = clip.channelCount, independent = settings["independent"] == 1
        let detectors = independent ? channels : 1
        let ceiling = pow(10, settings["threshold"]! / 20)
        let release = timeCoefficient(milliseconds: settings["release"]!, rate: clip.sampleRate)
        var gain = [Double](repeating: 1, count: detectors)
        return try clip.processing { samples, _ in
            for offset in stride(from: 0, to: samples.count, by: channels) {
                for detector in 0..<detectors {
                    let level = independent ? abs(samples[offset + detector]) : peak(samples, at: offset, channels: channels)
                    let upperBound = level.isFinite && level > ceiling ? ceiling / level : 1
                    gain[detector] = min(upperBound, 1 - release * (1 - gain[detector]))
                    if independent { samples[offset + detector] *= gain[detector] }
                    else { for channel in 0..<channels { samples[offset + channel] *= gain[detector] } }
                }
            }
        }
    }

    private static func timeCoefficient(milliseconds: Double, rate: Double) -> Double {
        milliseconds == 0 ? 0 : exp(-1000 / (rate * milliseconds))
    }

    private static func peak(_ samples: [Double], at offset: Int, channels: Int) -> Double {
        var peak = 0.0
        for index in offset..<(offset + channels) {
            let magnitude = abs(samples[index])
            if magnitude.isFinite { peak = max(peak, magnitude) }
        }
        return peak
    }

    private static func activeDistance(_ distance: Double, knee: Double) -> Double {
        if knee == 0 || distance >= knee / 2 { return max(0, distance) }
        if distance <= -knee / 2 { return 0 }
        let intoKnee = distance + knee / 2
        return intoKnee * intoKnee / (2 * knee)
    }

    /// Two cascaded Butterworth stages per branch form a fourth-order
    /// Linkwitz–Riley crossover. Align the low band through the upper all-pass.
    private struct Split {
        var lp1: Biquad, lp2: Biquad, hp1: Biquad, hp2: Biquad
        init(_ frequency: Double, rate: Double) {
            let w = 2 * .pi * frequency / rate, c = cos(w), alpha = sin(w) / sqrt(2.0)
            let low = (1 - c) / 2, high = (1 + c) / 2
            lp1 = Biquad(low, low * 2, low, 1 + alpha, -2 * c, 1 - alpha); lp2 = lp1
            hp1 = Biquad(high, -2 * high, high, 1 + alpha, -2 * c, 1 - alpha); hp2 = hp1
        }
        mutating func process(_ x: Double) -> (low: Double, high: Double) {
            let l = lp1.process(x), h = hp1.process(x)
            return (lp2.process(l), hp2.process(h))
        }

        /// The fourth-order low-pass and high-pass branches sum to this
        /// second-order all-pass, so phase alignment needs only one biquad.
        static func phaseAlignment(_ frequency: Double, rate: Double) -> Biquad {
            let w = 2 * .pi * frequency / rate, alpha = sin(w) / sqrt(2.0), a1 = -2 * cos(w)
            return Biquad(1 - alpha, a1, 1 + alpha, 1 + alpha, a1, 1 - alpha)
        }
    }

    private struct Band {
        let below: Bool, isGate: Bool
        let threshold: Double, knee: Double, start: Double, makeup: Double, reduction: Double
        let attack: Double, release: Double, mix: Double
        var hasDynamics: Bool { reduction != 0 }
        var isNeutral: Bool { !hasDynamics && makeup == 1 }
        var steadyGain: Double { 1 - mix + mix * makeup }

        init(_ name: String, settings: [String: Double], rate: Double, mix: Double) {
            let enabled = settings[name + "Enabled"] == 1
            let mode = Int(settings[name + "Mode"]!), ratio = settings[name + "Ratio"]!
            below = mode == 1 || mode == 3
            isGate = mode == 3
            threshold = settings[name + "Threshold"]!
            knee = settings[name + "Knee"]!
            start = pow(10, (threshold + (below ? knee / 2 : -knee / 2)) / 20)
            makeup = enabled ? pow(10, settings[name + "Gain"]! / 20) : 1
            self.mix = mix
            if enabled {
                reduction = switch mode {
                case 1: ratio - 1
                case 2: 1
                case 3: 120 / max(1, knee)
                default: 1 - 1 / ratio
                }
            } else { reduction = 0 }
            let individual = settings["perBandTiming"] == 1
            attack = timeCoefficient(milliseconds: settings[individual ? name + "Attack" : "attack"]!, rate: rate)
            release = timeCoefficient(milliseconds: settings[individual ? name + "Release" : "release"]!, rate: rate)
        }

        func multiplier(peak: Double, envelope: inout Double) -> Double {
            let coefficient = peak > envelope ? attack : release
            envelope = coefficient * envelope + (1 - coefficient) * peak
            guard below ? envelope < start : envelope > start else { return steadyGain }
            let db = 20 * log10(max(1e-15, envelope))
            let distance = below ? threshold - db : db - threshold
            let attenuation = activeDistance(distance, knee: knee) * reduction
            return 1 - mix + mix * makeup * pow(10, -(isGate ? min(120, attenuation) : attenuation) / 20)
        }
    }

    private static func multiband(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        var frequencies = [settings["low"]!, settings["high"]!], names = ["low", "mid", "high"]
        if settings["activeBands"] == 4 { frequencies.append(settings["upperSplit"]!); names.append("upper") }
        guard zip(frequencies, frequencies.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw AudioEditError.invalidParameter
        }
        // A preset may include ultrasonic crossovers. Merge those empty
        // upper bands without imposing an invalid biquad on lower-rate files.
        while let last = frequencies.last, last >= clip.sampleRate / 2 { frequencies.removeLast(); names.removeLast() }
        let mix = settings["dynamicsMix"]! / 100
        if mix == 0 { return clip }
        let bands = names.map { Band($0, settings: settings, rate: clip.sampleRate, mix: mix) }, channels = clip.channelCount
        if bands.allSatisfy(\.isNeutral) { return clip }
        let independent = settings["independent"] == 1
        var splits = frequencies.map { Array(repeating: Split($0, rate: clip.sampleRate), count: channels) }
        // Every earlier branch needs the phase shift of each later crossover.
        var allpass = frequencies.enumerated().map { index, hz in
            Array(repeating: Array(repeating: Split.phaseAlignment(hz, rate: clip.sampleRate), count: channels), count: index)
        }
        var envelopes = Array(repeating: [Double](repeating: 0, count: independent ? channels : 1), count: bands.count)
        var values = Array(repeating: [Double](repeating: 0, count: channels), count: bands.count)
        return try clip.processing { samples, _ in
            for i in stride(from: 0, to: samples.count, by: channels) {
                for ch in 0..<channels {
                    var rest = samples[i + ch]
                    for stage in frequencies.indices {
                        let split = splits[stage][ch].process(rest)
                        values[stage][ch] = split.low
                        rest = split.high
                        for earlier in 0..<stage {
                            values[earlier][ch] = allpass[stage][earlier][ch].process(values[earlier][ch])
                        }
                    }
                    values[bands.count - 1][ch] = rest
                    samples[i + ch] = 0
                }
                for j in bands.indices {
                    if !bands[j].hasDynamics {
                        let gain = bands[j].steadyGain
                        for ch in 0..<channels { samples[i + ch] += values[j][ch] * gain }
                    } else if independent {
                        for ch in 0..<channels {
                            let gain = bands[j].multiplier(peak: abs(values[j][ch]), envelope: &envelopes[j][ch])
                            samples[i + ch] += values[j][ch] * gain
                        }
                    } else {
                        let peak = peak(values[j], at: 0, channels: channels)
                        let gain = bands[j].multiplier(peak: peak, envelope: &envelopes[j][0])
                        for ch in 0..<channels { samples[i + ch] += values[j][ch] * gain }
                    }
                }
            }
        }
    }
}
