import Foundation

enum WaveEffect: String, CaseIterable, Identifiable, Sendable {
    case gain = "Change Volume"
    case normalize = "Peak Normalise"
    case noise = "Noise Reduction"
    case fadeIn = "Fade In"
    case fadeOut = "Fade Out"
    case invert = "Invert"
    case reverse = "Reverse"
    case offset = "Remove DC Offset"
    case lowpass = "Low-pass Filter"
    case highpass = "High-pass Filter"
    case gate = "Noise Gate"
    case compressor = "Compressor"
    case echo = "Echo"
    case reverb = "Reverb"
    case pan = "Stereo Pan"
    case reduceVocals = "Reduce Centre"
    var id: Self { self }

    var parameter: (label: String, range: ClosedRange<Double>, initial: Double)? {
        switch self {
        case .gain: ("Gain (dB)", -60...24, -3)
        case .normalize: ("Peak target (dBFS)", -36...0, -1)
        case .noise: ("Noise profile scale (%)", 0...400, 75)
        case .lowpass, .highpass: ("Cutoff (Hz)", 20...20_000, 1000)
        case .gate, .compressor: ("Threshold (dBFS)", -80...0, self == .gate ? -45 : -14)
        case .echo: ("Delay (ms)", 10...1500, 280)
        case .reverb, .reduceVocals: ("Amount (%)", 0...100, 50)
        case .pan: ("Balance (left −100, right +100)", -100...100, 0)
        default: nil
        }
    }

    static let fftParameters = [EffectParameter("fftSize", "FFT window (samples)", 256...16384, 1024),
                                EffectParameter("overlap", "Window overlap", 2...16, 2)]

    var parameters: [EffectParameter] {
        var result = parameter.map { [EffectParameter("value", $0.label, $0.range, $0.initial)] } ?? []
        switch self {
        case .fadeIn, .fadeOut:
            result += [.init("fromGain", "Start level (dB)", -160...24, self == .fadeIn ? -160 : 0),
                       .init("toGain", "End level (dB)", -160...24, self == .fadeIn ? 0 : -160),
                       .init("fadeLaw", "Interpolation", 0...1, 0),
                       .init("fadeDuration", "Fade duration (s)", 0...3_600, 0)]
        case .normalize:
            result.append(.init("independentChannels", "Normalise each channel independently", 0...1, 0))
        case .noise:
            result += [.init("profile", "Noise profile", 0...3, 0), .init("time", "Analysis position in selection (%)", 0...100, 0),
                       .init("noiseLimiter", "Limit spectral peaks to the shape", 0...1, 0), .init("averaging", "Averaging time (s)", 0.01...10, 0.25)] + Self.fftParameters +
                      [.init("noiseMaximum", "Maximum attenuation (dB)", 0...80, AudioEffects.NoiseControls.defaultMaximum),
                       .init("noiseRecovery", "Spectral recovery (ms)", 0...500, 0),
                       .init("noiseLinkEnabled", "Link channel attenuation", 0...1, 0),
                       .init("noiseOnly", "Output the removed noise", 0...1, 0)]
        case .echo:
            result.insert(.init("echoTiming", "Delay timing", 0...1, 0), at: 0)
            result += [.init("echoTempo", "Tempo (BPM)", 20...400, 120),
                       .init("echoNote", "Note length", 0...Double(DelayEffects.echoNotes.count - 1), 5),
                       .init("wet", "Echo level (%)", 0...200, 45), .init("sourceLevel", "Source level (%)", 0...200, 100),
                       .init("feedback", "Feedback (%)", -99...99, 36), .init("echoCount", "Number of echoes", 1...128, 32),
                       .init("echoSeries", "Apply echo level to each successive repeat", 0...1, 0), .init("pingPong", "Alternate stereo channels", 0...1, 0),
                       .init("tail", "Generate tail", 0...1, 0)]
        case .reverb:
            result += [.init("sourceLevel", "Source level (%)", 0...200, 100),
                       .init("decay", "Reverb time (s)", 0.05...20, 0.8), .init("preDelay", "Pre-delay (ms)", 0...500, 0),
                       .init("delayScale", "Delay scale (%)", 10...400, 100),
                       .init("damping", "High-frequency damping (Hz)", 500...20_000, 6000),
                       .init("stereoWidth", "Stereo width (%)", 0...150, 100), .init("tail", "Generate tail", 0...1, 0)]
        case .gate, .compressor:
            if self == .gate {
                result += [.init("hysteresis", "Hysteresis (dB)", 0...24, 0),
                           .init("release", "Open time (ms)", 1...5000, 80), .init("attack", "Close time (ms)", 0.1...500, 3),
                           .init("reduction", "Maximum reduction (%)", 0...100, 100), .init("ignoreMS", "Ignore sounds shorter than (ms)", 0...5000, 0),
                           .init("hold", "Ignore silence shorter than (ms)", 0...5000, 0)]
            } else {
                result += [.init("ratio", "Compression ratio", 1...100, 4), .dynamicsKnee, .dynamicsDetector,
                           .init("attack", "Attack (ms)", 0.1...500, 3), .init("release", "Release (ms)", 1...5000, 80),
                           .init("independent", "Process channels independently", 0...1, 0),
                           .init("gain", "Output gain (dB)", -24...24, 0), .dynamicsMix]
            }
        case .reduceVocals:
            result += [.init("restoreStereo", "Mix cancellation with bandstop-filtered stereo", 0...1, 0),
                       .init("cancelGain", "Cancellation gain (dB)", -100...18, -6), .init("bandLevel", "Bandstop gain (dB)", -100...18, -6),
                       .init("bandFrom", "Bandstop from (Hz)", 1...96_000, 200), .init("bandTo", "Bandstop to (Hz)", 2...96_000, 12_500)]
        case .pan: result += [.init("volumeOnly", "Change volume only", 0...1, 1)]
        case .lowpass, .highpass:
            result += [.init("referenceFilter", "Use second-order cascade filters", 0...1, 0), .init("sections", "Filter stages", 1...20, 5), .init("poles", "Filter slope", 1...20, 1), .init("sweep", "Sweep cutoff over selection", 0...1, 0),
                       .init("toCutoff", "Final cutoff (Hz)", 20...20_000, 5000)]
        case .offset:
            result += [.init("tracking", "Track changes over (s, zero for whole selection)", 0...60, 0)]
        default: break
        }
        return result
    }

    @concurrent func render(_ input: AudioClip, values: [String: Double], clipboard: AudioClip?) async throws -> AudioClip {
        try Task.checkCancellation()
        var settings = values
        // Values may originate outside the current form, such as a saved chain. Validate and
        // fill every known parameter before any DSP uses it.
        for p in parameters {
            let value = values[p.id] ?? p.initial
            guard p.accepts(value) else { throw AudioEditError.invalidParameter }
            settings[p.id] = value
        }
        guard input.frameCount > 0 else { return input }
        let value = settings["value"] ?? 0
        switch self {
        case .gain: return try AudioEffects.gain(input, decibels: value)
        case .normalize: return try AudioEffects.normalize(input, peakDB: value, independentChannels: values["independentChannels"] == 1)
        case .fadeIn, .fadeOut:
            return try AudioEffects.fade(input, fromDB: settings["fromGain"]!, toDB: settings["toGain"]!,
                                         logarithmic: settings["fadeLaw"] == 1, seconds: settings["fadeDuration"]!, atEnd: self == .fadeOut)
        case .invert: return try AudioEffects.invert(input)
        case .reverse: return try AudioEffects.reverse(input)
        case .noise:
            let window = Int(settings["fftSize"]!)
            let profile: AudioEffects.NoiseProfile
            switch settings["profile"] {
            // Build a reference window within the selection. A short clip supplies only its
            // available frames.
            case 1:
                let available = max(0, input.frameCount - window)
                let first = min(available, Int((Double(available) * (settings["time"]! / 100)).rounded(.down)))
                profile = .reference(input.sliced(first..<(first + min(window, input.frameCount - first))))
            case 2: profile = .average(seconds: settings["averaging"]!)
            case 3: profile = .shape(try EffectEnvelope.noise.read(settings), limitPeaks: settings["noiseLimiter"] == 1)
            default:
                guard let clipboard, clipboard.frameCount > 0 else { throw EffectError.noNoiseProfile }
                profile = .reference(clipboard)
            }
            let controls = AudioEffects.NoiseControls(maximumDB: settings["noiseMaximum"]!,
                                                     recoveryMS: settings["noiseRecovery"]!, linked: settings["noiseLinkEnabled"] == 1)
            return try AudioEffects.reduceNoise(input, profile: profile, strength: value / 100, fftSize: window,
                                                overlap: Int(settings["overlap"]!), noiseOnly: settings["noiseOnly"] == 1,
                                                controls: controls)
        case .reduceVocals where settings["restoreStereo"] == 1:
            guard input.channelCount == 2 else { throw EffectError.stereoRequired }
            let from = settings["bandFrom"]!, to = settings["bandTo"]!, nyquist = input.sampleRate / 2
            guard from < to else { throw AudioEditError.invalidParameter }
            let stopped: AudioClip
            // Choose the valid part of the requested band at this sample rate. The retained
            // stereo signal needs no filter if the entire band starts beyond Nyquist.
            if from >= nyquist {
                stopped = input
            } else if to >= nyquist {
                stopped = try FilterEffects.cascade(input, highpass: false, settings: ["value": from, "poles": 2], firstOrder: true)
            } else {
                stopped = try FilterEffects.bandFilter(input, stop: true, settings: ["fromHz": from, "toHz": to, "sweep": 0, "sections": 2])
            }
            let cancellation = settings["cancelGain"]! <= -100 ? 0 : pow(10, settings["cancelGain"]! / 20)
            let retained = settings["bandLevel"]! <= -100 ? 0 : pow(10, settings["bandLevel"]! / 20)
            return try input.processing { samples, start in
                let filtered = stopped.interleaved(start..<(start + samples.count / 2))
                for i in stride(from: 0, to: samples.count, by: 2) {
                    let difference = (samples[i] - samples[i + 1]) * cancellation
                    samples[i] = difference + retained * filtered[i]
                    samples[i + 1] = difference + retained * filtered[i + 1]
                }
            }
        case .lowpass, .highpass:
            return try FilterEffects.cascade(input, highpass: self == .highpass, settings: settings,
                                             firstOrder: settings["referenceFilter"] != 1)
        case .gate: return try NoiseGateEffect.render(input, settings: settings)
        case .compressor: return try AdvancedDynamics.compressRatio(input, threshold: value, settings: settings)
        case .echo: return try DelayEffects.echo(input, settings: settings)
        case .reverb: return try DelayEffects.reverb(input, settings: settings)
        case .offset, .pan, .reduceVocals: return try renderBlocks(input, settings: settings)
        }
    }

    // Apply these effects through the clip’s bounded streaming transform. Offset removal can
    // first measure the entire input or carry a running estimate across blocks.
    private func renderBlocks(_ input: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let channels = input.channelCount, rate = input.sampleRate, value = settings["value"] ?? 0
        if self == .reduceVocals && channels != 2 || self == .pan && !channels.isMultiple(of: 2) { throw EffectError.stereoRequired }
        let mixPan = settings["volumeOnly"] == 0
        let curve = self == .pan ? try EffectEnvelope.balance.read(settings) : nil
        let last = Double(max(1, input.frameCount - 1))
        var prior = Array(repeating: 0.0, count: channels)
        let tracking = settings["tracking"] ?? 0
        let response = tracking > 0 ? exp(-1 / (tracking * rate)) : 1
        if self == .offset {
            // Zero tracking means a fixed offset for each channel. Measure its mean across
            // the input before changing any samples.
            if tracking == 0 {
                for start in stride(from: 0, to: input.frameCount, by: 8192) {
                    try Task.checkCancellation()
                    let data = input.interleaved(start..<(start + min(8192, input.frameCount - start)))
                    for i in data.indices { prior[i % channels] += data[i] / Double(input.frameCount) }
                }
            } else { prior = input.interleaved(0..<1) }
        }
        return try input.processing { samples, start in
            for offset in stride(from: 0, to: samples.count, by: channels) {
                if self == .reduceVocals {
                    let centre = (samples[offset] + samples[offset + 1]) * value / 200
                    samples[offset] -= centre
                    samples[offset + 1] -= centre
                } else if let curve {
                    // Use the document frame offset supplied to this block to keep the curve
                    // continuous across block boundaries.
                    let balance = curve.value(at: Double(start + offset / channels) / last * 100) / 100
                    for pair in stride(from: offset, to: offset + channels, by: 2) {
                        let left = samples[pair], right = samples[pair + 1]
                        samples[pair] = left * (1 - max(0, balance)) + (mixPan ? right * max(0, -balance) : 0)
                        samples[pair + 1] = right * (1 + min(0, balance)) + (mixPan ? left * max(0, balance) : 0)
                    }
                } else {
                    for ch in 0..<channels {
                        let x = samples[offset + ch]
                        prior[ch] = response * prior[ch] + (1 - response) * x
                        samples[offset + ch] = x - prior[ch]
                    }
                }
            }
        }
    }

}

enum EffectError: LocalizedError {
    case noNoiseProfile, stereoRequired
    var errorDescription: String? {
        switch self {
        case .noNoiseProfile: "Copy a noise-only selection first, then select the audio to clean."
        case .stereoRequired: "This effect requires a stereo selection."
        }
    }
}
