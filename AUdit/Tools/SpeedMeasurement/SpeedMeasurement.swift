import Accelerate
import Foundation

/// Measures a reproduced test tone and the variation in its playback frequency.
nonisolated enum SpeedMeasurement {
    static let referenceRange = 200.0...50_000.0
    static let captureDurationRange = 1...120
    static let sampleRateRange = 4_000.0...384_000.0

    enum Weighting: String, CaseIterable, Identifiable, Sendable {
        case standard = "Standard (4 Hz)"
        case unweighted = "Unweighted (0.5–200 Hz)"
        case wow = "Wow (0.2–6 Hz)"
        case flutter = "Flutter (6–200 Hz)"

        var id: Self { self }
    }

    struct Reading: Sendable {
        let time: Double
        let frequency: Double
        let deviationPercent: Double
        let weightedDeviationPercent: Double
    }

    struct Result: Sendable {
        let frequency: Double
        let speedErrorPercent: Double
        let rmsPercent: Double
        let peakPercent: Double
        let peakToPeakPercent: Double
        let weightedRMSPercent: Double
        let weightedPeakPercent: Double
        let weightedPeakToPeakPercent: Double
        let weightedAveragePercent: Double
        let weightedQuasiPeakPercent: Double
        let weightedNABPercent: Double?
        let weightedJISPercent: Double?
        let weightedTwoSigmaPercent: Double?
        let wowRMSPercent: Double
        let flutterRMSPercent: Double
        let toneLevelDBFS: Double
        let clippedSampleCount: Int
        let modulationBandwidth: Double
        let duration: Double
        let analysisDuration: Double
        let sampleRate: Double
        let readings: [Reading]
    }

    enum Failure: LocalizedError, Equatable {
        case invalidSampleRate, invalidReference, invalidDuration, invalidSamples, noTone, interruptedTone, analysisUnavailable

        var errorDescription: String? {
            switch self {
            case .invalidSampleRate: "The input sample rate is outside the supported range."
            case .invalidReference: "Choose a reference frequency from 200 to 50,000 Hz, at or below 45% of the input sample rate."
            case .invalidDuration: "There was insufficient audio for the measurement or the capture exceeded 120 seconds."
            case .invalidSamples: "The recording contains invalid audio samples."
            case .noTone: "No clear test tone was found near the selected reference frequency. Check the source, reference and input level."
            case .interruptedTone: "The test tone changed abruptly or dropped out. Play a continuous tone and measure again."
            case .analysisUnavailable: "The frequency analyser could not prepare its transforms."
            }
        }
    }

    static func liveFrequency(samples: [Float], sampleRate: Double, referenceFrequency: Double) throws -> Double {
        try validate(sampleCount: samples.count, sampleRate: sampleRate, reference: referenceFrequency, minimumSeconds: 0.2)
        // The adjustment readout follows the latest second even if a caller provides a longer buffer.
        let recent = samples.suffix(Int(sampleRate))
        return try track(recent, sampleRate: sampleRate, reference: referenceFrequency).frequency
    }

    static func analyze(samples: [Float], sampleRate: Double, referenceFrequency: Double,
                        weighting: Weighting) throws -> Result {
        try validate(sampleCount: samples.count, sampleRate: sampleRate, reference: referenceFrequency, minimumSeconds: 1)
        let trace = try track(samples[...], sampleRate: sampleRate, reference: referenceFrequency)
        let duration = Double(samples.count) / sampleRate
        let deviations = trace.frequencies.map { ($0 / trace.frequency - 1) * 100 }
        let modulation = try ModulationSpectrum(deviations, sampleRate: trace.rate)
        let raw = try modulation.apply(.unweighted, upperLimit: trace.bandwidth)
        let weighted = weighting == .unweighted ? raw : try modulation.apply(weighting, upperLimit: trace.bandwidth)
        let wow = weighting == .wow ? weighted : try modulation.apply(.wow, upperLimit: trace.bandwidth)
        let flutter = weighting == .flutter ? weighted : try modulation.apply(.flutter, upperLimit: trace.bandwidth)
        // A changed derivative at a reflected edge can look like low-frequency modulation.
        // Exclude the boundary region from readings and detectors, especially for peak measurements.
        let edge = Int((trace.rate * 0.08).rounded(.up))
        let analyzed = edge..<(deviations.count - edge)
        let rawStatistics = DetectorStatistics(raw[analyzed])
        let weightedStatistics = weighting == .unweighted ? rawStatistics : DetectorStatistics(weighted[analyzed])
        let detectors = MeterDetectors(weighted[analyzed], sampleRate: trace.rate, duration: duration)
        let reportStride = max(1, Int(trace.rate / 1_000))
        let readings = stride(from: analyzed.lowerBound, to: analyzed.upperBound, by: reportStride).map { index in
            Reading(time: trace.firstTime + Double(index) / trace.rate, frequency: trace.frequencies[index],
                    deviationPercent: raw[index], weightedDeviationPercent: weighted[index])
        }
        return Result(frequency: trace.frequency, speedErrorPercent: (trace.frequency / referenceFrequency - 1) * 100,
                      rmsPercent: rawStatistics.rms, peakPercent: rawStatistics.peak, peakToPeakPercent: rawStatistics.range,
                      weightedRMSPercent: weightedStatistics.rms, weightedPeakPercent: weightedStatistics.peak,
                      weightedPeakToPeakPercent: weightedStatistics.range, weightedAveragePercent: weightedStatistics.rectifiedRMS,
                      weightedQuasiPeakPercent: detectors.quasiPeak, weightedNABPercent: detectors.nab, weightedJISPercent: detectors.jis,
                      weightedTwoSigmaPercent: detectors.twoSigma, wowRMSPercent: DetectorStatistics(wow[analyzed]).rms,
                      flutterRMSPercent: DetectorStatistics(flutter[analyzed]).rms, toneLevelDBFS: trace.levelDBFS,
                      clippedSampleCount: trace.clipped, modulationBandwidth: trace.bandwidth, duration: duration,
                      analysisDuration: Double(analyzed.count) / trace.rate, sampleRate: sampleRate, readings: readings)
    }

    private static func validate(sampleCount: Int, sampleRate: Double, reference: Double, minimumSeconds: Double) throws {
        guard sampleRateRange.contains(sampleRate) else { throw Failure.invalidSampleRate }
        guard referenceRange.contains(reference), reference <= sampleRate * 0.45 else { throw Failure.invalidReference }
        guard sampleCount >= Int((sampleRate * minimumSeconds).rounded(.down)),
              sampleCount <= Int((sampleRate * Double(captureDurationRange.upperBound)).rounded(.up)) else {
            throw Failure.invalidDuration
        }
    }

    private struct Trace {
        let frequencies: [Double]
        let frequency: Double
        let firstTime: Double
        let rate: Double
        let bandwidth: Double
        let levelDBFS: Double
        let clipped: Int
    }

    private static func track(_ samples: ArraySlice<Float>, sampleRate: Double, reference: Double) throws -> Trace {
        let carrier = try findCarrier(samples, sampleRate: sampleRate, reference: reference)
        guard carrier <= 0.48 * sampleRate else { throw Failure.noTone }
        // Downsample the demodulated trace by a whole number of input frames. Derive its exact rate
        // from that hop for filtering and timestamps.
        let hop = max(1, Int(sampleRate / 4_000))
        let traceRate = sampleRate / Double(hop)
        // Keep the mixer image outside the passband, including carriers near Nyquist.
        let cutoff = min(max(380, carrier * 0.049), 0.8 * min(carrier, sampleRate / 2 - carrier))
        let warmup = Int(ceil(sampleRate * max(0.017, 7 / cutoff)))
        var filter = BasebandFilter(sampleRate: sampleRate, cutoff: cutoff)
        let groupDelay = filter.groupDelay
        let angle = 2 * Double.pi * carrier / sampleRate
        let step = Complex(real: cos(angle), imaginary: -sin(angle))
        var oscillator = Complex(real: 1, imaginary: 0)
        var previous = Complex(real: 0, imaginary: 0)
        var frequencies = [Double]()
        frequencies.reserveCapacity(samples.count / hop)
        var powers = [Double]()
        powers.reserveCapacity(samples.count / hop + 1)
        var countToReading = warmup
        var clipped = 0
        let phaseToHertz = traceRate / (2 * Double.pi)
        for (frame, sample) in samples.enumerated() {
            if frame.isMultiple(of: 8_192) {
                try Task.checkCancellation()
                // Floating-point multiplication drifts the oscillator's magnitude. Periodically
                // renormalize it so drift cannot bias the power checks.
                oscillator = oscillator / sqrt(oscillator.power)
            }
            guard sample.isFinite else { throw Failure.invalidSamples }
            if abs(sample) >= 0.999 { clipped += 1 }
            let baseband = filter.process(oscillator * Double(sample))
            oscillator = oscillator * step
            if countToReading == 0 {
                powers.append(baseband.power)
                if frame > warmup {
                    // The angle between readings is the residual phase change. Convert it to Hertz
                    // and add back the demodulation carrier.
                    let difference = baseband * previous.conjugate
                    frequencies.append(carrier + atan2(difference.imaginary, difference.real) * phaseToHertz)
                }
                previous = baseband
                countToReading = hop
            }
            countToReading -= 1
        }
        guard !frequencies.isEmpty else { throw Failure.noTone }
        let meanPower = vDSP.mean(powers)
        // The positive-frequency mixer output contains half the tone's peak amplitude.
        let level = 10 * log10(4 * meanPower)
        guard level.isFinite, level >= -65 else { throw Failure.noTone }
        let quietPower = max(2.0e-8, meanPower * 0.04)
        // Apply the five-millisecond interruption threshold at the trace rate because powers were
        // collected after downsampling.
        let dropoutLimit = max(1, Int(traceRate * 0.005))
        var quietRun = 0
        for power in powers {
            quietRun = power < quietPower ? quietRun + 1 : 0
            if quietRun >= dropoutLimit { throw Failure.interruptedTone }
        }
        guard frequencies.allSatisfy({ abs($0 - carrier) <= cutoff * 0.95 }) else { throw Failure.interruptedTone }
        let frequency = vDSP.mean(frequencies)
        guard frequency.isFinite, abs(frequency / reference - 1) <= 0.25 else { throw Failure.noTone }
        return Trace(frequencies: frequencies, frequency: frequency,
                     firstTime: (Double(warmup) + Double(hop) / 2) / sampleRate - groupDelay,
                     rate: traceRate, bandwidth: min(200, cutoff / 1.7), levelDBFS: level, clipped: clipped)
    }

    private static func findCarrier(_ samples: ArraySlice<Float>, sampleRate: Double, reference: Double) throws -> Double {
        let count = min(Int(sampleRate), samples.count)
        let start = samples.startIndex + (samples.count - count) / 2
        let size = transformSize(for: count)
        var window = [Double](repeating: 0, count: count)
        vDSP_hann_windowD(&window, vDSP_Length(count), Int32(vDSP_HANN_NORM))
        var windowed = [Double](repeating: 0, count: size)
        for index in 0..<count {
            let value = samples[start + index]
            guard value.isFinite else { throw Failure.invalidSamples }
            windowed[index] = Double(value) * window[index]
        }
        let spectrum = try transform(windowed)
        let resolution = sampleRate / Double(size)
        let lower = max(2, Int(ceil(reference * 0.75 / resolution)))
        let upper = min(Int(Double(size) * 0.48), Int(floor(reference * 1.25 / resolution)))
        guard upper > lower else { throw Failure.invalidReference }
        let powers = (0...size / 2).map { spectrum.real[$0] * spectrum.real[$0] + spectrum.imaginary[$0] * spectrum.imaginary[$0] }
        guard let peak = (lower...upper).max(by: { powers[$0] < powers[$1] }), powers[peak] > 0 else { throw Failure.noTone }
        let peakFrequency = Double(peak) * resolution
        let toneRadius = max(4, Int(max(30, min(260, peakFrequency * 0.046)) / resolution))
        let toneBins = max(2, peak - toneRadius)...min(size / 2, peak + toneRadius)
        var tonePower = 0.0
        var weightedBin = 0.0
        for bin in toneBins {
            let power = powers[bin]
            tonePower += power
            weightedBin += Double(bin) * power
        }
        // Discard DC and its nearest leakage bin. A dominant nearby spectral band rejects broadband noise
        // and a harmonic from a louder tone outside the configured search range.
        let signalPower = powers.dropFirst(2).reduce(0, +)
        // Reject a spectral peak that carries too little of the measured power to serve as a
        // reliable reference tone.
        guard tonePower >= signalPower * 0.6 else { throw Failure.noTone }
        return weightedBin / tonePower * resolution
    }

    private struct Complex {
        let real: Double
        let imaginary: Double

        var power: Double { real * real + imaginary * imaginary }
        var conjugate: Self { .init(real: real, imaginary: -imaginary) }

        static func + (lhs: Self, rhs: Self) -> Self {
            .init(real: lhs.real + rhs.real, imaginary: lhs.imaginary + rhs.imaginary)
        }

        static func - (lhs: Self, rhs: Self) -> Self {
            .init(real: lhs.real - rhs.real, imaginary: lhs.imaginary - rhs.imaginary)
        }

        static func * (lhs: Self, rhs: Self) -> Self {
            .init(real: lhs.real * rhs.real - lhs.imaginary * rhs.imaginary,
                  imaginary: lhs.real * rhs.imaginary + lhs.imaginary * rhs.real)
        }

        static func * (lhs: Self, rhs: Double) -> Self {
            .init(real: lhs.real * rhs, imaginary: lhs.imaginary * rhs)
        }

        static func / (lhs: Self, rhs: Double) -> Self { lhs * (1 / rhs) }
    }

    private struct LowPass {
        let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        var z1 = Complex(real: 0, imaginary: 0)
        var z2 = Complex(real: 0, imaginary: 0)

        init(sampleRate: Double, cutoff: Double, q: Double) {
            let angle = 2 * Double.pi * cutoff / sampleRate
            let cosine = cos(angle)
            let alpha = sin(angle) / (2 * q)
            b0 = (1 - cosine) / (2 * (1 + alpha))
            b1 = 2 * b0
            b2 = b0
            a1 = -2 * cosine / (1 + alpha)
            a2 = (1 - alpha) / (1 + alpha)
        }

        @inline(__always) mutating func process(_ input: Complex) -> Complex {
            let output = input * b0 + z1
            z1 = input * b1 - output * a1 + z2
            z2 = input * b2 - output * a2
            return output
        }
    }

    private struct BasebandFilter {
        var first: LowPass, second: LowPass, third: LowPass, fourth: LowPass
        let groupDelay: Double

        init(sampleRate: Double, cutoff: Double) {
            // Pole Q values for an eighth-order Butterworth low-pass, in increasing Q order.
            let q1 = 0.509795579104, q2 = 0.601344886935, q3 = 0.899976223136, q4 = 2.562915447742
            first = LowPass(sampleRate: sampleRate, cutoff: cutoff, q: q1)
            second = LowPass(sampleRate: sampleRate, cutoff: cutoff, q: q2)
            third = LowPass(sampleRate: sampleRate, cutoff: cutoff, q: q3)
            fourth = LowPass(sampleRate: sampleRate, cutoff: cutoff, q: q4)
            groupDelay = (1 / q1 + 1 / q2 + 1 / q3 + 1 / q4) / (2 * sampleRate * tan(Double.pi * cutoff / sampleRate))
        }

        @inline(__always) mutating func process(_ input: Complex) -> Complex {
            fourth.process(third.process(second.process(first.process(input))))
        }
    }

    private static func transformSize(for count: Int) -> Int { 1 << (Int.bitWidth - (count - 1).leadingZeroBitCount) }

    private static func transform(_ values: [Double], imaginary: [Double]? = nil,
                                  direction: vDSP_DFT_Direction = .FORWARD) throws -> (real: [Double], imaginary: [Double]) {
        let size = values.count
        guard let setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), direction) else { throw Failure.analysisUnavailable }
        defer { vDSP_DFT_DestroySetupD(setup) }
        let inputImaginary = imaginary ?? [Double](repeating: 0, count: size)
        var outputReal = [Double](repeating: 0, count: size)
        var outputImaginary = [Double](repeating: 0, count: size)
        try Task.checkCancellation()
        vDSP_DFT_ExecuteD(setup, values, inputImaginary, &outputReal, &outputImaginary)
        return (outputReal, outputImaginary)
    }

    private struct ModulationSpectrum {
        let sampleRate: Double
        let count: Int
        let margin: Int
        let real: [Double]
        let imaginary: [Double]

        init(_ deviations: [Double], sampleRate: Double) throws {
            self.sampleRate = sampleRate
            count = deviations.count
            margin = min(count - 1, Int(ceil(sampleRate * 4)))
            let size = transformSize(for: count + 2 * margin)
            var padded = [Double](repeating: 0, count: size)
            padded.replaceSubrange(margin..<(margin + count), with: deviations)
            // Mirroring and tapering the padding avoids a step at either capture boundary.
            for offset in 1...margin {
                let taper = 0.5 + 0.5 * cos(Double.pi * Double(offset) / Double(margin))
                padded[margin - offset] = deviations[offset] * taper
                padded[margin + count - 1 + offset] = deviations[count - 1 - offset] * taper
            }
            (real, imaginary) = try transform(padded)
        }

        func apply(_ weighting: Weighting, upperLimit: Double) throws -> [Double] {
            let size = real.count
            let binWidth = sampleRate / Double(size)
            var weightedReal = [Double](repeating: 0, count: size)
            var weightedImaginary = [Double](repeating: 0, count: size)
            // Above this point the 200 Hz stopband is already below −55 dB.
            let maximumBin = min(size / 2 - 1, Int(ceil(upperLimit * 5 / binWidth)))
            for bin in 1...maximumBin {
                let frequency = Double(bin) * binWidth
                let gain = weighting.gain(at: frequency, upperLimit: upperLimit) / Double(size)
                weightedReal[bin] = real[bin] * gain
                weightedImaginary[bin] = imaginary[bin] * gain
                weightedReal[size - bin] = real[size - bin] * gain
                weightedImaginary[size - bin] = imaginary[size - bin] * gain
            }
            let output = try transform(weightedReal, imaginary: weightedImaginary, direction: .INVERSE).real
            return Array(output[margin..<(margin + count)])
        }
    }

    private struct DetectorStatistics {
        let rms: Double
        let peak: Double
        let range: Double
        let rectifiedRMS: Double

        init(_ values: ArraySlice<Double>) {
            rms = sqrt(vDSP.sumOfSquares(values) / Double(values.count))
            peak = vDSP.maximumMagnitude(values)
            range = vDSP.maximum(values) - vDSP.minimum(values)
            rectifiedRMS = vDSP.meanMagnitude(values) * Double.pi / (2 * sqrt(2.0))
        }
    }

    private struct MeterDetectors {
        let quasiPeak: Double
        let nab: Double?
        let jis: Double?
        let twoSigma: Double?

        init(_ values: ArraySlice<Double>, sampleRate: Double, duration: Double) {
            // Historic meter timing as documented in R&S UPL operating manual, section 2.6.5.10.
            let rise = -expm1(-1 / (0.0308 * sampleRate))
            let fall = -expm1(-1 / (0.606 * sampleRate))
            // AES6 specifies peak-to-peak detection, time weighting and a statistical readout.
            // Approximate its detector with timed positive and negative envelopes, keeping one
            // peak reading per ~250 ms interval. The interval statistic follows the approach
            // described for the Audio Precision ATS-1 in section 4, W+F.
            let intervalCount = duration >= 5 ? max(20, Int(ceil(Double(values.count) / (sampleRate / 4)))) : 0
            var intervalPeaks = [Double](repeating: 0, count: intervalCount)
            // Ignore the front-end filter's initial settling when selecting a two-second JIS window.
            let jisFrames = min(values.count, Int((sampleRate * 2).rounded()))
            var positive = 0.0, negative = 0.0, iecPeak = 0.0
            var sumOfSquares = 0.0, squarePeak = 0.0
            for index in values.indices {
                let value = values[index]
                let position = index - values.startIndex
                positive += Self.change(to: max(0, value), from: positive, rise: rise, fall: fall)
                negative += Self.change(to: max(0, -value), from: negative, rise: rise, fall: fall)
                let halfPeakToPeak = (positive + negative) / 2
                iecPeak = max(iecPeak, halfPeakToPeak)
                if intervalCount > 0 {
                    let interval = position * intervalCount / values.count
                    intervalPeaks[interval] = max(intervalPeaks[interval], halfPeakToPeak)
                }
                sumOfSquares += value * value
                if position >= jisFrames { sumOfSquares -= values[index - jisFrames] * values[index - jisFrames] }
                if position + 1 >= jisFrames { squarePeak = max(squarePeak, sumOfSquares) }
            }
            positive = 0
            negative = 0
            var responsePeak = 0.0
            for frame in 0..<Int(6 * sampleRate) {
                let reference = sin(2 * Double.pi * 4 * Double(frame) / sampleRate)
                positive += Self.change(to: max(0, reference), from: positive, rise: rise, fall: fall)
                negative += Self.change(to: max(0, -reference), from: negative, rise: rise, fall: fall)
                responsePeak = max(responsePeak, (positive + negative) / 2)
            }
            quasiPeak = iecPeak / responsePeak
            nab = duration >= 10 ? Self.nabReading(values, sampleRate: sampleRate) : nil
            jis = duration >= 2 ? sqrt(squarePeak / Double(jisFrames)) : nil
            if intervalCount > 0 {
                intervalPeaks.sort()
                let rank = Int(ceil(Double(intervalCount) * 0.95)) - 1
                twoSigma = intervalPeaks[rank] / responsePeak
            } else {
                twoSigma = nil
            }
        }

        private static func change(to target: Double, from level: Double, rise: Double, fall: Double) -> Double {
            (target - level) * (target > level ? rise : fall)
        }

        private static func nabReading(_ values: ArraySlice<Double>, sampleRate: Double) -> Double {
            // NAB 1965 §2.13 calls for a full-wave average with standard
            // Volume Indicator ballistics and a reading from recurring peaks.
            // A 2.1 Hz natural frequency and Q of 0.616 give the VU movement's
            // roughly 300 ms settling and 1.25% step overshoot.
            var meter = LowPass(sampleRate: sampleRate, cutoff: 2.1, q: 0.616)
            let levels = values.map { meter.process(.init(real: abs($0), imaginary: 0)).real }
            let window = min(levels.count, Int((10 * sampleRate).rounded()))
            let windows = (levels.count + window - 1) / window
            var readings = 0.0
            for index in 0..<windows {
                let start = index * (levels.count - window) / max(1, windows - 1)
                let interval = levels[start..<(start + window)]
                var strongest = [Double]()
                for frame in (interval.startIndex + 1)..<(interval.endIndex - 1) {
                    let level = levels[frame]
                    if level >= levels[frame - 1], level > levels[frame + 1] {
                        if let position = strongest.firstIndex(where: { level > $0 }) {
                            strongest.insert(level, at: position)
                            if strongest.count > 4 { strongest.removeLast() }
                        } else if strongest.count < 4 {
                            strongest.append(level)
                        }
                    }
                }
                // A high level must occur at least four times in the observation
                // window. With fewer peaks, use the interval's ordinary average.
                readings += strongest.count == 4 ? strongest[3] : vDSP.mean(interval)
            }
            return readings / Double(windows) * Double.pi / (2 * sqrt(2.0))
        }
    }
}

private extension SpeedMeasurement.Weighting {
    // CCIR 409-1 Table I. The same nominal frequency response is used by DIN 45507,
    // IEC 386 and the NAB weighted measurement. Interpolate dB on a logarithmic frequency axis.
    static let nominalResponse: [(frequency: Double, decibels: Double)] = [
        (0.2, -30.6), (0.315, -19.7), (0.4, -15), (0.63, -8.4), (0.8, -6), (1, -4.2),
        (1.6, -1.8), (2, -0.9), (4, 0), (6.3, -0.9), (10, -2.1), (20, -5.9),
        (40, -10.4), (63, -14.2), (100, -17.3), (200, -23)
    ]

    func gain(at frequency: Double, upperLimit: Double) -> Double {
        switch self {
        case .standard:
            let points = Self.nominalResponse
            let index = points.firstIndex { $0.frequency >= frequency } ?? points.count - 1
            let upper = max(1, index)
            let lower = points[upper - 1], higher = points[upper]
            let fraction = log(frequency / lower.frequency) / log(higher.frequency / lower.frequency)
            let decibels = lower.decibels + fraction * (higher.decibels - lower.decibels)
            // Keep the published 200 Hz point, then roll off smoothly outside the measurement range.
            let limit = upperLimit == 200 ? lowPass(max(0, frequency - 200), cutoff: 30) : lowPass(frequency, cutoff: upperLimit)
            return pow(10, decibels / 20) * limit
        case .unweighted:
            return highPass(frequency, cutoff: 0.5) * lowPass(frequency, cutoff: upperLimit)
        case .wow:
            return highPass(frequency, cutoff: 0.2) * lowPass(frequency, cutoff: 6)
        case .flutter:
            return highPass(frequency, cutoff: 6) * lowPass(frequency, cutoff: upperLimit)
        }
    }

    private func lowPass(_ frequency: Double, cutoff: Double) -> Double { 1 / sqrt(1 + pow(frequency / cutoff, 8)) }
    private func highPass(_ frequency: Double, cutoff: Double) -> Double { 1 / sqrt(1 + pow(cutoff / frequency, 8)) }
}
