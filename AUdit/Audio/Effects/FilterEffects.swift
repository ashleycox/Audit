import Accelerate
import Foundation

enum ParametricFilterShape: Int, CaseIterable {
    case bell, lowShelf, highShelf, lowCut, highCut, notch

    init(setting: Double?) {
        self = setting.flatMap(Int.init(exactly:)).flatMap(Self.init(rawValue:)) ?? .bell
    }

    var label: String {
        switch self {
        case .bell: "Bell"
        case .lowShelf: "Low shelf"
        case .highShelf: "High shelf"
        case .lowCut: "Low cut"
        case .highCut: "High cut"
        case .notch: "Notch"
        }
    }

    var isShelf: Bool { self == .lowShelf || self == .highShelf }
    var usesGain: Bool { self == .bell || isShelf }
    var usesWidth: Bool { self == .bell || self == .notch }
}

struct Biquad {
    var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    private var z1: Double = 0, z2: Double = 0

    init(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0
        self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    func magnitude(at radians: Double) -> Double {
        let c1 = cos(radians), s1 = sin(radians), c2 = cos(2 * radians), s2 = sin(2 * radians)
        let numerator = hypot(b0 + b1 * c1 + b2 * c2, b1 * s1 + b2 * s2)
        let denominator = hypot(1 + a1 * c1 + a2 * c2, a1 * s1 + a2 * s2)
        return numerator / denominator
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

enum FilterEffects {
    static func equalizerStages(rate: Double, effect: CatalogEffect, settings: [String: Double]) throws -> [Biquad] {
        if effect == .equalizer {
            let reference = settings["equalizerLayout"] == 1
            let bands = reference ? CatalogEffect.referenceEQBands : CatalogEffect.eqBands
            return try bands.compactMap { band in
                let gain = settings[(reference ? "eq7_" : "band_") + String(band)]!
                guard Double(band) < rate / 2, gain != 0 else { return nil }
                return try parametricFilter(rate: rate, frequency: Double(band), shape: .bell, q: 1.414, gain: gain)
            }
        }
        if effect == .parametric {
            return try (0..<Int(settings["bandCount"]!)).compactMap { i in
                let prefix = i == 0 ? "" : "eq.\(i)."
                let shape = ParametricFilterShape(setting: settings[prefix + "filterShape"])
                let gain = settings[prefix + "gain"]!
                guard settings[prefix + "enabled"] != 0, !shape.usesGain || gain != 0 else { return nil }
                let width = shape.usesWidth && settings["widthUnits"] == 1 ? settings[prefix + "width"] : nil
                return try parametricFilter(rate: rate, frequency: settings[prefix + "frequency"]!, shape: shape,
                                            q: settings[prefix + "q"]!, gain: gain, width: width,
                                            shelfSlope: settings[prefix + "shelfSlope"] ?? 1)
            }
        }
        let frequency = settings["frequency"]!
        if effect == .bandstop {
            return [try parametricFilter(rate: rate, frequency: frequency, shape: .notch, q: settings["q"]!, gain: 0)]
        }
        try validateFrequency(frequency, rate: rate)
        let angle = 2 * Double.pi * frequency / rate
        let alpha = sin(angle) / (2 * settings["q"]!)
        return [Biquad(alpha, 0, -alpha, 1 + alpha, -2 * cos(angle), 1 - alpha)]
    }

    private static func validateFrequency(_ frequency: Double, rate: Double) throws {
        guard frequency > 0, frequency < rate / 2 else {
            throw AudioEditError.unsupportedEncoding("Filter frequency must be below half the audio sample rate.")
        }
    }

    private static func parametricFilter(rate: Double, frequency: Double, shape: ParametricFilterShape,
                                         q: Double, gain: Double, width: Double? = nil, shelfSlope: Double = 1) throws -> Biquad {
        try validateFrequency(frequency, rate: rate)
        let angle = 2 * Double.pi * frequency / rate
        let cosine = cos(angle)
        let sine = sin(angle)
        let alpha: Double
        if let width {
            guard width < rate / 2 else {
                throw AudioEditError.unsupportedEncoding("Filter bandwidth must be below half the audio sample rate.")
            }
            // The bilinear transform maps the difference of the two edge angles to the digital bandwidth.
            alpha = tan(.pi * width / rate)
        } else {
            alpha = sine / (2 * q)
        }
        switch shape {
        case .bell:
            let a = pow(10, gain / 40)
            return Biquad(1 + alpha * a, -2 * cosine, 1 - alpha * a, 1 + alpha / a, -2 * cosine, 1 - alpha / a)
        case .notch:
            return Biquad(1, -2 * cosine, 1, 1 + alpha, -2 * cosine, 1 - alpha)
        case .lowCut, .highCut:
            let highpass = shape == .lowCut
            let b0 = 0.5 * (highpass ? 1 + cosine : 1 - cosine)
            return Biquad(b0, (highpass ? -2 : 2) * b0, b0, 1 + alpha, -2 * cosine, 1 - alpha)
        case .lowShelf, .highShelf:
            // Robert Bristow-Johnson's Audio EQ Cookbook shelf coefficients.
            let a = pow(10, gain / 40)
            let sum = a + 1
            let difference = a - 1
            let slope = sine * sqrt((a * a + 1) * (1 / shelfSlope - 1) + 2 * a)
            if shape == .lowShelf {
                return Biquad(a * (sum - difference * cosine + slope),
                              2 * a * (difference - sum * cosine),
                              a * (sum - difference * cosine - slope),
                              sum + difference * cosine + slope, -2 * (difference + sum * cosine),
                              sum + difference * cosine - slope)
            }
            return Biquad(a * (sum + difference * cosine + slope),
                          -2 * a * (difference + sum * cosine),
                          a * (sum + difference * cosine - slope),
                          sum - difference * cosine + slope, 2 * (difference - sum * cosine),
                          sum - difference * cosine - slope)
        }
    }

    // The response inspector and renderer can each create an independent filter instance with the
    // same cascade and makeup gain.
    struct EqualizerChannel {
        var stages: [Biquad]
        let master: Double

        mutating func process(_ input: Double) -> Double {
            var output = input
            for i in stages.indices { output = stages[i].process(output) }
            return output * master
        }
    }

    static func equalize(_ clip: AudioClip, effect: CatalogEffect, settings: [String: Double]) throws -> AudioClip {
        let coefficients = try equalizerStages(rate: clip.sampleRate, effect: effect, settings: settings)
        let gain = effect == .equalizer || effect == .parametric ? settings["master"] ?? 0 : 0
        return try apply(coefficients, to: clip, gainDB: gain)
    }

    private static func apply(_ stages: [Biquad], to clip: AudioClip, gainDB: Double = 0) throws -> AudioClip {
        guard !stages.isEmpty else { return gainDB == 0 ? clip : try AudioEffects.gain(clip, decibels: gainDB) }
        let channels = clip.channelCount
        let initial = [Double](repeating: 0, count: 5 * stages.count * channels)
        guard let setup = vDSP_biquadm_CreateSetupD(initial, vDSP_Length(stages.count), vDSP_Length(channels)) else {
            throw AudioEditError.invalidFormat
        }
        defer { vDSP_biquadm_DestroySetupD(setup) }
        for (section, stage) in stages.enumerated() {
            let coefficients = [stage.b0, stage.b1, stage.b2, stage.a1, stage.a2]
            for channel in 0..<channels {
                vDSP_biquadm_SetCoefficientsDoubleD(setup, coefficients, vDSP_Length(section), vDSP_Length(channel), 1, 1)
            }
        }
        var output: [Double] = []
        var level = pow(10, gainDB / 20)
        return try clip.processing { samples, _ in
            let count = samples.count
            if output.count != count { output = [Double](repeating: 0, count: count) }
            let frames = vDSP_Length(count / channels), stride = vDSP_Stride(channels)
            samples.withUnsafeBufferPointer { input in
                output.withUnsafeMutableBufferPointer { result in
                    let destination = result.baseAddress!
                    withUnsafeTemporaryAllocation(of: UnsafePointer<Double>.self, capacity: channels) { sources in
                        withUnsafeTemporaryAllocation(of: UnsafeMutablePointer<Double>.self, capacity: channels) { targets in
                            for channel in 0..<channels {
                                sources[channel] = input.baseAddress! + channel
                                targets[channel] = destination + channel
                            }
                            vDSP_biquadmD(setup, sources.baseAddress!, stride, targets.baseAddress!, stride, frames)
                        }
                    }
                    if gainDB != 0 {
                        vDSP_vsmulD(destination, 1, &level, destination, 1, vDSP_Length(count))
                    }
                }
            }
            swap(&samples, &output)
        }
    }

    static func cascade(_ clip: AudioClip, highpass: Bool, settings: [String: Double],
                        firstOrder: Bool = false) throws -> AudioClip {
        let sections = Int(settings[firstOrder ? "poles" : "sections"]!)
        let rate = clip.sampleRate
        let cutoff = settings["value"]!
        let end = settings["sweep"] == 1 ? settings["toCutoff"]! : cutoff
        var frequency = Sweep(start: cutoff, end: end, frames: clip.frameCount)
        let halfPower = sqrt(expm1(log(2) / Double(sections)))
        let inverseQ = (0..<sections).map { cos(Double(2 * $0 + 1) * .pi / Double(4 * sections)) }

        func update(_ hz: Double, stages: inout [Biquad]) {
            let normalized = min(0.499, hz / rate)
            if !firstOrder {
                let angle = 2 * .pi * normalized
                let sine = sin(angle), cosine = cos(angle)
                let b0 = 0.5 * (highpass ? 1 + cosine : 1 - cosine)
                for section in stages.indices {
                    let alpha = sine * inverseQ[section]
                    stages[section] = Biquad(b0, (highpass ? -2 : 2) * b0, b0, 1 + alpha, -2 * cosine, 1 - alpha)
                }
            } else {
                let warped = tan(.pi * normalized) * (highpass ? halfPower : 1 / halfPower)
                let b0 = highpass ? 1 : warped
                stages[0] = Biquad(b0, highpass ? -b0 : b0, 0, 1 + warped, warped - 1, 0)
            }
        }
        let repeats = firstOrder ? sections : 1
        var stages = [Biquad](repeating: Biquad(1, 0, 0, 1, 0, 0), count: firstOrder ? 1 : sections)
        update(cutoff, stages: &stages)
        guard cutoff != end else {
            return try apply(firstOrder ? [Biquad](repeating: stages[0], count: repeats) : stages, to: clip)
        }
        return try sweep(clip, stages: stages, repeats: repeats) { frame, coefficients in
            update(frequency.at(frame), stages: &coefficients)
        }
    }

    private struct Sweep {
        let start: Double
        let end: Double
        let last: Int
        let logarithmicStep: Double
        let step: Double
        var current: Double

        init(start: Double, end: Double, frames: Int) {
            self.start = start
            self.end = end
            last = max(1, frames - 1)
            logarithmicStep = log(end / start) / Double(last)
            step = exp(logarithmicStep)
            current = start
        }

        mutating func at(_ frame: Int) -> Double {
            if frame == last {
                current = end
            // Recalculate the logarithmic sweep periodically to bound accumulated rounding error.
            // The final frame uses the exact requested end frequency.
            } else if frame.isMultiple(of: 1024) {
                current = start * exp(logarithmicStep * Double(frame))
            } else {
                current *= step
            }
            return current
        }
    }

    private static func sweep(_ clip: AudioClip, stages initial: [Biquad], repeats: Int,
                              update: (Int, inout [Biquad]) -> Void) throws -> AudioClip {
        let channels = clip.channelCount
        var stages = initial
        var first = [Double](repeating: 0, count: stages.count * repeats * channels)
        var second = first
        return try clip.processing { samples, start in
            for offset in stride(from: 0, to: samples.count, by: channels) {
                // Update coefficients using the absolute frame in the selection. Keeping filter
                // history across coefficient changes avoids restarting the cascade each sample.
                update(start + offset / channels, &stages)
                var state = 0
                for stage in stages {
                    for _ in 0..<repeats {
                        for channel in 0..<channels {
                            let index = offset + channel
                            let input = samples[index]
                            let output = stage.b0 * input + first[state]
                            first[state] = stage.b1 * input - stage.a1 * output + second[state]
                            second[state] = stage.b2 * input - stage.a2 * output
                            samples[index] = output
                            state += 1
                        }
                    }
                }
            }
        }
    }

    static func bandFilter(_ clip: AudioClip, stop: Bool, settings: [String: Double]) throws -> AudioClip {
        let low = settings["fromHz"]!, high = settings["toHz"]!
        let sweepEnabled = settings["sweep"] == 1
        let endLow = sweepEnabled ? settings["endFromHz"]! : low
        let endHigh = sweepEnabled ? settings["endToHz"]! : high
        guard low < high, endLow < endHigh else { throw AudioEditError.invalidParameter }
        let rate = clip.sampleRate
        try validateFrequency(max(high, endHigh), rate: rate)
        let sections = Int(settings["sections"]!)
        // Give the full cascade half-power edges at the requested frequencies.
        let halfPower = sqrt(expm1(log(2) / Double(sections)))
        let bandwidthScale = stop ? halfPower : 1 / halfPower
        func filter(low: Double, high: Double) -> Biquad {
            let warpedLow = tan(.pi * low / rate)
            let warpedHigh = tan(.pi * high / rate)
            let centreSquared = warpedLow * warpedHigh
            let width = (warpedHigh - warpedLow) * bandwidthScale
            let sum = 1 + centreSquared
            let difference = 2 * (centreSquared - 1)
            if stop {
                return Biquad(sum, difference, sum, sum + width, difference, sum - width)
            }
            return Biquad(width, 0, -width, sum + width, difference, sum - width)
        }
        let initial = filter(low: low, high: high)
        guard low != endLow || high != endHigh else {
            return try apply([Biquad](repeating: initial, count: sections), to: clip)
        }
        var from = Sweep(start: low, end: endLow, frames: clip.frameCount)
        var to = Sweep(start: high, end: endHigh, frames: clip.frameCount)
        return try sweep(clip, stages: [initial], repeats: sections) { frame, coefficients in
            coefficients[0] = filter(low: from.at(frame), high: to.at(frame))
        }
    }

    static func mix(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        guard clip.channelCount == 2 else { throw AudioEditError.unsupportedEncoding("Channel Mixer requires stereo audio.") }
        let ll = settings["ll"]! / 100, rl = settings["rl"]! / 100
        let lr = settings["lr"]! / 100, rr = settings["rr"]! / 100
        return try clip.processing { samples, _ in
            for i in stride(from: 0, to: samples.count, by: 2) {
                let left = samples[i], right = samples[i + 1]
                samples[i] = left * ll + right * rl
                samples[i + 1] = left * lr + right * rr
            }
        }
    }

    static func flange(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let base = clip.sampleRate * settings["baseDelay"]! / 1000
        let depth = clip.sampleRate * settings["depth"]! / 1_000
        let length = Int(ceil(base + depth)) + 2
        let feedback = settings["feedback"]! / 100, wet = settings["mix"]! / 100
        let phaseStep = 2 * Double.pi * settings["speed"]! / clip.sampleRate
        let volume = settings["tremolo"]! / 100, volumeStep = 2 * Double.pi * settings["tremoloRate"]! / clip.sampleRate
        let dryGain = settings["separateMix"] == 1 ? settings["dryMix"]! / 100 : 1 - wet
        let triangle = settings["waveShape"] == 1, triangleVolume = settings["tremoloShape"] == 1
        let stereo = settings["stereoSweep"] == 1
        func lfo(_ radians: Double, triangle: Bool) -> Double {
            let sine = sin(radians)
            return triangle ? (2 / Double.pi) * asin(sine) : sine
        }
        guard length <= 16_777_216 / clip.channelCount else { throw AudioEditError.invalidFormat }
        var delay = Array(repeating: [Double](repeating: 0, count: length), count: clip.channelCount)
        var write = 0
        return try clip.processing { samples, first in
            for frame in 0..<(samples.count / clip.channelCount) {
                let t = Double(first + frame), sweep = lfo(phaseStep * t, triangle: triangle)
                let tremolo = volume == 0 ? 0 : lfo(volumeStep * t, triangle: triangleVolume)
                for channel in delay.indices {
                    let sign = stereo && !channel.isMultiple(of: 2) ? -1.0 : 1.0
                    let distance = base + depth * (0.5 + 0.5 * sign * sweep)
                    let position = Double(write + length) - distance
                    let lower = Int(position), fraction = position - Double(lower)
                    let a = delay[channel][lower % length], b = delay[channel][(lower + 1) % length]
                    let index = frame * clip.channelCount + channel
                    let dry = samples[index]
                    let delayed: Double
                    if distance < 1 {
                        // Interpolate towards the input being written now. Solve
                        // the immediate feedback term to avoid stale ring samples.
                        let previous = delay[channel][(write + length - 1) % length]
                        delayed = ((1 - distance) * dry + distance * previous) / (1 - (1 - distance) * feedback)
                    } else { delayed = a + (b - a) * fraction }
                    delay[channel][write] = dry + feedback * delayed
                    samples[index] = dryGain * dry + wet * delayed * (1 - 0.5 * volume * (1 - sign * tremolo))
                }
                write = (write + 1) % length
            }
        }
    }
}
