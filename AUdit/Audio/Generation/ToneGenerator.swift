import Foundation

struct ToneGenerator: Sendable {
    enum Wave: String, CaseIterable, Sendable {
        case sine = "Sine", triangle = "Triangle", square = "Square", saw = "Sawtooth"
        case pulse = "Pulse", harmonics = "Custom harmonics"
    }

    enum Sweep: String, CaseIterable, Sendable {
        case fixed = "None", linear = "Linear", logarithmic = "Logarithmic"
    }

    struct Harmonic: Sendable {
        let weight: Double
        let phaseDegrees: Double

        /// Each token sets the next harmonic's relative amplitude and optional phase, e.g. 1 0.5@90.
        static func parse(_ text: String) -> [Self]? {
            guard text.utf8.count <= 4096 else { return nil }
            let tokens = text.split(whereSeparator: \.isWhitespace)
            guard (1...128).contains(tokens.count) else { return nil }
            var harmonics: [Self] = []
            for token in tokens {
                let parts = token.split(separator: "@", omittingEmptySubsequences: false)
                guard parts.count <= 2, let weight = Double(parts[0]), weight.isFinite else { return nil }
                let phase = parts.count == 2 ? Double(parts[1]) : 0
                guard let phase, phase.isFinite else { return nil }
                harmonics.append(Self(weight: weight, phaseDegrees: phase))
            }
            return harmonics
        }
    }

    var wave = Wave.sine
    var sweep = Sweep.fixed
    var frequency = 440.0
    var endFrequency = 880.0
    var phaseDegrees = 0.0
    var phaseStep = 0.0
    var dutyPercent = 50.0
    var harmonics = [Harmonic(weight: 1, phaseDegrees: 0)]
    var amplitudeDB = -12.0

    func validationError(rate: Double) -> String? { issue(rate: rate)?.message }

    func issue(rate: Double) -> SignalIssue? {
        let nyquist = rate / 2
        let frequencies = sweep == .fixed ? [frequency] : [frequency, endFrequency]
        guard frequencies.allSatisfy({ $0 > 0 && $0 < nyquist }) else {
            return SignalIssue(frequency > 0 && frequency < nyquist ? .endFrequency : .frequency, "Enter a frequency above zero and below \(nyquist.formatted()) Hz.")
        }
        guard (-180...0).contains(amplitudeDB) else { return SignalIssue(.level, "Enter an amplitude from −180 to 0 dBFS.") }
        guard phaseDegrees.isFinite else { return SignalIssue(.phase, "Enter a starting phase in degrees.") }
        guard phaseStep.isFinite else { return SignalIssue(.relativePhase, "Enter the phase offset between successive channels in degrees.") }
        if wave == .pulse && !(dutyPercent > 0 && dutyPercent < 100) { return SignalIssue(.pulseWidth, "Enter a pulse width between 0 and 100 percent.") }
        if wave == .harmonics {
            let total = harmonics.reduce(0) { $0 + abs($1.weight) }
            guard (1...128).contains(harmonics.count), total.isFinite, total > 0, harmonics.allSatisfy({ $0.phaseDegrees.isFinite }) else {
                return SignalIssue(.harmonics, "Enter up to 128 harmonic weights, with at least one nonzero weight.")
            }
        }
        return nil
    }

    /// A bounded preview follows the same sweep trajectory as the full
    /// insertion. Shortening the sweep itself would audition different notes.
    func render(into bed: AudioClip, totalFrames: Int? = nil) throws -> AudioClip {
        let rate = bed.sampleRate
        guard validationError(rate: rate) == nil else { throw AudioEditError.invalidParameter }
        let amplitude = pow(10, amplitudeDB / 20)
        let duty = wave == .square ? 0.5 : dutyPercent / 100
        let duration = Double(max(1, max(bed.frameCount, totalFrames ?? 0) - 1))
        let logStart = log(frequency)
        let logSpan = sweep == .logarithmic ? log(endFrequency) - logStart : 0
        let scale = harmonics.reduce(0) { $0 + abs($1.weight) }
        // Derive the multiplier from the harmonic's position in the list. A zero-amplitude entry
        // leaves that harmonic absent without renumbering the later ones.
        let partials = wave == .harmonics ? harmonics.enumerated().compactMap { index, harmonic in
            harmonic.weight == 0 ? nil : (Double(index + 1), harmonic.weight / scale,
                                          harmonic.phaseDegrees.truncatingRemainder(dividingBy: 360) * .pi / 180)
        } : []
        // Oscillator phase is measured in cycles. Retain it across sample blocks as the sweep
        // changes the phase increment.
        var phase = (phaseDegrees.truncatingRemainder(dividingBy: 360) / 360 + 1).truncatingRemainder(dividingBy: 1)

        // Offset each successive selected channel in cycles before synthesis.
        // Sharing a phase accumulator keeps every channel locked to the same
        // sweep across processing blocks, even at non-integer frequencies.
        let shift = phaseStep.truncatingRemainder(dividingBy: 360) / 360
        let linked = shift == 0 || bed.channelCount == 1
        let shifts = (0..<bed.channelCount).map { Double($0) * shift }
        func sample(_ phase: Double, step: Double, hz: Double) -> Double {
            switch wave {
            case .sine: return sin(phase * 2 * .pi)
            case .triangle:
                let trough = (phase + 0.25).truncatingRemainder(dividingBy: 1)
                let crest = (phase + 0.75).truncatingRemainder(dividingBy: 1)
                return 1 - 4 * abs(trough - 0.5) + 4 * (Self.corner(trough, step) - Self.corner(crest, step))
            case .saw: return 2 * phase - 1 - Self.edge(phase, step)
            case .square, .pulse:
                let falling = (phase - duty + 1).truncatingRemainder(dividingBy: 1)
                return (phase < duty ? 1 : -1) + Self.edge(phase, step) - Self.edge(falling, step)
            case .harmonics:
                var sum = 0.0
                for (multiple, weight, rotation) in partials {
                    if multiple * hz >= rate / 2 { break }
                    sum += weight * sin(2 * .pi * multiple * phase + rotation)
                }
                return sum
            }
        }

        return try bed.processing { samples, start in
            for offset in stride(from: 0, to: samples.count, by: bed.channelCount) {
                let progress = Double(start + offset / bed.channelCount) / duration
                let hz = switch sweep {
                case .fixed: frequency
                case .linear: frequency + (endFrequency - frequency) * progress
                case .logarithmic: exp(logStart + logSpan * progress)
                }
                let step = hz / rate
                if linked {
                    let value = sample(phase, step: step, hz: hz) * amplitude
                    for channel in 0..<bed.channelCount { samples[offset + channel] = value }
                } else {
                    for channel in 0..<bed.channelCount {
                        let local = phase + shifts[channel]
                        samples[offset + channel] = sample(local - floor(local), step: step, hz: hz) * amplitude
                    }
                }
                phase += step
                phase -= floor(phase)
            }
        }
    }

    /// Integrating the step correction smooths the two changes in slope per triangle cycle.
    private static func corner(_ phase: Double, _ step: Double) -> Double {
        let distance = min(phase, 1 - phase)
        guard distance < step else { return 0 }
        let x = 1 - distance / step
        return step * x * x * x / 3
    }

    /// Two-sample polynomial step correction smooths the discontinuities in pulse and saw waves.
    private static func edge(_ phase: Double, _ step: Double) -> Double {
        if phase < step {
            let x = 1 - phase / step
            return -x * x
        }
        if phase > 1 - step {
            let x = 1 + (phase - 1) / step
            return x * x
        }
        return 0
    }
}
