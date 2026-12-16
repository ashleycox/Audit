import Accelerate
import Foundation

enum LevelAnalysis {
    typealias Reading = (level: Double?, peak: Double, range: Double?)

    /// BS.1770 uses K weighting and 400 ms blocks with 75% overlap, then absolute and relative gating.
    static func measure(_ clip: AudioClip, loudness: Bool, includeRange: Bool = false, gatedRMS: Bool = false) throws -> Reading {
        try readings(clip, channels: Array(0..<clip.channelCount), loudness: loudness,
                     includeRange: includeRange, individual: false, gatedRMS: gatedRMS).combined
    }

    static func readings(_ clip: AudioClip, channels: [Int], loudness: Bool, includeRange: Bool,
                         individual: Bool = true, gatedRMS: Bool = false, shortTerm: ((Range<Int>, Double?) -> Void)? = nil) throws -> (combined: Reading, channels: [Reading]) {
        guard (4000...768000).contains(clip.sampleRate), !channels.isEmpty,
              Set(channels).count == channels.count, channels.allSatisfy({ (0..<clip.channelCount).contains($0) }) else {
            throw AudioEditError.invalidFormat
        }
        let weights: [Double]
        if loudness {
            guard channels.count <= 8 else { throw AudioEditError.unsupportedEncoding("Loudness supports mono through 7.1 channel layouts.") }
            // Keep the conventional order for untagged programme material.
            // Explicitly discrete microphones contribute equally. Solo readings
            // measure each source as mono, even when inspecting the LFE feed.
            let labels = clip.sourceFormat?.channelLayout == nil ?
                StereoDownmix.standardLabels(channels: clip.channelCount) : StereoDownmix.labels(clip)
            weights = channels.map { channel in
                guard channels.count > 1, let labels else { return 1 }
                return StereoDownmix.programmeWeight(labels[channel])
            }
        } else { weights = Array(repeating: 1 / Double(channels.count), count: channels.count) }
        let hop = max(1, Int((clip.sampleRate * (loudness ? 0.1 : 0.05)).rounded()))
        let chunk = max(1, min(8192, 65536 / clip.channelCount))
        let weighting = loudness ? try KWeighting(rate: clip.sampleRate, channels: channels.count, capacity: min(chunk, hop)) : nil
        var peaks = Array(repeating: 0.0, count: channels.count)
        var energies = peaks
        var combined = Gates()
        var separate = Array(repeating: Gates(), count: individual && channels.count > 1 ? channels.count : 0)
        var hopFrames = 0
        func finishHop() {
            var sum = 0.0
            for index in channels.indices {
                let energy = energies[index] / Double(hopFrames)
                sum += energy * weights[index]
                if !separate.isEmpty { separate[index].add(energy, frames: hopFrames, gatedRMS: gatedRMS, loudness: loudness, includeRange: includeRange) }
                energies[index] = 0
            }
            combined.add(sum, frames: hopFrames, gatedRMS: gatedRMS, loudness: loudness, includeRange: includeRange, hop: hop, shortTerm: shortTerm)
            hopFrames = 0
        }
        var samples = [Double](repeating: 0, count: chunk * clip.channelCount)
        for start in stride(from: 0, to: clip.frameCount, by: chunk) {
            try Task.checkCancellation()
            let frames = min(chunk, clip.frameCount - start)
            samples.withUnsafeMutableBufferPointer { buffer in
                let base = buffer.baseAddress!
                clip.copyInterleaved(start..<(start + frames), to: base)
                var frame = 0
                while frame < frames {
                    // Take only enough samples to complete the current loudness hop. A storage
                    // block can contain partial hops at either end.
                    let count = min(frames - frame, hop - hopFrames)
                    weighting?.accumulate(base + frame * clip.channelCount, stride: clip.channelCount, channels: channels,
                                          count: count, energies: &energies)
                    for (index, channel) in channels.enumerated() {
                        let input = base + frame * clip.channelCount + channel
                        let stride = vDSP_Stride(clip.channelCount)
                        var peak = 0.0
                        vDSP_maxmgvD(input, stride, &peak, vDSP_Length(count))
                        peaks[index] = max(peaks[index], peak)
                        if weighting == nil {
                            var power = 0.0
                            vDSP_svesqD(input, stride, &power, vDSP_Length(count))
                            energies[index] += power
                        }
                    }
                    frame += count
                    hopFrames += count
                    if hopFrames == hop { finishHop() }
                }
            }
        }
        // RMS includes the final partial hop. Loudness gating instead uses windows built from
        // complete hops.
        if !loudness && hopFrames > 0 { finishHop() }
        let result = combined.reading(peak: peaks.max() ?? 0, loudness: loudness)
        if individual && channels.count == 1 { return (result, [result]) }
        return (result, separate.indices.map { separate[$0].reading(peak: peaks[$0], loudness: loudness) })
    }

    /// Each measurement owns a cascade. The setup preserves a separate filter history
    /// per selected channel across audio blocks and gating boundaries.
    private final class KWeighting {
        private let setup: vDSP_biquadm_SetupD
        private var output: [Double]
        private let capacity: Int

        init(rate: Double, channels: Int, capacity: Int) throws {
            let stages = kWeighting(rate: rate)
            // Install each section's five coefficients on its individual channel.
            let initial = [Double](repeating: 0, count: 10 * channels)
            guard let setup = vDSP_biquadm_CreateSetupD(initial, 2, vDSP_Length(channels)) else { throw AudioEditError.invalidFormat }
            for (section, stage) in [stages.shelf, stages.highpass].enumerated() {
                let coefficients = [stage.b0, stage.b1, stage.b2, stage.a1, stage.a2]
                for channel in 0..<channels {
                    vDSP_biquadm_SetCoefficientsDoubleD(setup, coefficients, vDSP_Length(section), vDSP_Length(channel), 1, 1)
                }
            }
            self.setup = setup
            self.capacity = capacity
            output = Array(repeating: 0, count: channels * capacity)
        }

        deinit { vDSP_biquadm_DestroySetupD(setup) }

        func accumulate(_ input: UnsafePointer<Double>, stride: Int, channels: [Int], count: Int, energies: inout [Double]) {
            output.withUnsafeMutableBufferPointer { filtered in
                withUnsafeTemporaryAllocation(of: UnsafePointer<Double>.self, capacity: channels.count) { inputs in
                    withUnsafeTemporaryAllocation(of: UnsafeMutablePointer<Double>.self, capacity: channels.count) { outputs in
                        for (index, channel) in channels.enumerated() {
                            inputs[index] = input + channel
                            outputs[index] = filtered.baseAddress! + index * capacity
                        }
                        vDSP_biquadmD(setup, inputs.baseAddress!, vDSP_Stride(stride), outputs.baseAddress!, 1, vDSP_Length(count))
                        for index in channels.indices {
                            var power = 0.0
                            vDSP_svesqD(outputs[index], 1, &power, vDSP_Length(count))
                            energies[index] += power
                        }
                    }
                }
            }
        }
    }

    private struct Gates {
        var recent = [Double]()
        var shortTerm = [Double]()
        var rangeHops = [Double]()
        var gated = [Double]()
        var hopCount = 0
        var rmsSum = 0.0
        var rmsCount = 0

        mutating func add(_ energy: Double, frames: Int, gatedRMS: Bool, loudness: Bool, includeRange: Bool,
                          hop: Int = 0, shortTerm emit: ((Range<Int>, Double?) -> Void)? = nil) {
            guard loudness else {
                // A short final window has proportionately less energy. The gate
                // tests window power, but the average counts individual frames.
                if !gatedRMS || energy >= 0.00003981071705534969 {
                    rmsSum += energy * Double(frames)
                    rmsCount += frames
                }
                return
            }
            if includeRange || emit != nil {
                if rangeHops.count == 30 { rangeHops.removeFirst() }
                rangeHops.append(energy)
                hopCount += 1
                if rangeHops.count == 30 && hopCount.isMultiple(of: 10) {
                    let mean = rangeHops.reduce(0, +) / 30
                    let level = mean.isFinite && mean > 0 ? -0.691 + 10 * log10(mean) : nil
                    if let level, includeRange, level >= -70 { shortTerm.append(mean) }
                    emit?(((hopCount - 30) * hop)..<(hopCount * hop), level)
                }
            }
            if recent.count == 4 { recent.removeFirst() }
            recent.append(energy)
            if recent.count == 4 {
                let mean = recent.reduce(0, +) / 4
                if mean > 0 && -0.691 + 10 * log10(mean) >= -70 { gated.append(mean) }
            }
        }

        func reading(peak: Double, loudness: Bool) -> Reading {
            guard loudness else { return (rmsCount > 0 && rmsSum > 0 ? 10 * log10(rmsSum / Double(rmsCount)) : nil, peak, nil) }
            guard !gated.isEmpty else { return (nil, peak, nil) }
            let gate = gated.reduce(0, +) / Double(gated.count) / 10
            var sum = 0.0, count = 0
            for value in gated where value >= gate { sum += value; count += 1 }
            var range: Double?
            if !shortTerm.isEmpty {
                let relativeGate = shortTerm.reduce(0, +) / Double(shortTerm.count) / 100
                let levels = shortTerm.filter { $0 >= relativeGate }.map { -0.691 + 10 * log10($0) }.sorted()
                func percentile(_ fraction: Double) -> Double {
                    let rank = fraction * Double(levels.count - 1), lower = Int(rank)
                    return levels[lower] + (rank - Double(lower)) * (levels[min(lower + 1, levels.count - 1)] - levels[lower])
                }
                if !levels.isEmpty { range = percentile(0.95) - percentile(0.10) }
            }
            return (count > 0 ? -0.691 + 10 * log10(sum / Double(count)) : nil, peak, range)
        }
    }

    static func apply(_ clip: AudioClip, loudness: Bool, target: Double, ceiling: Double, clipping: Int = 0, gatedRMS: Bool = false) throws -> AudioClip {
        if loudness, Double(clip.frameCount) / clip.sampleRate < 0.4 {
            throw AudioEditError.unsupportedEncoding("Integrated loudness requires at least 400 ms of audio.")
        }
        let measurement = try measure(clip, loudness: loudness, gatedRMS: gatedRMS)
        guard let level = measurement.level, measurement.peak > 0 else { return clip }
        let headroom = ceiling - 20 * log10(measurement.peak)
        let change = target - level
        if clipping == 2 && change > headroom + 1e-10 {
            throw AudioEditError.unsupportedEncoding("The target would exceed the selected peak ceiling.")
        }
        return try AudioEffects.gain(clip, decibels: clipping == 0 ? min(headroom, change) : change)
    }

    // K weighting is specified as an analogue shelf and high-pass pair. Recalculate their digital
    // coefficients for the rate of the source.
    private static func kWeighting(rate: Double) -> (shelf: Biquad, highpass: Biquad) {
        let k = tan(.pi * 1_681.974450955533 / rate)
        let q = 0.7071752369554196
        let high = pow(10, 3.999843853973347 / 20), mid = pow(high, 0.4996667741545416)
        let shelf = Biquad(high + mid * k / q + k * k, 2 * (k * k - high), high - mid * k / q + k * k,
                           1 + k / q + k * k, 2 * (k * k - 1), 1 - k / q + k * k)
        let low = tan(.pi * 38.13547087602444 / rate), lowQ = 0.5003270373238773
        let a0 = 1 + low / lowQ + low * low
        let highpass = Biquad(1, -2, 1, 1, 2 * (low * low - 1) / a0, (1 - low / lowQ + low * low) / a0)
        return (shelf, highpass)
    }
}
