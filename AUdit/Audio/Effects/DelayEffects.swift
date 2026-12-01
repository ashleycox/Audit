import Foundation

enum DelayEffects {
    static let echoNotes: [(label: String, beats: Double)] = [
        ("Sixteenth note", 0.25), ("Eighth-note triplet", 1.0 / 3),
        ("Eighth note", 0.5), ("Quarter-note triplet", 2.0 / 3),
        ("Dotted eighth note", 0.75), ("Quarter note", 1),
        ("Dotted quarter note", 1.5), ("Half note", 2), ("Whole note", 4)
    ]

    static func echo(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let wet = settings["wet"]! / 100, dry = settings["sourceLevel"]! / 100
        guard wet > 0 else { return try sourceOnly(clip, gain: dry) }

        let feedback = settings["feedback"]! / 100
        let interval = settings["echoTiming"] == 1
            ? 60 / settings["echoTempo"]! * echoNotes[Int(settings["echoNote"]!)].beats
            : settings["value"]! / 1000
        // Delay controls are expressed in time, but the tape loop indexes frames. Round after
        // multiplying by the actual clip sample rate.
        let delay = max(1, Int((interval * clip.sampleRate).rounded()))
        let channels = clip.channelCount, stereo = settings["pingPong"] == 1 && channels == 2
        let tail = settings["tail"] == 1
        let requestedCount = Int(settings["echoCount"]!)
        if settings["echoSeries"] == 1 {
            var gains = [Double](), previous = 0.0, direct = 1.0
            for _ in 0..<requestedCount {
                direct *= wet
                previous = direct + feedback * previous
                gains.append(previous)
            }
            while abs(previous * feedback) > 0.00001 {
                previous *= feedback
                gains.append(previous)
            }
            return try echoTaps(clip, delay: delay, gains: gains, dry: dry, stereo: stereo, tail: tail)
        }

        let count = feedback == 0 ? 1 : requestedCount
        if count == 1 || delay > 2_097_152 / channels {
            // A long delay can cost more memory than the source. Read its
            // contributing source blocks directly and keep the memory bounded.
            let gains = (0..<count).map { wet * pow(feedback, Double($0)) }
            return try echoTaps(clip, delay: delay, gains: gains, dry: dry, stereo: stereo, tail: tail)
        }

        let input = try padded(clip, extra: tail ? count * delay : 0)
        guard delay < input.frameCount else { return try sourceOnly(clip, gain: dry) }
        // The feedback ring would normally produce echoes indefinitely. Subtract each source
        // contribution when it reaches the first repeat beyond the requested count.
        let expiredGain = pow(feedback, Double(count))
        let expiry = (count + 1) * delay
        var ring = [Double](repeating: 0, count: delay * channels), head = 0
        return try input.processing { output, start in
            let length = output.count / channels
            let before = max(0, start - expiry), after = min(clip.frameCount, start + length - expiry)
            let expired = before < after ? clip.interleaved(before..<after) : []
            for offset in 0..<length {
                let source = start + offset - expiry
                let hasExpiredSource = source >= before && source < after
                let previous = head * channels
                // Read the crossed returns before either channel feeds back.
                let left = ring[previous], right = stereo ? ring[previous + 1] : 0
                for ch in 0..<channels {
                    let i = offset * channels + ch
                    var reflected = stereo ? (ch == 0 ? right : left) : ring[previous + ch]
                    if hasExpiredSource {
                        let originalChannel = stereo && count.isMultiple(of: 2) ? 1 - ch : ch
                        reflected -= expiredGain * expired[(source - before) * channels + originalChannel]
                    }
                    let original = output[i]
                    ring[previous + ch] = original + feedback * reflected
                    output[i] = dry * original + wet * reflected
                }
                head += 1
                if head == delay { head = 0 }
            }
        }
    }

    private static func echoTaps(_ clip: AudioClip, delay: Int, gains: [Double], dry: Double,
                                 stereo: Bool, tail: Bool) throws -> AudioClip {
        let channels = clip.channelCount
        let input = try padded(clip, extra: tail ? gains.count * delay : 0)
        guard delay < input.frameCount else { return try sourceOnly(clip, gain: dry) }
        return try input.processing { output, start in
            if dry != 1 {
                for index in output.indices { output[index] *= dry }
            }
            let end = start + output.count / channels
            // Only taps with source audio under this block can contribute.
            let first = max(1, (start - clip.frameCount) / delay + 1)
            let last = min(gains.count, (end - 1) / delay)
            guard first <= last else { return }
            for tap in first...last {
                try Task.checkCancellation()
                let gain = gains[tap - 1]
                guard gain != 0 else { continue }
                let shift = tap * delay
                let lower = max(0, start - shift), upper = min(clip.frameCount, end - shift)
                let delayed = clip.interleaved(lower..<upper)
                let offset = (lower + shift - start) * channels
                if stereo && !tap.isMultiple(of: 2) {
                    for i in delayed.indices { output[offset + (i ^ 1)] += gain * delayed[i] }
                } else {
                    for i in delayed.indices { output[offset + i] += gain * delayed[i] }
                }
            }
        }
    }

    static func reverb(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let wet = settings["value"]! / 100, dry = settings["sourceLevel"]! / 100
        guard wet > 0 else { return try sourceOnly(clip, gain: dry) }
        let rate = clip.sampleRate, channels = clip.channelCount, stereo = channels == 2
        let width = settings["stereoWidth"]! / 100, decay = settings["decay"]!
        let preDelayFrames = Int((settings["preDelay"]! * rate / 1000).rounded())
        let scale = settings["delayScale"]! / 100
        // Stagger the arrivals and use odd lengths to avoid a shared factor of two.
        let lengths = [0.0113, 0.0167, 0.0211, 0.0271, 0.0313, 0.0367, 0.0427, 0.0499].map {
            max(1, Int(($0 * rate * scale).rounded())) | 1
        }
        let extra = settings["tail"] == 1 ? preDelayFrames + lengths[7] + Int((decay * rate).rounded(.up)) : 0
        let input = try padded(clip, extra: extra)
        guard preDelayFrames + lengths[0] < input.frameCount else { return try sourceOnly(clip, gain: dry) }

        // The stereo reverb shares one network between its wet outputs, while other layouts
        // allocate an independent network for each channel.
        let buses = stereo ? 1 : channels
        let bufferLimit = 16_777_216
        let delaySamples = lengths.reduce(0, +)
        guard delaySamples <= bufferLimit / buses,
              preDelayFrames <= (bufferLimit - delaySamples * buses) / channels else {
            throw AudioEditError.unsupportedEncoding("The reverb delay buffers exceed the supported size at this channel count and sample rate.")
        }

        let damping = settings["damping"]!
        let dampingMix = damping >= rate / 2 ? 1 : -expm1(-2 * .pi * damping / rate)
        var network = ReverbNetwork(lengths: lengths, buses: buses, rate: rate, decay: decay, dampingMix: dampingMix)
        var preDelay = [Double](repeating: 0, count: preDelayFrames * channels)
        var preDelayHead = 0
        func delayedInput(_ sample: Double, channel: Int) -> Double {
            guard !preDelay.isEmpty else { return sample }
            let index = preDelayHead + channel
            let previous = preDelay[index]
            preDelay[index] = sample
            return previous
        }

        let frames = input.frameCount
        let fadeLength = min(extra, max(2, Int((min(decay / 10, 0.05) * rate).rounded())))
        let fadeStart = frames - fadeLength
        let fadeStep = wet / Double(max(1, fadeLength - 1))
        return try input.processing { samples, start in
            for frame in 0..<(samples.count / channels) {
                let offset = frame * channels
                let position = start + frame
                let gain = position >= fadeStart ? fadeStep * Double(frames - 1 - position) : wet
                if stereo {
                    let left = delayedInput(samples[offset], channel: 0)
                    let right = delayedInput(samples[offset + 1], channel: 1)
                    let reflected = network.process(bus: 0, mid: (left + right) / 2, side: (left - right) / 2)
                    let mid = (reflected * ReverbNetwork.midPattern).sum() / 8
                    let side = (reflected * ReverbNetwork.sidePattern).sum() / 8 * width
                    samples[offset] = dry * samples[offset] + gain * (mid + side)
                    samples[offset + 1] = dry * samples[offset + 1] + gain * (mid - side)
                } else {
                    for channel in 0..<channels {
                        let index = offset + channel
                        let original = samples[index]
                        let reflected = network.process(bus: channel, mid: delayedInput(original, channel: channel))
                        samples[index] = dry * original + gain * (reflected * ReverbNetwork.midPattern).sum() / 8
                    }
                }
                network.advance()
                if !preDelay.isEmpty {
                    preDelayHead += channels
                    if preDelayHead == preDelay.count { preDelayHead = 0 }
                }
            }
        }
    }

    private static func sourceOnly(_ clip: AudioClip, gain: Double) throws -> AudioClip {
        if gain == 1 { return clip }
        return try clip.processing { samples, _ in
            for i in samples.indices { samples[i] *= gain }
        }
    }

    private static func padded(_ clip: AudioClip, extra: Int) throws -> AudioClip {
        guard extra > 0 else { return clip }
        let end = clip.frameCount
        guard extra <= Int.max / MemoryLayout<Double>.stride / clip.channelCount - end else {
            throw AudioEditError.invalidRange
        }
        let silence = try AudioClip.silence(frames: extra, sampleRate: clip.sampleRate, channels: clip.channelCount)
        var result = try clip.replacing(end..<end, with: silence)
        result.cuePoints = clip.cuePoints
        return result
    }

    private struct ReverbNetwork {
        static let midPattern = SIMD8<Double>(1, -1, 1, 1, -1, -1, 1, -1)
        static let sidePattern = SIMD8<Double>(1, 1, -1, 1, 1, -1, -1, -1)
        private let stride: SIMD8<Int>
        private let starts: SIMD8<Int>
        private let ends: SIMD8<Int>
        private let attenuation: SIMD8<Double>
        private let dampingMix: Double
        private var heads: SIMD8<Int>
        private var memory: [Double]
        private var lowPass: [SIMD8<Double>]

        init(lengths: [Int], buses: Int, rate: Double, decay: Double, dampingMix: Double) {
            stride = SIMD8(repeating: buses)
            var offset = 0
            var starts = SIMD8<Int>.zero, ends = starts
            var attenuation = SIMD8<Double>.zero
            for tap in lengths.indices {
                starts[tap] = offset
                offset += lengths[tap] * buses
                ends[tap] = offset
                // Each path loses 60 dB after the target total delay time at DC.
                attenuation[tap] = pow(0.001, Double(lengths[tap]) / (rate * decay))
            }
            self.starts = starts
            self.ends = ends
            self.attenuation = attenuation
            self.dampingMix = dampingMix
            heads = starts
            memory = [Double](repeating: 0, count: offset)
            lowPass = [SIMD8<Double>](repeating: .zero, count: buses)
        }

        mutating func process(bus: Int, mid: Double, side: Double = 0) -> SIMD8<Double> {
            let indices = heads &+ SIMD8(repeating: bus)
            let samples = SIMD8(memory[indices[0]], memory[indices[1]], memory[indices[2]], memory[indices[3]],
                                memory[indices[4]], memory[indices[5]], memory[indices[6]], memory[indices[7]])
            let prior = lowPass[bus]
            let filtered = prior + (samples - prior) * dampingMix
            lowPass[bus] = filtered
            let feedback = Self.scatter(filtered * attenuation)
                + mid * Self.midPattern + side * Self.sidePattern
            for tap in 0..<8 { memory[indices[tap]] = feedback[tap] }
            return samples
        }

        mutating func advance() {
            heads = heads &+ stride
            heads.replace(with: starts, where: heads .== ends)
        }

        /// Normalised Hadamard transform. Feedback spreads among all paths
        /// while the transform preserves energy before per-path attenuation.
        private static func scatter(_ samples: SIMD8<Double>) -> SIMD8<Double> {
            let a = samples[0] + samples[1], b = samples[0] - samples[1]
            let c = samples[2] + samples[3], d = samples[2] - samples[3]
            let e = samples[4] + samples[5], f = samples[4] - samples[5]
            let g = samples[6] + samples[7], h = samples[6] - samples[7]
            let low = SIMD4(a + c, b + d, a - c, b - d)
            let high = SIMD4(e + g, f + h, e - g, f - h)
            let sum = low + high, difference = low - high
            return SIMD8(sum[0], sum[1], sum[2], sum[3], difference[0], difference[1], difference[2], difference[3])
                * 0.3535533905932738
        }
    }
}
