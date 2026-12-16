import Foundation

struct NoiseGenerator: Sendable {
    enum Color: String, CaseIterable, Sendable {
        case white = "White", pink = "Pink", brown = "Brown", blue = "Blue", violet = "Violet", spectrum = "Custom spectrum"
    }

    enum Distribution: String, CaseIterable, Sendable {
        case uniform = "Uniform", gaussian = "Gaussian"
    }

    var color = Color.white
    var distribution = Distribution.uniform
    var peakDB = -12.0
    var lowCut = 0.0
    var highCut: Double?
    var independentChannels = true
    var seed: UInt64?
    var spectrum = [EnvelopePoint(20, -12), EnvelopePoint(1_000, 0)]

    static func parseSpectrum(_ text: String) -> [EnvelopePoint]? {
        guard text.utf8.count <= 4096 else { return nil }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard (2...128).contains(tokens.count) else { return nil }
        var points: [EnvelopePoint] = []
        for token in tokens {
            let pair = token.split(separator: "@", omittingEmptySubsequences: false)
            guard pair.count == 2, let frequency = Double(pair[0]), let gain = Double(pair[1]) else { return nil }
            points.append(EnvelopePoint(frequency, gain))
        }
        return points
    }

    func validationError(rate: Double) -> String? { issue(rate: rate)?.message }

    func issue(rate: Double) -> SignalIssue? {
        let upper = highCut ?? rate / 2
        guard lowCut >= 0, upper <= rate / 2, lowCut < upper else {
            return SignalIssue(lowCut < 0 || !lowCut.isFinite || lowCut >= rate / 2 ? .lowCut : .highCut, "Enter cutoffs between 0 and \((rate / 2).formatted()) Hz, with the low cutoff first.")
        }
        guard (-180...0).contains(peakDB) else { return SignalIssue(.level, "Enter a peak level from −180 to 0 dBFS.") }
        if color == .spectrum {
            guard (2...128).contains(spectrum.count), spectrum.allSatisfy({ $0.x > 0 && $0.x <= rate / 2 && (-100...30).contains($0.y) }),
                  zip(spectrum, spectrum.dropFirst()).allSatisfy({ $0.x < $1.x }) else {
                return SignalIssue(.spectrum, "Enter at least two increasing frequencies up to \((rate / 2).formatted()) Hz, each with a gain from −100 to +30 dB.")
            }
        }
        return nil
    }

    func render(into bed: AudioClip) throws -> AudioClip {
        let rate = bed.sampleRate
        guard validationError(rate: rate) == nil else { throw AudioEditError.invalidParameter }
        var seeder = NoiseRandom(state: seed ?? UInt64.random(in: .min ... .max))
        // Linked noise uses one sample across a frame. Independent mode needs separate generators
        // and filter histories to keep the channels decorrelated.
        let streams = independentChannels ? bed.channelCount : 1
        var sources = (0..<streams).map { _ in
            NoiseStream(seed: seeder.next(), distribution: distribution, rate: rate, lowCut: lowCut, highCut: highCut)
        }
        var peak = 0.0
        let result = try bed.processing { samples, _ in
            for offset in stride(from: 0, to: samples.count, by: bed.channelCount) {
                for channel in 0..<streams {
                    let value = sources[channel].next(color)
                    samples[offset + channel] = value
                    peak = max(peak, abs(value))
                }
                if streams == 1 && bed.channelCount > 1 {
                    for channel in 1..<bed.channelCount { samples[offset + channel] = samples[offset] }
                }
            }
        }
        if color == .spectrum {
            let processor = try SpectralProcessor(size: 4096, overlap: 4)
            let shaped = try processor.filter(result, curve: EffectCurve(points: spectrum, logarithmic: true), masterGain: 0)
            return try AudioEffects.normalize(shaped, peakDB: peakDB)
        }
        guard peak > 0 else { return result }
        return try AudioEffects.gain(result, decibels: peakDB - 20 * log10(peak))
    }
}

private struct NoiseRandom {
    var state: UInt64

    // SplitMix64 supplies reproducible, separate streams for independent channels.
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
}

private struct NoiseStream {
    private var random: NoiseRandom
    private let distribution: NoiseGenerator.Distribution
    private var nextGaussian: Double?
    private var octaves: [Double] = []
    private var pinkSum = 0.0
    private var counter = UInt32(0)
    private var previous = 0.0
    private var integrated = 0.0
    private let leak: Double
    private var highpass: Biquad?
    private var lowpass: Biquad?

    init(seed: UInt64, distribution: NoiseGenerator.Distribution, rate: Double, lowCut: Double, highCut: Double?) {
        self.distribution = distribution
        random = NoiseRandom(state: seed)
        leak = exp(-2 * .pi * 0.1 / rate)
        if lowCut > 0 { highpass = Self.filter(at: lowCut, rate: rate, highpass: true) }
        if let highCut, highCut < rate / 2 { lowpass = Self.filter(at: highCut, rate: rate, highpass: false) }
        for _ in 0..<16 {
            let sample = white()
            octaves.append(sample)
            pinkSum += sample
        }
    }

    mutating func next(_ color: NoiseGenerator.Color) -> Double {
        var value = white()
        switch color {
        case .white, .spectrum: break
        case .brown:
            integrated = integrated * leak + value
            value = integrated
        case .pink, .blue:
            // Each octave is refreshed half as often as the preceding octave.
            counter &+= 1
            let row = counter.trailingZeroBitCount
            if row < octaves.count {
                let fresh = white()
                pinkSum += fresh - octaves[row]
                octaves[row] = fresh
            }
            value += pinkSum
            if color == .blue { value = difference(value) }
        case .violet: value = difference(value)
        }
        if let filtered = highpass?.process(value) { value = filtered }
        if let filtered = lowpass?.process(value) { value = filtered }
        return value
    }

    private mutating func difference(_ value: Double) -> Double {
        defer { previous = value }
        return value - previous
    }

    private mutating func white() -> Double {
        if distribution == .uniform { return 2 * random.unit() - 1 }
        if let nextGaussian { self.nextGaussian = nil; return nextGaussian }
        // Box-Muller produces two Gaussian samples for each draw. Keep the second until the next
        // call and avoid taking the logarithm of zero.
        let radius = sqrt(-2 * log(1 - random.unit()))
        let angle = 2 * .pi * random.unit()
        nextGaussian = radius * sin(angle)
        return radius * cos(angle)
    }

    private static func filter(at cutoff: Double, rate: Double, highpass: Bool) -> Biquad {
        let angle = 2 * .pi * cutoff / rate
        let cosine = cos(angle), alpha = sin(angle) / sqrt(2)
        let half = highpass ? cos(angle / 2) : sin(angle / 2)
        let b = half * half
        return Biquad(b, highpass ? -2 * b : 2 * b, b, 1 + alpha, -2 * cosine, 1 - alpha)
    }
}
