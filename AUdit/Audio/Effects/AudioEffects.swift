import Accelerate
import Foundation

enum AudioEffects {
    static func gain(_ clip: AudioClip, decibels: Double) throws -> AudioClip {
        let multiplier = pow(10, decibels / 20)
        guard decibels.isFinite, multiplier.isFinite else { throw AudioEditError.invalidParameter }
        if multiplier == 1 { return clip }
        return try clip.processing { values, _ in
            values.withUnsafeMutableBufferPointer { buffer in
                guard let pointer = buffer.baseAddress else { return }
                var factor = multiplier
                vDSP_vsmulD(pointer, 1, &factor, pointer, 1, vDSP_Length(buffer.count))
            }
        }
    }

    static func normalize(_ clip: AudioClip, peakDB: Double, independentChannels: Bool = false) throws -> AudioClip {
        guard peakDB.isFinite, pow(10, peakDB / 20).isFinite else { throw AudioEditError.invalidParameter }
        var peaks = [Double](repeating: 0, count: clip.channelCount)
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let values = clip.interleaved(start..<min(start + 8_192, clip.frameCount))
            values.withUnsafeBufferPointer { samples in
                for channel in peaks.indices {
                    var peak = 0.0
                    vDSP_maxmgvD(samples.baseAddress! + channel, vDSP_Stride(clip.channelCount), &peak,
                                 vDSP_Length(samples.count / clip.channelCount))
                    peaks[channel] = max(peaks[channel], peak)
                }
            }
        }
        // Silence has no valid normalization gain. In independent mode a silent channel also stays
        // unchanged while other channels can be adjusted.
        guard let maximum = peaks.max(), maximum > 0 else { return clip }
        if !independentChannels { return try gain(clip, decibels: peakDB - 20 * log10(maximum)) }
        let target = pow(10, peakDB / 20)
        let gains = peaks.map { $0 > 0 ? target / $0 : 1 }
        return try clip.processing { values, _ in
            values.withUnsafeMutableBufferPointer { buffer in
                for ch in gains.indices {
                    var factor = gains[ch]
                    let p = buffer.baseAddress! + ch, stride = vDSP_Stride(clip.channelCount)
                    vDSP_vsmulD(p, stride, &factor, p, stride, vDSP_Length(buffer.count / clip.channelCount))
                }
            }
        }
    }

    static func fade(_ clip: AudioClip, fadeIn: Bool) throws -> AudioClip {
        try fade(clip, fromDB: fadeIn ? -160 : 0, toDB: fadeIn ? 0 : -160, logarithmic: false)
    }

    static func fade(_ clip: AudioClip, fromDB: Double, toDB: Double, logarithmic: Bool,
                     seconds: Double = 0, atEnd: Bool = false) throws -> AudioClip {
        let curve = FadeCurve(fromDB: fromDB, toDB: toDB, logarithmic: logarithmic)
        let span = FadeSpan(seconds: seconds, rate: clip.sampleRate, frames: clip.frameCount, atEnd: atEnd)
        return try transform(clip) { value, frame in value * span.gain(frame, curve: curve) }
    }

    /// Keep the renderer and inspector on exactly the same sample boundaries.
    /// Samples beyond a deliberately shortened fade are left untouched.
    struct FadeSpan {
        let requested: Int
        let range: Range<Int>

        init(seconds: Double, rate: Double, frames: Int, atEnd: Bool) {
            requested = seconds > 0 ? max(1, Int(exactly: (seconds * rate).rounded()) ?? .max) : frames
            let count = min(requested, frames)
            range = atEnd ? (frames - count)..<frames : 0..<count
        }

        func gain(_ frame: Int, curve: FadeCurve) -> Double {
            guard range.contains(frame) else { return 1 }
            return curve.amplitude(at: Double(frame - range.lowerBound) / Double(max(1, range.count - 1)))
        }
    }

    struct FadeCurve {
        let fromDB: Double, toDB: Double
        let first: Double, last: Double
        let logarithmic: Bool

        init(fromDB: Double, toDB: Double, logarithmic: Bool) {
            self.fromDB = fromDB; self.toDB = toDB; self.logarithmic = logarithmic
            first = fromDB <= -160 ? 0 : pow(10, fromDB / 20)
            last = toDB <= -160 ? 0 : pow(10, toDB / 20)
        }

        func amplitude(at fraction: Double) -> Double {
            if fraction <= 0 { return first }
            if fraction >= 1 { return last }
            return logarithmic ? pow(10, (fromDB + (toDB - fromDB) * fraction) / 20) : first + (last - first) * fraction
        }
    }

    static func invert(_ clip: AudioClip) throws -> AudioClip {
        try transform(clip) { value, _ in -value }
    }

    static func reverse(_ clip: AudioClip) throws -> AudioClip {
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
        var end = clip.frameCount
        while end > 0 {
            try Task.checkCancellation()
            let start = max(0, end - 8_192)
            let values = clip.interleaved(start..<end)
            var reversed = [Double]()
            reversed.reserveCapacity(values.count)
            for frame in (0..<(end - start)).reversed() {
                let index = frame * clip.channelCount
                reversed.append(contentsOf: values[index..<(index + clip.channelCount)])
            }
            try spool.append(reversed)
            end = start
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.reversed().map { $0.moved(to: clip.frameCount - $0.frame) }
        return result
    }

    static func reduceNoise(_ clip: AudioClip, using reference: AudioClip, strength: Double,
                            fftSize: Int = 1_024, overlap: Int = 2, noiseOnly: Bool = false) throws -> AudioClip {
        try reduceNoise(clip, profile: .reference(reference), strength: strength, fftSize: fftSize,
                        overlap: overlap, noiseOnly: noiseOnly)
    }

    enum NoiseProfile {
        case reference(AudioClip)
        case shape(EffectCurve, limitPeaks: Bool)
        case average(seconds: Double)
    }

    struct NoiseControls {
        static let defaultMaximum = -20 * log10(0.025)
        var maximumDB = Self.defaultMaximum
        var recoveryMS = 0.0
        var linked = false

        var maximumReduction: Double { 1 - pow(10, -maximumDB / 20) }
    }

    static func reduceNoise(_ clip: AudioClip, profile: NoiseProfile, strength: Double,
                            fftSize: Int, overlap: Int, noiseOnly: Bool, controls: NoiseControls = .init()) throws -> AudioClip {
        guard (0...4).contains(strength), (0...80).contains(controls.maximumDB),
              (0...500).contains(controls.recoveryMS) else { throw AudioEditError.invalidParameter }
        try Task.checkCancellation()
        let processor = try SpectralProcessor(size: fftSize, overlap: overlap)
        if clip.frameCount == 0 { return clip }
        let limitsPeaks: Bool
        if case .shape(_, let limit) = profile { limitsPeaks = limit } else { limitsPeaks = false }
        if strength == 0 || (controls.maximumDB == 0 && !limitsPeaks) {
            guard noiseOnly else { return clip }
            var silence = try AudioClip.silence(frames: clip.frameCount, sampleRate: clip.sampleRate, channels: clip.channelCount)
            silence.sourceFormat = clip.sourceFormat
            silence.cuePoints = clip.cuePoints
            return silence
        }
        switch profile {
        case .reference(let reference):
            guard reference.frameCount > 0 else { throw EffectError.noNoiseProfile }
            let noise = try reference.converted(toSampleRate: clip.sampleRate, channels: reference.channelCount == 1 ? 1 : clip.channelCount)
            return try processor.process(clip, noise: noise, strength: strength, noiseOnly: noiseOnly, controls: controls)
        case .shape(let curve, let limit):
            return try processor.reduce(clip, curve: curve, strength: strength, noiseOnly: noiseOnly, limitPeaks: limit, controls: controls)
        case .average(let seconds):
            guard seconds.isFinite && seconds > 0 else { throw AudioEditError.invalidParameter }
            return try processor.reduce(clip, averagingSeconds: seconds, strength: strength, noiseOnly: noiseOnly, controls: controls)
        }
    }

    private static func transform(_ clip: AudioClip, operation: (Double, Int) -> Double) throws -> AudioClip {
        try clip.processing { values, start in
            for index in values.indices { values[index] = operation(values[index], start + index / clip.channelCount) }
        }
    }
}

/// Sine-windowed, zero-padded analysis and synthesis. The overlap-add gain
/// compensates for the number of analysis windows covering each output sample.
final class SpectralProcessor {
    private let size: Int
    private let overlap: Int
    private let forward: vDSP_DFT_SetupD
    private let inverse: vDSP_DFT_SetupD
    private let window: [Double]
    private let zero: [Double]

    init(size: Int = 1_024, overlap: Int = 2) throws {
        guard (256...16_384).contains(size), size.nonzeroBitCount == 1, [2, 4, 8, 16].contains(overlap) else {
            throw AudioEditError.invalidParameter
        }
        self.size = size
        self.overlap = overlap
        self.zero = Array(repeating: 0, count: size)
        let count = vDSP_Length(size)
        guard let forward = vDSP_DFT_zop_CreateSetupD(nil, count, .FORWARD) else { throw AudioEditError.invalidFormat }
        guard let inverse = vDSP_DFT_zop_CreateSetupD(nil, count, .INVERSE) else {
            vDSP_DFT_DestroySetupD(forward)
            throw AudioEditError.invalidFormat
        }
        self.forward = forward
        self.inverse = inverse
        window = (0..<size).map { sin(.pi * (Double($0) + 0.5) / Double(size)) }
    }

    deinit {
        vDSP_DFT_DestroySetupD(inverse)
        vDSP_DFT_DestroySetupD(forward)
    }

    private func spectrum(_ input: [Double], channels: Int, channel: Int, offset: Int, inputFrames: Int? = nil, work: inout [Double],
                          real: inout [Double], imaginary: inout [Double]) {
        let frames = inputFrames ?? input.count / channels
        work.withUnsafeMutableBufferPointer { output in
            let dst = output.baseAddress!
            if offset > 0 { dst.update(repeating: 0, count: offset) }
            if frames > 0 {
                input.withUnsafeBufferPointer { samples in
                    window.withUnsafeBufferPointer { weights in
                        vDSP_vmulD(samples.baseAddress! + channel, vDSP_Stride(channels), weights.baseAddress! + offset,
                                   1, dst + offset, 1, vDSP_Length(frames))
                    }
                }
            }
            // Zero-pad both sides when an analysis window extends outside the clip. Match the
            // window weights to the padded positions of the real samples.
            let end = offset + frames
            if end < size { (dst + end).update(repeating: 0, count: size - end) }
            vDSP_DFT_ExecuteD(forward, dst, zero, &real, &imaginary)
        }
    }

    struct Analysis: Sendable {
        let levels: [Double]
        let binWidth: Double

        func measurement(at frequency: Double) -> (hz: Double, db: Double)? {
            guard frequency.isFinite, frequency >= 0, frequency <= Double(levels.count - 1) * binWidth else { return nil }
            let index = min(levels.count - 1, Int((frequency / binWidth).rounded()))
            return (Double(index) * binWidth, levels[index])
        }
    }

    @concurrent static func analyze(_ clip: AudioClip, channel: Int, size: Int, percent: Double) async throws -> Analysis {
        guard clip.frameCount > 0, (0..<clip.channelCount).contains(channel), (0...100).contains(percent) else {
            throw AudioEditError.invalidParameter
        }
        let processor = try SpectralProcessor(size: size)
        let count = min(size, clip.frameCount), last = clip.frameCount - count
        let start = min(last, Int((Double(last) * (percent / 100)).rounded(.down)))
        let input = clip.interleaved(start..<(start + count))
        guard stride(from: channel, to: input.count, by: clip.channelCount).allSatisfy({ input[$0].isFinite }) else { throw AudioEditError.unreadableAudio }
        let offset = (size - count) / 2
        var real = processor.zero, imaginary = processor.zero, work = processor.zero
        processor.spectrum(input, channels: clip.channelCount, channel: channel, offset: offset, work: &work, real: &real, imaginary: &imaginary)
        try Task.checkCancellation()
        let sum = processor.window[offset..<(offset + count)].reduce(0, +)
        let half = size / 2
        let levels = (0...half).map { i in
            let scale = i == 0 || i == half ? 1.0 : 2.0
            return 20 * log10(max(1e-8, hypot(real[i], imaginary[i]) * scale / sum))
        }
        return Analysis(levels: levels, binWidth: clip.sampleRate / Double(size))
    }

    func process(_ clip: AudioClip, noise: AudioClip, strength: Double, noiseOnly: Bool,
                 controls: AudioEffects.NoiseControls) throws -> AudioClip {
        let hop = size / overlap
        var profiles = Array(repeating: [Double](repeating: 0, count: size / 2 + 1), count: noise.channelCount)
        var real = zero
        var imaginary = zero, work = zero
        let fullEnergy = window.reduce(0) { $0 + $1 * $1 }
        var energy = 0.0
        for start in stride(from: 0, to: noise.frameCount, by: hop) {
            try Task.checkCancellation()
            let count = min(size, noise.frameCount - start)
            let offset = (size - count) / 2
            let input = noise.interleaved(start..<(start + count))
            for channel in profiles.indices {
                spectrum(input, channels: noise.channelCount, channel: channel, offset: offset, work: &work, real: &real, imaginary: &imaginary)
                for i in profiles[channel].indices { profiles[channel][i] += real[i] * real[i] + imaginary[i] * imaginary[i] }
            }
            energy += count == size ? fullEnergy : window[offset..<(offset + count)].reduce(0) { $0 + $1 * $1 }
            if start + count == noise.frameCount { break }
        }
        let scale = fullEnergy / energy, maximum = controls.maximumReduction
        for ch in profiles.indices {
            for bin in profiles[ch].indices { profiles[ch][bin] = strength * sqrt(profiles[ch][bin] * scale) }
        }
        return try suppressNoise(clip, controls: controls, noiseOnly: noiseOnly) { channel, bin, magnitudeSquared in
            min(maximum, profiles[noise.channelCount == 1 ? 0 : channel][bin] / sqrt(max(1e-30, magnitudeSquared)))
        }
    }

    private func response(_ clip: AudioClip, _ value: (Double, Int) -> Double) -> [Double] {
        (0..<size).map { bin in
            let index = min(bin, size - bin)
            return value(Double(index) * clip.sampleRate / Double(size), index)
        }
    }

    func filter(_ clip: AudioClip, curve: EffectCurve, masterGain: Double) throws -> AudioClip {
        let gains = response(clip) { hz, _ in pow(10, (curve.value(at: hz) + masterGain) / 20) }
        return try transform(clip) { _, bin, _ in gains[bin] }
    }

    func attenuate(_ clip: AudioClip, frequencies: ClosedRange<Double>, decibels: Double) throws -> AudioClip {
        let linear = Self.linear(-decibels)
        let transition = 2 * clip.sampleRate / Double(size)
        let gains = response(clip) { hz, _ in
            let distance = max(0, frequencies.lowerBound - hz, hz - frequencies.upperBound)
            let weight = 0.5 + 0.5 * cos(.pi * min(1, distance / transition))
            return 1 - (1 - linear) * weight
        }
        return try transform(clip) { _, bin, _ in gains[bin] }
    }

    func filter(_ clip: AudioClip, keyframes: [SpectrumKeyframe], masterGain: Double) throws -> AudioClip {
        let hop = size / overlap, last = Double(max(1, clip.frameCount - 1))
        var windowStart = hop - size, segment = -1, left = zero, delta = zero
        var current = 0
        return try transformFrames(clip) { real, imaginary in
            // Drive the animated response from the center of each analysis window, in percent of
            // the selection. Cache bin responses until the next keyframe pair.
            let t = min(100, max(0, Double(windowStart + size / 2) / last * 100))
            while current + 2 < keyframes.count && t >= keyframes[current + 1].position { current += 1 }
            let a = keyframes[current], b = keyframes[current + 1]
            if segment != current {
                left = response(clip) { hz, _ in a.curve.value(at: hz) + masterGain }
                delta = response(clip) { hz, _ in b.curve.value(at: hz) - a.curve.value(at: hz) }
                segment = current
            }
            let fraction = (t - a.position) / (b.position - a.position)
            for bin in 0..<size {
                let gain = pow(10, (left[bin] + fraction * delta[bin]) / 20)
                for ch in real.indices { real[ch][bin] *= gain; imaginary[ch][bin] *= gain }
            }
            windowStart += hop
        }
    }

    func reduce(_ clip: AudioClip, curve: EffectCurve, strength: Double, noiseOnly: Bool, limitPeaks: Bool,
                controls: AudioEffects.NoiseControls) throws -> AudioClip {
        let coherentGain = window.reduce(0, +)
        let profile = response(clip) { hz, index in
            let scale = index == 0 || index == size / 2 ? coherentGain : coherentGain / 2
            return pow(10, curve.value(at: hz) / 20) * scale
        }
        let maximum = controls.maximumReduction
        return try suppressNoise(clip, controls: controls, noiseOnly: noiseOnly, limitPeaks: limitPeaks) { _, bin, power in
            let ratio = profile[bin] / sqrt(max(1e-30, power))
            return limitPeaks ? min(1, strength * max(0, 1 - ratio)) : min(maximum, strength * ratio)
        }
    }

    func reduce(_ clip: AudioClip, averagingSeconds: Double, strength: Double, noiseOnly: Bool,
                controls: AudioEffects.NoiseControls) throws -> AudioClip {
        let decay = exp(-Double(size / overlap) / (clip.sampleRate * averagingSeconds))
        var power = Array(repeating: [Double](repeating: 0, count: size / 2 + 1), count: clip.channelCount)
        let maximum = controls.maximumReduction
        return try suppressNoise(clip, controls: controls, noiseOnly: noiseOnly) { channel, bin, current in
            let estimate = power[channel][bin] * decay + current * (1 - decay)
            power[channel][bin] = estimate
            return min(maximum, strength * sqrt(estimate / max(1e-30, current)))
        }
    }

    private func suppressNoise(_ clip: AudioClip, controls: AudioEffects.NoiseControls, noiseOnly: Bool, limitPeaks: Bool = false,
                               reduction: (Int, Int, Double) -> Double) throws -> AudioClip {
        let linked = controls.linked && clip.channelCount > 1
        let decay = controls.recoveryMS > 0 ? exp(-Double(size / overlap) * 1000 / (clip.sampleRate * controls.recoveryMS)) : 0
        if !linked && decay == 0 {
            return try transform(clip) { ch, bin, power in
                let amount = reduction(ch, bin, power)
                return noiseOnly ? amount : 1 - amount
            }
        }
        let half = size / 2
        var prior = Array(repeating: [Double](repeating: 0, count: half + 1), count: linked ? 1 : clip.channelCount)
        return try transformFrames(clip) { real, imaginary in
            for bin in 0...half {
                if linked {
                    var amount = limitPeaks ? 0.0 : 1.0
                    var hasSignal = false
                    for ch in real.indices {
                        let re = real[ch][bin], im = imaginary[ch][bin]
                        let power = re * re + im * im
                        let candidate = reduction(ch, bin, power)
                        if power > 1e-30 {
                            amount = limitPeaks ? max(amount, candidate) : min(amount, candidate)
                            hasSignal = true
                        }
                    }
                    if !hasSignal { amount = 0 }
                    prior[0][bin] = amount + decay * max(0, prior[0][bin] - amount)
                }
                for ch in real.indices {
                    if !linked {
                        let re = real[ch][bin], im = imaginary[ch][bin]
                        let amount = reduction(ch, bin, re * re + im * im)
                        prior[ch][bin] = amount + decay * max(0, prior[ch][bin] - amount)
                    }
                    let amount = prior[linked ? 0 : ch][bin]
                    let factor = noiseOnly ? amount : 1 - amount
                    real[ch][bin] *= factor
                    imaginary[ch][bin] *= factor
                    if bin > 0 && bin < half {
                        real[ch][size - bin] = real[ch][bin]
                        imaginary[ch][size - bin] = -imaginary[ch][bin]
                    }
                }
            }
        }
    }

    func stereoCenter(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        guard clip.channelCount == 2, settings["from"]! < settings["to"]! else { throw AudioEditError.invalidParameter }
        let from = settings["from"]!, to = settings["to"]!
        let center = Self.linear(settings["center"]!), left = Self.linear(settings["left"]!), right = Self.linear(settings["right"]!)
        if center == 1 && left == 1 && right == 1 { return clip }
        return try transformFrames(clip) { real, imaginary in
            for bin in 0..<size {
                let hz = Double(min(bin, size - bin)) * clip.sampleRate / Double(size)
                let lr = real[0][bin], li = imaginary[0][bin], rr = real[1][bin], ri = imaginary[1][bin]
                let sumR = lr + rr, sumI = li + ri
                let sum = hypot(sumR, sumI), difference = hypot(lr - rr, li - ri)
                let common = (from...to).contains(hz) && sum > 1e-18 ? 0.5 * max(0, 1 - difference / sum) : 0
                let cr = sumR * common, ci = sumI * common
                real[0][bin] = center * cr + left * (lr - cr)
                imaginary[0][bin] = center * ci + left * (li - ci)
                real[1][bin] = center * cr + right * (rr - cr)
                imaginary[1][bin] = center * ci + right * (ri - ci)
            }
        }
    }

    func frequencyBlend(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let half = size / 2
        let pitch = settings["pitch"]! / 100, memory = settings["sustain"]! / 100
        let feedback = Self.linear(settings["feedback"]!), wet = Self.linear(settings["wet"]!), dry = Self.linear(settings["dry"]!)
        let from = settings["from"]!, to = settings["to"]!
        guard from < to else { throw AudioEditError.invalidParameter }
        let binWidth = clip.sampleRate / Double(size)
        let lower = Int(min(Double(half + 1), ceil(from / binWidth)))
        let upper = Int(min(Double(half), floor(to / binWidth)))
        if wet == 0 || lower > upper {
            if dry == 1 { return clip }
            return try clip.processing { samples, _ in
                for i in samples.indices { samples[i] *= dry }
            }
        }
        let hopRadians = 2 * Double.pi / Double(overlap)
        let inputBins = feedback == 0 ? lower...upper : 0...half
        var previousPhase = Array(repeating: zero, count: clip.channelCount)
        var outputPhase = previousPhase, pastMagnitude = previousPhase, sustained = previousPhase
        var pastFrequency = previousPhase, sustainedFrequency = previousPhase
        var amplitude = zero, frequency = zero
        var anchorMagnitude = zero, anchorPhase = zero
        var frame = 0
        return try transformFrames(clip) { real, imaginary in
            for channel in real.indices {
                amplitude.withUnsafeMutableBufferPointer { $0.baseAddress?.update(repeating: 0, count: half + 1) }
                frequency.withUnsafeMutableBufferPointer { $0.baseAddress?.update(repeating: 0, count: half + 1) }
                anchorMagnitude.withUnsafeMutableBufferPointer { $0.baseAddress?.update(repeating: 0, count: half + 1) }
                for bin in inputBins {
                    let resonant = pastMagnitude[channel][bin] * feedback
                    let inBand = (lower...upper).contains(bin)
                    if !inBand && resonant == 0 { continue }
                    let destination = Int((Double(bin) * pitch).rounded())
                    guard destination <= half else { continue }
                    var extended = 0.0
                    var measured = Double(bin)
                    if inBand {
                        let re = real[channel][bin], im = imaginary[channel][bin]
                        let phase = atan2(im, re)
                        let raw = phase - previousPhase[channel][bin] - Double(bin) * hopRadians
                        let deviation = raw - 2 * .pi * (raw / (2 * .pi)).rounded()
                        previousPhase[channel][bin] = phase
                        if frame > 0 { measured += deviation / hopRadians }
                        let current = hypot(re, im), held = sustained[channel][bin] * memory
                        if held > current {
                            extended = held
                            measured = sustainedFrequency[channel][bin]
                        } else {
                            extended = current
                            sustainedFrequency[channel][bin] = measured
                        }
                        sustained[channel][bin] = extended
                    }
                    amplitude[destination] += extended + resonant
                    frequency[destination] += (extended * measured + resonant * pastFrequency[channel][bin]) * pitch
                    if pastMagnitude[channel][destination] <= 1e-12 {
                        let weight = max(extended, resonant)
                        if weight > anchorMagnitude[destination] {
                            anchorMagnitude[destination] = weight
                            anchorPhase[destination] = extended >= resonant ? previousPhase[channel][bin] : outputPhase[channel][bin]
                        }
                    }
                }
                for bin in 0...half {
                    if amplitude[bin] > 0 {
                        frequency[bin] /= amplitude[bin]
                        if anchorMagnitude[bin] > 0 {
                            outputPhase[channel][bin] = anchorPhase[bin]
                        } else {
                            outputPhase[channel][bin] += hopRadians * frequency[bin]
                            outputPhase[channel][bin].formTruncatingRemainder(dividingBy: 2 * .pi)
                        }
                    }
                    let angle = outputPhase[channel][bin]
                    let wetLevel = wet * amplitude[bin]
                    let wetReal = wetLevel == 0 ? 0 : wetLevel * cos(angle)
                    let wetImaginary = wetLevel == 0 ? 0 : wetLevel * sin(angle)
                    let re = dry * real[channel][bin] + wetReal
                    let im = bin == 0 || bin == half ? 0 : dry * imaginary[channel][bin] + wetImaginary
                    real[channel][bin] = re; imaginary[channel][bin] = im
                    if bin > 0 && bin < half {
                        real[channel][size - bin] = re; imaginary[channel][size - bin] = -im
                    }
                }
                swap(&pastMagnitude[channel], &amplitude)
                swap(&pastFrequency[channel], &frequency)
            }
            frame += 1
        }
    }

    private static func linear(_ db: Double) -> Double { db <= -100 ? 0 : pow(10, db / 20) }

    func transform(_ clip: AudioClip, gain: (Int, Int, Double) -> Double) throws -> AudioClip {
        let half = size / 2
        return try transformFrames(clip) { real, imaginary in
            for channel in real.indices {
                for i in 0...half {
                    let magnitude = real[channel][i] * real[channel][i] + imaginary[channel][i] * imaginary[channel][i]
                    let factor = gain(channel, i, magnitude)
                    real[channel][i] *= factor
                    imaginary[channel][i] *= factor
                    if i > 0 && i < half {
                        real[channel][size - i] = real[channel][i]
                        imaginary[channel][size - i] = -imaginary[channel][i]
                    }
                }
            }
        }
    }

    /// Derive the instantaneous frequency from consecutive analysis windows and
    /// advance it on the output clock. Optional peak locking preserves the phase
    /// relationships of neighbouring bins within a partial.
    func stretch(_ clip: AudioClip, speed: Double, oscillate: Bool = false, separateTransients: Bool = false, outputLength: Int? = nil) throws -> AudioClip {
        guard speed != 1, clip.frameCount > 0 else { return clip }
        guard let frames = outputLength ?? Int(exactly: (Double(clip.frameCount) / speed).rounded()) else { throw AudioEditError.invalidRange }
        if oscillate { return try oscillators(clip, speed: speed, frames: frames, separateTransients: separateTransients) }
        let hop = size / overlap, half = size / 2, circle = 2 * Double.pi
        var previous = Array(repeating: zero, count: clip.channelCount), outputPhase = previous, previousMagnitude = previous
        var outStart = hop - size, previousSource: Int?
        return try transformFrames(clip, outputFrames: frames, sourceSpeed: speed) { real, imaginary in
            let sourceStart = Int((Double(outStart) * speed).rounded())
            let inputHop = Double(sourceStart - (previousSource ?? sourceStart))
            for ch in real.indices {
                var magnitude = zero, phase = zero
                var peaks: [Int] = []
                for bin in 0...half {
                    phase[bin] = atan2(imaginary[ch][bin], real[ch][bin])
                    magnitude[bin] = hypot(real[ch][bin], imaginary[ch][bin])
                    let omega = circle * Double(bin) / Double(size)
                    if inputHop > 0 {
                        let delta = phase[bin] - previous[ch][bin] - omega * inputHop
                        let wrapped = delta - circle * (delta / circle).rounded()
                        outputPhase[ch][bin] += (omega + wrapped / inputHop) * Double(hop)
                        outputPhase[ch][bin].formTruncatingRemainder(dividingBy: circle)
                    } else {
                        outputPhase[ch][bin] = phase[bin]
                    }
                    if separateTransients, magnitude[bin] > previousMagnitude[ch][bin] * 2.5 { outputPhase[ch][bin] = phase[bin] }
                    previous[ch][bin] = phase[bin]
                    previousMagnitude[ch][bin] = magnitude[bin]
                }
                if separateTransients {
                    for bin in 1..<half where magnitude[bin] >= magnitude[bin - 1] && magnitude[bin] > magnitude[bin + 1] {
                        peaks.append(bin)
                    }
                }
                var peakIndex = 0
                for bin in 0...half {
                    var angle = outputPhase[ch][bin]
                    if !peaks.isEmpty {
                        while peakIndex + 1 < peaks.count && abs(peaks[peakIndex + 1] - bin) < abs(peaks[peakIndex] - bin) { peakIndex += 1 }
                        let peak = peaks[peakIndex]
                        angle = outputPhase[ch][peak] + phase[bin] - phase[peak]
                    }
                    let re = magnitude[bin] * cos(angle)
                    let im = bin == 0 || bin == half ? 0 : magnitude[bin] * sin(angle)
                    real[ch][bin] = re; imaginary[ch][bin] = im
                    if bin > 0 && bin < half { real[ch][size - bin] = re; imaginary[ch][size - bin] = -im }
                }
            }
            // Carry interchannel phase from analysis to synthesis. Independent
            // phase accumulation can rotate opposite-polarity stereo channels
            // in different directions at phase wrap boundaries.
            if clip.channelCount > 1 {
                for ch in 1..<clip.channelCount {
                    for bin in 1..<half {
                        let reference = hypot(real[0][bin], imaginary[0][bin])
                        let magnitude = hypot(real[ch][bin], imaginary[ch][bin])
                        guard reference > 1e-10, magnitude > 1e-10 else { continue }
                        let angle = atan2(imaginary[0][bin], real[0][bin]) + previous[ch][bin] - previous[0][bin]
                        let re = magnitude * cos(angle), im = magnitude * sin(angle)
                        real[ch][bin] = re; imaginary[ch][bin] = im
                        real[ch][size - bin] = re; imaginary[ch][size - bin] = -im
                    }
                }
            }
            previousSource = sourceStart
            outStart += hop
        }
    }

    /// Additive resynthesis tracks local spectral peaks with phase-derived
    /// frequencies. Short ramps join disappearing and newly detected partials.
    private func oscillators(_ clip: AudioClip, speed: Double, frames: Int, separateTransients: Bool) throws -> AudioClip {
        let hop = size / overlap, half = size / 2, circle = 2 * Double.pi, channels = clip.channelCount
        let scale = 2 / window.reduce(0, +)
        var phases = Array(repeating: zero, count: channels), amplitudes = phases, velocities = phases
        var inputPhases = phases, previousMagnitude = phases
        var previousSource: Int?, real = zero, imag = zero, work = zero
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: channels)
        for start in stride(from: 0, to: frames, by: hop) {
            try Task.checkCancellation()
            let source = Int((Double(start) * speed).rounded()), left = source - half
            let a = max(0, left), b = min(clip.frameCount, left + size)
            let input = a < b ? clip.interleaved(a..<b) : []
            let delta = Double(source - (previousSource ?? source)), length = min(hop, frames - start)
            var output = [Double](repeating: 0, count: length * channels)
            for ch in 0..<channels {
                spectrum(input, channels: channels, channel: ch, offset: input.isEmpty ? 0 : a - left, work: &work, real: &real, imaginary: &imag)
                var magnitude = zero, observed = zero, target = zero, frequency = zero
                for bin in 0...half {
                    magnitude[bin] = hypot(real[bin], imag[bin])
                    observed[bin] = atan2(imag[bin], real[bin])
                }
                let maximum = magnitude[0...half].max() ?? 0
                let threshold = max(1e-11, maximum * 0.0000316)
                let dc = real[0] * scale / 2
                for i in 0..<length { output[i * channels + ch] = dc }
                if half > 1 {
                    for k in 1..<half where magnitude[k] > threshold && magnitude[k] >= magnitude[k - 1] && magnitude[k] > magnitude[k + 1] {
                        let omega = circle * Double(k) / Double(size)
                        let raw = observed[k] - inputPhases[ch][k] - omega * delta
                        let corrected = delta > 0 ? omega + (raw - circle * (raw / circle).rounded()) / delta : omega
                        frequency[k] = min(.pi, max(0, corrected))
                        target[k] = magnitude[k] * scale
                    }
                }
                for k in 1..<half where target[k] != 0 || amplitudes[ch][k] != 0 {
                    let previous = amplitudes[ch][k], current = target[k]
                    let omega = current == 0 ? velocities[ch][k] : frequency[k]
                    var angle = previous == 0 ? observed[k] + Double.pi * Double(k) : phases[ch][k]
                    let amplitudeStep = (current - previous) / Double(hop)
                    // A second-order oscillator avoids a trigonometric call for each sample.
                    let coefficient = 2 * cos(omega)
                    var y = cos(angle), last = cos(angle - omega)
                    for i in 0..<length {
                        output[i * channels + ch] += (previous + Double(i + 1) * amplitudeStep) * y
                        let next = coefficient * y - last
                        last = y; y = next
                    }
                    angle += omega * Double(length)
                    phases[ch][k] = angle.truncatingRemainder(dividingBy: circle)
                    velocities[ch][k] = omega
                }
                if separateTransients && !input.isEmpty {
                    var flux = 0.0, total = 0.0, logSum = 0.0
                    for k in 1..<half {
                        flux += max(0, magnitude[k] - previousMagnitude[ch][k])
                        total += magnitude[k]
                        logSum += log(max(1e-15, magnitude[k]))
                    }
                    let flatness = exp(logSum / Double(half - 1)) / max(1e-15, total / Double(half - 1))
                    let residual = min(1, max(0, flux / max(1e-15, total) * 1.4) + flatness)
                    for i in 0..<length {
                        let f = source + i
                        if f >= a && f < b {
                            let index = i * channels + ch
                            output[index] += residual * (input[(f - a) * channels + ch] - output[index])
                        }
                    }
                }
                amplitudes[ch] = target; inputPhases[ch] = observed; previousMagnitude[ch] = magnitude
            }
            try spool.append(output)
            previousSource = source
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.map { $0.moved(to: min(frames, Int((Double($0.frame) / speed).rounded()))) }
        return result
    }

    private func transformFrames(_ clip: AudioClip, outputFrames: Int? = nil, sourceSpeed: Double = 1, transform: (inout [[Double]], inout [[Double]]) -> Void) throws -> AudioClip {
        let frames = outputFrames ?? clip.frameCount
        let hop = size / overlap
        let ringMask = size - 1
        let normalization = 2.0 / (Double(overlap) * Double(size))
        var real = Array(repeating: zero, count: clip.channelCount), imaginary = real
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
        var carry = [Double](repeating: 0, count: size * clip.channelCount)
        var input = carry
        var head = 0
        var reconstructed = zero, work = zero
        var discardImaginary = zero
        // Start with padded windows before frame zero so the overlap is already established at the
        // first sample. Each hop frees ring space after its completed samples are written.
        for start in stride(from: hop - size, to: frames, by: hop) {
            try Task.checkCancellation()
            let source = Int((Double(start) * sourceSpeed).rounded())
            let first = max(0, source), last = min(clip.frameCount, source + size)
            let count = max(0, last - first)
            if count > 0 {
                input.withUnsafeMutableBufferPointer { clip.copyInterleaved(first..<last, to: $0.baseAddress!) }
            }
            for channel in 0..<clip.channelCount {
                spectrum(input, channels: clip.channelCount, channel: channel, offset: count == 0 ? 0 : first - source, inputFrames: count, work: &work,
                         real: &real[channel], imaginary: &imaginary[channel])
            }
            transform(&real, &imaginary)
            for channel in 0..<clip.channelCount {
                vDSP_DFT_ExecuteD(inverse, real[channel], imaginary[channel], &reconstructed, &discardImaginary)
                for i in 0..<size {
                    let index = ((head + i) & ringMask) * clip.channelCount + channel
                    carry[index] += reconstructed[i] * window[i] * normalization
                }
            }
            let offset = head * clip.channelCount
            if start >= 0 {
                let count = min(hop, frames - start) * clip.channelCount
                try carry.withUnsafeBytes {
                    try spool.append(UnsafeRawBufferPointer(rebasing: $0[(offset * 8)..<((offset + count) * 8)]))
                }
            }
            carry.withUnsafeMutableBufferPointer { values in
                values.baseAddress!.advanced(by: offset).update(repeating: 0, count: hop * clip.channelCount)
            }
            head = (head + hop) & ringMask
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = sourceSpeed == 1 ? clip.cuePoints : clip.cuePoints.map { $0.moved(to: min(frames, Int((Double($0.frame) / sourceSpeed).rounded()))) }
        return result
    }
}

extension SpectralProcessor {
    /// Retain the phase as well as the magnitude of adjacent clean audio.
    /// Keep these transforms on the same window and frequency grid as synthesis.
    func components(_ clip: AudioClip, channel: Int, start: Int) throws -> (real: [Double], imaginary: [Double]) {
        guard start >= 0, start <= clip.frameCount - size, (0..<clip.channelCount).contains(channel) else {
            throw AudioEditError.invalidRange
        }
        var real = zero, imaginary = zero, work = zero
        let input = clip.interleaved(start..<(start + size))
        spectrum(input, channels: clip.channelCount, channel: channel, offset: 0,
                 work: &work, real: &real, imaginary: &imaginary)
        guard real.allSatisfy(\.isFinite), imaginary.allSatisfy(\.isFinite) else { throw AudioEditError.unreadableAudio }
        return (real, imaginary)
    }

    /// Only a mono view of the affected channel reaches spectral repair. Each
    /// edited positive-frequency bin must retain its conjugate partner.
    func repairFrames(_ clip: AudioClip, edit: (Int, inout [Double], inout [Double]) -> Void) throws -> AudioClip {
        let hop = size / overlap
        var centre = hop - size / 2
        return try transformFrames(clip) { real, imaginary in
            edit(centre, &real[0], &imaginary[0])
            centre += hop
        }
    }
}
