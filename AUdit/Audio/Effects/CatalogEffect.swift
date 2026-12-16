import Foundation

struct EffectParameter: Identifiable, Sendable {
    let id: String
    let label: String
    let range: ClosedRange<Double>
    let initial: Double

    init(_ id: String, _ label: String, _ range: ClosedRange<Double>, _ initial: Double) {
        self.id = id
        self.label = label
        self.range = range
        self.initial = initial
    }
}

extension EffectParameter {
    static let dynamicsKnee = Self("knee", "Knee (dB)", 0...24, 0)
    static let dynamicsDetector = Self("detector", "Detector", 0...1, 0)
    static let dynamicsMix = Self("dynamicsMix", "Processed mix (%)", 0...100, 100)

    var choices: [(Double, String)] {
        if id.hasSuffix("Mode") && ["low", "mid", "high", "upper"].contains(String(id.dropLast(4))) {
            return [(0, "Compressor"), (1, "Expander"), (2, "Limiter"), (3, "Gate")]
        }
        if id == "filterShape" || id.hasSuffix(".filterShape") {
            return ParametricFilterShape.allCases.map { (Double($0.rawValue), $0.label) }
        }
        return switch id {
        case "repairType": [(0, "Dropouts and clipped peaks"), (1, "Dropouts"), (2, "Clipped peaks")]
        case "echoTiming": [(0, "Milliseconds"), (1, "Tempo")]
        case "echoNote": DelayEffects.echoNotes.enumerated().map { (Double($0.offset), $0.element.label) }
        case "fftSize": [256, 512, 1024, 2048, 4096, 8192, 16384].map { (Double($0), String($0)) }
        case "overlap": [(2, "50%"), (4, "75%"), (8, "87.5%"), (16, "93.75%")]
        case "fadeLaw", "shapeLaw": [(0, "Linear amplitude"), (1, "Linear decibels")]
        case "modulator": [(0, "Sine"), (1, "Triangle"), (2, "Square"), (3, "Clipboard")]
        case "censorSource": [(0, "Tone"), (1, "Buzz"), (2, "Siren"), (3, "Static"), (4, "Gibberish"), (5, "Clipboard"), (6, "Ding"), (7, "Ding dong")]
        case "profile": [(0, "Clipboard"), (1, "Current spectrum"), (2, "Moving average"), (3, "Custom shape")]
        case "clipping": [(0, "Reduce gain to stay below ceiling"), (1, "Allow peaks above ceiling"), (2, "Abort if ceiling is exceeded")]
        case "edges": [(0, "Both"), (1, "Leading only"), (2, "Trailing only")]
        case "waveShape", "tremoloShape": [(0, "Sine"), (1, "Triangle")]
        case "sections", "harmonics": (1...Int(range.upperBound)).map { (Double($0), String($0)) }
        case "compressMode": [(0, "Ratio above threshold"), (1, "Multiply loud audio"), (2, "Multiply quiet audio"), (3, "Sample peak limiter")]
        case "rmsGate": [(0, "All samples"), (1, "Exclude windows below −44 dBFS")]
        case "detector": [(0, "Peak"), (1, "RMS")]
        case "equalizerLayout": [(0, "Ten bands"), (1, "Seven bands")]
        case "timeAlgorithm": [(0, "Apple time-pitch"), (1, "Similarity"), (2, "Frequency-domain")]
        case "pitchInput": [(0, "Semitones and cents"), (1, "Percentage")]
        case "widthUnits": [(0, "Q"), (1, "Bandwidth in Hz")]
        case "timeInput": [(0, "Percentage"), (1, "Target duration"), (2, "Tempo in BPM")]
        case "silenceFade": [(0, "Short crossfade"), (1, "Full crossfade"), (2, "Direct join")]
        case "activeBands": [(3, "Three"), (4, "Four")]
        case "poles": [1, 2, 4, 8, 10, 20].map { (Double($0), String(6 * $0) + " dB/octave") }
        default: []
        }
    }
    var isToggle: Bool { id == "enabled" || id.hasSuffix(".enabled") || id.hasSuffix("Enabled") || ["separateOffsets", "linkBandSettings", "referenceFilter", "independentChannels", "noiseOnly", "tail", "pingPong", "volumeOnly", "sweep", "dynamicSpectrum", "preservePitch", "preserveTempo", "independent", "perBandTiming", "rangeMode", "stereoSweep", "synthPhase", "stn", "spectralPitch", "echoSeries", "noiseLimiter", "sampleLength", "restoreStereo", "separateMix", "anticipate", "smooth"].contains(id) }
    var hasFixedChoices: Bool { isToggle || !choices.isEmpty }
    func accepts(_ number: Double) -> Bool {
        guard range.contains(number) else { return false }
        if isToggle { return number == 0 || number == 1 }
        if ["echoCount", "bandCount"].contains(id) { return number.rounded() == number }
        return choices.isEmpty || choices.contains(where: { $0.0 == number })
    }
}

enum CatalogEffect: String, CaseIterable, Identifiable, Sendable {
    case dynamics = "Dynamics"
    case multiband = "Multiband Compressor"
    case multichannel = "Multichannel Mixer"
    case stereoCenter = "Stereo Center"
    case frequencyBlend = "Frequency Blend"
    case voiceOver = "Voice Over"
    case playbackRate = "Playback Rate"
    case doppler = "Doppler"
    case autoGain = "Auto Gain"
    case shapeVolume = "Shape Volume"
    case maxMatch = "MaxMatch"
    case spectrum = "Spectrum Filter"
    case interpolate = "Interpolate"
    case offset = "Offset"
    case smoother = "Smoother"
    case matchVolume = "Match Volume"
    case loudness = "Loudness"
    case equalizer = "Equalizer"
    case parametric = "Parametric EQ"
    case bandpass = "Bandpass"
    case bandstop = "Bandstop"
    case compression = "Compressor/Expander"
    case channelMixer = "Channel Mixer"
    case flanger = "Flanger"
    case censor = "Censor Tone"
    case mechanize = "Mechanize"
    case adaptiveDenoise = "Adaptive Noise Reduction"
    case humRemoval = "Remove Hum"
    case reduceReverb = "Reduce Reverb"
    case mouthClicks = "Remove Mouth Clicks"
    case restoreGaps = "Reconstruct Damaged Audio"
    case popClick = "Pop/Click"
    case silenceReduction = "Silence Reduction"
    case trimSilence = "Trim Silence"
    case pitch = "Pitch"
    case time = "Time"
    case resample = "Resample"

    var id: String { rawValue }
    var category: String {
        switch self {
        case .adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps: "Restoration"
        case .matchVolume, .loudness, .autoGain, .shapeVolume: "Volume"
        case .equalizer, .parametric, .bandpass, .bandstop, .popClick, .silenceReduction, .spectrum, .smoother: "Filter"
        case .channelMixer, .maxMatch, .stereoCenter: "Stereo"
        case .trimSilence: "Trim"
        default: "Effect"
        }
    }

    var parameters: [EffectParameter] { parameters(channelCount: 2) }

    func parameters(channelCount: Int) -> [EffectParameter] {
        let ceiling = EffectParameter("ceiling", "Maximum sample peak (dBFS)", -24...0, 0)
        let clipping = EffectParameter("clipping", "Peak handling", 0...2, 0)
        let frequency = EffectParameter("frequency", "Centre frequency (Hz)", 20...20_000, 1_000)
        let quality = EffectParameter("q", "Q", 0.1...20, 0.707)
        let threshold = EffectParameter("threshold", "Silence threshold (dBFS)", -100 ... -10, -48)
        switch self {
        case .dynamics:
            return [-100, -50, 0, 50, 100].map { EffectParameter("point_" + String($0), "Output for " + String($0) + "% input (%)", -100...100, Double($0)) }
        case .multiband:
            return [.init("activeBands", "Number of bands", 3...4, 3),
                    .init("low", "Lower crossover (Hz)", 1...24_000, 250), .init("high", "Middle crossover (Hz)", 40...24_000, 3000),
                    .init("linkBandSettings", "Synchronize band settings", 0...1, 0), .init("upperSplit", "Upper crossover (Hz)", 40...96_000, 8000),
                    .init("independent", "Process channels independently", 0...1, 0),
                    .init("perBandTiming", "Individual band timing", 0...1, 0),
                    .init("attack", "Shared attack (ms)", 0.1...300, 10), .init("release", "Shared release (ms)", 1...5000, 120), .dynamicsMix]
                + ["low", "mid", "high", "upper"].flatMap { band -> [EffectParameter] in
                    let name = band.capitalized
                    return [.init(band + "Enabled", name + " band processing", 0...1, 1), .init(band + "Mode", name + " mode", 0...3, 0),
                            .init(band + "Threshold", name + " threshold (dBFS)", -100...0, -18),
                            .init(band + "Ratio", name + " ratio", 1...100, 2),
                            .init(band + "Knee", name + " knee (dB)", 0...90, 0),
                            .init(band + "Gain", name + " gain (dB)", -100...36, 0),
                            .init(band + "Attack", name + " attack (ms)", 0.1...300, 10),
                            .init(band + "Release", name + " release (ms)", 1...5000, 120)]
                }
        case .multichannel:
            return (0..<channelCount).flatMap { output in (0..<channelCount).map { input in
                EffectParameter("mix_\(output)_\(input)", "Input \(input + 1) to output \(output + 1) (%)", -100...100, output == input ? 100 : 0)
            } }
        case .stereoCenter:
            return [.init("center", "Centre gain (dB)", -100...18, 0), .init("left", "Left side gain (dB)", -100...18, 0),
                    .init("right", "Right side gain (dB)", -100...18, 0), .init("from", "From (Hz)", 0...20_000, 100),
                    .init("to", "To (Hz)", 20...192_000, 16_000)] + WaveEffect.fftParameters
        case .frequencyBlend:
            return [.init("pitch", "Pitch shift (%)", 25...400, 100), .init("feedback", "Feedback (dB)", -100 ... -0.1, -9),
                    .init("sustain", "Frequency sustain (%)", 0...99.5, 50), .init("from", "From (Hz)", 0...20_000, 0),
                    .init("to", "To (Hz)", 20...192_000, 20_000), .init("wet", "Wet gain (dB)", -100...6, -6),
                    .init("dry", "Dry gain (dB)", -100...6, 0)] + WaveEffect.fftParameters
        case .voiceOver:
            return [.init("duck", "Background level under voice (dB)", -100...0, -20), .init("voice", "Foreground gain (dB)", -60...12, 0),
                    .init("threshold", "Foreground silence threshold (dBFS)", -80 ... -10, -40),
                    .init("fadeOut", "Fade background down (s)", 0...5, 0.2),
                    .init("fadeIn", "Fade background up (s)", 0...5, 0.4),
                    .init("hold", "Silence allowed (s)", 0...10, 0.4)]
        case .doppler:
            return [.init("start", "Start speed (%)", 25...200, 100), .init("middle", "Middle speed (%)", 25...200, 120),
                    .init("end", "End speed (%)", 25...200, 80), .init("position", "Middle point (%)", 1...99, 50)]
        case .playbackRate:
            return [.init("rate", "Interpret samples at (Hz)", 8_000...384_000, 48_000)]
        case .autoGain:
            return [.init("target", "Target peak (dBFS)", -36...0, -3), .init("maximum", "Maximum gain (dB)", 0...60, 12),
                    .init("response", "Response time (ms)", 0...2_000, 200),
                    .init("interval", "Peak update interval (ms, zero for continuous)", 0...5000, 0),
                    .init("silence", "Ignore levels below (dBFS)", -160...0, -160)]
        case .shapeVolume:
            return [.init("start", "Start gain (dB)", -90...24, 0), .init("middle", "Middle gain (dB)", -90...24, -6),
                    .init("end", "End gain (dB)", -90...24, 0), .init("position", "Middle point (%)", 1...99, 50),
                    .init("shapeLaw", "Interpolation", 0...1, 1)]
        case .maxMatch, .interpolate: return []
        case .offset:
            return [.init("separateOffsets", "Set each channel independently", 0...1, 0), .init("offset", "Shift (% of full scale)", -100...100, 0)] +
                (0..<channelCount).map { .init("offset.\($0)", "Channel \($0 + 1) offset (%)", -1000...1000, 0) }
        case .smoother: return [.init("sampleLength", "Set exact filter length", 0...1, 0), .init("length", "Filter length (samples)", 1...256, 5), .init("radius", "Samples on each side", 1...128, 2), .init("outputGain", "Output gain (dB)", -60...24, 0)]
        case .matchVolume: return [.init("target", "RMS target (dBFS)", -60...0, -18), .init("rmsGate", "RMS measurement", 0...1, 0), clipping, ceiling]
        case .loudness: return [.init("target", "Integrated loudness target (LUFS)", -60...0, -23), clipping, ceiling]
        case .parametric:
            return [.init("bandCount", "Number of EQ bands", 1...40, 1), .init("widthUnits", "Band width units", 0...1, 0),
                    .init("master", "Output gain (dB)", -60...24, 0)] + Self.parametricBand(0)
        case .equalizer, .spectrum:
            let bands = Self.eqBands.map { EffectParameter("band_" + String($0), String($0) + " Hz (dB)", -18...18, 0) }
            if self == .equalizer {
                return [.init("equalizerLayout", "Equalizer layout", 0...1, 0), .init("master", "Master gain (dB)", -60...24, 0)] + bands +
                    Self.referenceEQBands.map { .init("eq7_" + String($0), String($0) + " Hz (dB)", -48...24, 0) }
            }
            return bands + [.init("master", "Master gain (dB)", -90...24, 0), .init("dynamicSpectrum", "Change filter shape over time", 0...1, 0)] + WaveEffect.fftParameters
        case .bandpass, .bandstop:
            return [.init("rangeMode", "Set lower and upper frequencies", 0...1, 0), frequency, quality,
                    .init("fromHz", "Lower frequency (Hz)", 1...96_000, 200), .init("toHz", "Upper frequency (Hz)", 2...96_000, 3800),
                    .init("sweep", "Sweep frequency range", 0...1, 0), .init("endFromHz", "Final lower frequency (Hz)", 1...96_000, 400),
                    .init("endToHz", "Final upper frequency (Hz)", 2...96_000, 6000), .init("sections", "Filter stages", 1...15, 1)]
        case .compression:
            return [.init("compressMode", "Mode", 0...3, 0), .init("multiplier", "Threshold multiplier (dB)", -100...36, -6),
                    .init("anticipate", "Anticipate attack", 0...1, 0), .init("smooth", "Smooth gain changes", 0...1, 1),
                    .init("independent", "Process channels independently", 0...1, 0), .init("threshold", "Threshold (dBFS)", -80...0, -18),
                    .init("ratio", "Ratio (below 1 expands)", 0.25...20, 3), .dynamicsKnee, .dynamicsDetector,
                    .init("attack", "Attack (ms)", 0...5_000, 8),
                    .init("release", "Release (ms)", 0...5_000, 120),
                    .init("gain", "Output gain (dB)", -24...24, 0), .dynamicsMix]
        case .channelMixer:
            return [.init("ll", "Left input to left output (%)", -100...100, 100),
                    .init("rl", "Right input to left output (%)", -100...100, 0),
                    .init("lr", "Left input to right output (%)", -100...100, 0),
                    .init("rr", "Right input to right output (%)", -100...100, 100)]
        case .flanger:
            return [.init("speed", "Sweep rate (Hz)", 0.001...100, 0.5), .init("depth", "Sweep depth (ms)", 0...1000, 3),
                    .init("feedback", "Feedback (%)", -90...90, 30), .init("mix", "Flanger level (%)", -200...200, 45),
                    .init("separateMix", "Set source level independently", 0...1, 0), .init("dryMix", "Source level (%)", -200...200, 100),
                    .init("baseDelay", "Fixed delay (ms)", 0...1500, 0.5), .init("waveShape", "Delay modulator", 0...1, 0),
                    .init("stereoSweep", "Opposite stereo modulation", 0...1, 0), .init("tremolo", "Tremolo depth (%)", 0...100, 0),
                    .init("tremoloRate", "Tremolo frequency (Hz)", 0.05...100, 2), .init("tremoloShape", "Tremolo waveform", 0...1, 0)]
        case .censor: return [.init("censorSource", "Censor source", 0...7, 0), .init("frequency", "Tone frequency (Hz)", 40...8_000, 1_000),
                              .init("level", "Censor level (dB)", -160...12, -12),
                              .init("dryLevel", "Original level (dB)", -160...12, -160), .init("crossfade", "Transition (ms)", 0...500, 0)]
        case .mechanize: return [.init("modulator", "Modulating waveform", 0...3, 0), .init("frequency", "Modulation frequency (Hz)", 0.1...10_000, 40),
                                 .init("mix", "Modulation mix (%)", 0...100, 100)]
        case .adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps:
            return RestorationSuite.parameters(for: self)
        case .popClick: return [.init("sensitivity", "Impulse threshold (dBFS)", -100 ... -3, -24), .init("tolerance", "Tolerance (%)", 100...10_000, 500)]
        case .silenceReduction:
            return [threshold, .init("minimum", "Minimum silence (s)", 0.001...30, 0.6),
                    .init("keep", "Maximum silence to keep (s)", 0...10, 0.15), .init("keepPercent", "Silence to retain (%)", 0...100, 100),
                    .init("silenceFade", "Join reduced silences", 0...2, 0)]
        case .trimSilence: return [threshold, .init("edges", "Trim edges", 0...2, 0), .init("keep", "Padding to retain at each end (s)", 0...10, 0.02)]
        case .pitch: return [.init("semitones", "Pitch shift (semitones)", -24...24, 0), .init("preserveTempo", "Preserve tempo", 0...1, 1), .init("pitchInput", "Set pitch by", 0...1, 0), .init("pitchScale", "Pitch scale (%)", 25...400, 100), .init("fineTune", "Fine tune (cents)", -100...100, 0), .init("spectralPitch", "Use adjustable FFT synthesis", 0...1, 0)] + WaveEffect.fftParameters
        case .time: return [.init("timeInput", "Set tempo by", 0...2, 0), .init("speed", "Tempo (% of original)", 25...400, 100),
                            .init("duration", "Target duration (s)", 0.000001...1_000_000, 1),
                            .init("fromBPM", "Original tempo (BPM)", 1...1000, 120), .init("toBPM", "New tempo (BPM)", 1...1000, 120),
                            .init("preservePitch", "Preserve pitch", 0...1, 1), .init("timeAlgorithm", "Time-stretch algorithm", 0...2, 0),
                            .init("similarityOverlap", "Similarity overlap (%)", 5...95, 40), .init("windowMS", "Similarity window (ms)", 1...500, 30), .init("searchMS", "Similarity search (ms)", 0...100, 10),
                            .init("stn", "Separate transients, noise and tonal components", 0...1, 0), .init("synthPhase", "Oscillator synthesis", 0...1, 0)] + WaveEffect.fftParameters
        case .resample: return [.init("rate", "Output sample rate (Hz)", 8_000...384_000, 48_000)]
        }
    }

    private static func parametricBand(_ index: Int) -> [EffectParameter] {
        let prefix = index == 0 ? "" : "eq.\(index)."
        let label = "Band \(index + 1) "
        return [.init(prefix + "enabled", label + "enabled", 0...1, 1),
                .init(prefix + "filterShape", label + "type", 0...5, 0),
                .init(prefix + "frequency", label + "frequency (Hz)", 1...96_000, 1000),
                .init(prefix + "q", label + "Q", 0.01...1000, 0.707),
                .init(prefix + "width", label + "bandwidth (Hz)", 0.01...192_000, 1000 / 0.707),
                .init(prefix + "shelfSlope", label + "shelf slope", 0.1...1, 1),
                .init(prefix + "gain", label + "gain (dB)", -100...30, 0)]
    }

    func additionalParameters(values: [String: Double]) -> [EffectParameter] {
        guard self == .parametric, let count = Int(exactly: values["bandCount"] ?? 1),
              (2...40).contains(count) else { return [] }
        return (1..<count).flatMap(Self.parametricBand)
    }

    static let referenceEQBands = [60, 150, 400, 1000, 2400, 6000, 15000]
    static let eqBands = [31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    func render(_ clip: AudioClip, values: [String: Double], clipboard: AudioClip? = nil) throws -> AudioClip {
        try Task.checkCancellation()
        var settings = values
        // Use the same definitions as the controls, including channel-specific and mode-specific
        // parameters. Fill missing keys for older presets and validate before dispatch.
        for parameter in parameters(channelCount: clip.channelCount) + additionalParameters(values: values) {
            let number = values[parameter.id] ?? parameter.initial
            guard parameter.accepts(number) else { throw AudioEditError.invalidParameter }
            settings[parameter.id] = number
        }
        if clip.frameCount == 0 { return clip }
        switch self {
        case .dynamics, .multiband, .multichannel: return try AdvancedDynamics.process(self, clip: clip, settings: settings)
        case .stereoCenter: return try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!)).stereoCenter(clip, settings: settings)
        case .frequencyBlend: return try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!)).frequencyBlend(clip, settings: settings)
        case .voiceOver:
            guard let clipboard, clipboard.frameCount > 0 else {
                throw AudioEditError.unsupportedEncoding("Copy the foreground recording before applying Voice Over.")
            }
            return try VoiceOverlay.render(clip, foreground: clipboard, settings: settings)
        case .doppler: return try DopplerEffect.render(clip, settings: settings)
        case .playbackRate: return try clip.reinterpretingSampleRate(settings["rate"]!.rounded())
        case .autoGain, .shapeVolume, .maxMatch, .interpolate, .offset, .smoother:
            return try WaveformProcessors.render(self, clip: clip, settings: settings)
        case .spectrum:
            if settings["dynamicSpectrum"] == 1 {
                let frames = try SpectrumKeyframe.read(settings)
                return try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!))
                    .filter(clip, keyframes: frames, masterGain: settings["master"]!)
            }
            let curve = try EffectEnvelope.spectrum.read(settings)
            let gain = settings["master"] ?? 0
            if curve.points.allSatisfy({ $0.y + gain == 0 }) { return clip }
            return try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!))
                .filter(clip, curve: curve, masterGain: gain)
        case .matchVolume, .loudness:
            return try LevelAnalysis.apply(clip, loudness: self == .loudness, target: settings["target"]!, ceiling: settings["ceiling"]!, clipping: Int(settings["clipping"]!), gatedRMS: settings["rmsGate"] == 1)
        case .bandpass, .bandstop:
            if settings["rangeMode"] == 1 { return try FilterEffects.bandFilter(clip, stop: self == .bandstop, settings: settings) }
            return try FilterEffects.equalize(clip, effect: self, settings: settings)
        case .parametric, .equalizer:
            return try FilterEffects.equalize(clip, effect: self, settings: settings)
        case .compression: return try AdvancedDynamics.compress(clip, settings: settings)
        case .channelMixer: return try FilterEffects.mix(clip, settings: settings)
        case .flanger: return try FilterEffects.flange(clip, settings: settings)
        case .censor, .mechanize: return try ModulationEffect.render(clip, censor: self == .censor, settings: settings, clipboard: clipboard)
        case .adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps:
            return try RestorationSuite.render(self, clip: clip, settings: settings)
        case .popClick: return try RestorationEffects.removeImpulses(clip, threshold: settings["sensitivity"]!, tolerance: settings["tolerance"]!)
        case .silenceReduction, .trimSilence:
            return try RestorationEffects.reduceSilence(clip, trimEndsOnly: self == .trimSilence, settings: settings)
        case .pitch, .time:
            if self == .pitch {
                let semitones = settings["pitchInput"] == 1 ? 12 * log2(settings["pitchScale"]! / 100) : settings["semitones"]! + settings["fineTune"]! / 100
                if semitones == 0 || (clip.frameCount == 1 && settings["preserveTempo"] == 1) { return clip }
                if settings["preserveTempo"] == 1 && settings["spectralPitch"] != 1 {
                    return try TimePitchEffect.process(clip, semitones: semitones, speed: 1)
                }
                let speed = pow(2, semitones / 12), percent = speed * 100
                let shifted = try DopplerEffect.render(clip, curve: EffectCurve(points: [EnvelopePoint(0, percent), EnvelopePoint(100, percent)], logarithmic: false))
                guard settings["preserveTempo"] == 1 else { return shifted }
                guard shifted.frameCount > 0 else { return clip }
                var result = try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!))
                    .stretch(shifted, speed: 1 / speed, outputLength: clip.frameCount)
                result.cuePoints = clip.cuePoints
                return result
            }
            let speed: Double
            switch settings["timeInput"] {
            case 1: speed = Double(clip.frameCount) / clip.sampleRate / settings["duration"]!
            case 2: speed = settings["toBPM"]! / settings["fromBPM"]!
            default: speed = (settings["speed"] ?? 100) / 100
            }
            guard (0.25...4).contains(speed) else { throw AudioEditError.unsupportedEncoding("Tempo must be between 25% and 400% of the original.") }
            if self == .time && settings["preservePitch"] == 0 {
                return try DopplerEffect.render(clip, curve: EffectCurve(points: [EnvelopePoint(0, speed * 100), EnvelopePoint(100, speed * 100)], logarithmic: false))
            }
            if self == .time && settings["timeAlgorithm"] == 1 {
                return try SimilarityStretch.render(clip, speed: speed, windowMS: settings["windowMS"]!, searchMS: settings["searchMS"]!, overlapPercent: settings["similarityOverlap"]!)
            }
            if self == .time && settings["timeAlgorithm"] == 2 {
                return try SpectralProcessor(size: Int(settings["fftSize"]!), overlap: Int(settings["overlap"]!)).stretch(clip, speed: speed, oscillate: settings["synthPhase"] == 1, separateTransients: settings["stn"] == 1)
            }
            return try TimePitchEffect.process(clip, semitones: settings["semitones"] ?? 0, speed: speed)
        case .resample:
            return try clip.converted(toSampleRate: settings["rate"]!.rounded(), channels: clip.channelCount)
        }
    }
}

extension AudioClip {
    /// The signal processor receives interleaved Float64 samples and their first
    /// source frame. Stateful filters retain their histories between blocks.
    func processing(_ body: (inout [Double], Int) throws -> Void) throws -> Self {
        // Feed the callback a source-relative frame offset and keep the working block bounded. The
        // spool seals the result only after all blocks have been processed.
        let spool = try AudioSpool(sampleRate: sampleRate, channels: channelCount)
        let block = max(1, min(8192, 65536 / channelCount))
        var samples = [Double](repeating: 0, count: min(frameCount, block) * channelCount)
        for start in stride(from: 0, to: frameCount, by: block) {
            try Task.checkCancellation()
            let count = min(block, frameCount - start)
            if samples.count != count * channelCount { samples = [Double](repeating: 0, count: count * channelCount) }
            samples.withUnsafeMutableBufferPointer { copyInterleaved(start..<(start + count), to: $0.baseAddress!) }
            try body(&samples, start)
            guard samples.count == count * channelCount else { throw AudioEditError.invalidFormat }
            try spool.append(samples)
        }
        var result = try spool.finish()
        result.sourceFormat = sourceFormat
        result.cuePoints = cuePoints
        result.namedRanges = namedRanges
        return result
    }
}
