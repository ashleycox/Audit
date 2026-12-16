import Foundation

extension EffectDefinition {
    func defaults(channels: Int) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: parameters(for: channels).map { ($0.id, $0.initial) })
    }

    func assignParameter(_ parameter: EffectParameter, value: Double, to values: inout [String: Double]) {
        values[parameter.id] = value
        guard self.title == CatalogEffect.multiband.rawValue, values["linkBandSettings"] == 1 else { return }
        let bands = ["low", "mid", "high", "upper"]
        for band in bands where parameter.id.hasPrefix(band) {
            let field = String(parameter.id.dropFirst(band.count))
            guard ["Mode", "Enabled", "Threshold", "Ratio", "Knee", "Gain", "Attack", "Release"].contains(field) else { return }
            for other in bands { values[other + field] = value }
            return
        }
    }

    func envelope(for values: [String: Double]) -> EffectEnvelope? {
        switch self {
        case .catalog(.shapeVolume): .volume
        case .catalog(.dynamics): .dynamics
        case .catalog(.doppler): .speed
        case .catalog(.spectrum): .spectrum
        case .basic(.pan): .balance
        case .basic(.noise) where values["profile"] == 3: .noise
        default: nil
        }
    }

    func requiresClipboard(_ values: [String: Double]) -> Bool {
        switch self {
        case .basic(.noise): (values["profile"] ?? 0) == 0
        case .catalog(.censor): values["censorSource"] == 5
        case .catalog(.mechanize): values["modulator"] == 3
        case .catalog(.voiceOver): true
        default: false
        }
    }

    func supports(channels: Int) -> Bool {
        switch self {
        case .basic(.pan): channels >= 2 && channels.isMultiple(of: 2)
        case .basic(.reduceVocals), .catalog(.stereoCenter), .catalog(.channelMixer), .catalog(.maxMatch): channels == 2
        default: channels > 0
        }
    }

    private func allParameters(for channels: Int, values: [String: Double]) -> [EffectParameter] {
        var result = parameters(for: channels)
        if case .catalog(let effect) = self { result += effect.additionalParameters(values: values) }
        return result
    }

    // Visibility follows the mode and channel layout. Hidden controls can still have saved
    // defaults, so use the full definition when determining stored parameters.
    func visibleParameters(for channels: Int, values: [String: Double]) -> [EffectParameter] {
        allParameters(for: channels, values: values).filter { p in
            if envelope(for: values)?.replacesParameter(p.id) == true { return false }
            if case .catalog(.restoreGaps) = self {
                if p.id == "floorDB" { return values["repairType"] != 2 }
                if p.id == "peakDB" { return values["repairType"] != 1 }
            }
            if case .basic(.normalize) = self, channels == 1 && p.id == "independentChannels" { return false }
            if case .basic(.echo) = self {
                if p.id == "value" { return values["echoTiming"] != 1 }
                if p.id == "echoTempo" || p.id == "echoNote" { return values["echoTiming"] == 1 }
                if p.id == "pingPong" { return channels == 2 }
            }
            if case .basic(.reverb) = self, p.id == "stereoWidth" { return channels == 2 }
            if case .catalog(.offset) = self {
                if p.id == "offset" { return values["separateOffsets"] != 1 }
                if p.id.hasPrefix("offset.") { return values["separateOffsets"] == 1 }
            }
            if case .catalog(.equalizer) = self {
                if p.id.hasPrefix("eq7_") { return values["equalizerLayout"] == 1 }
                if p.id.hasPrefix("band_") { return values["equalizerLayout"] != 1 }
            }
            if case .catalog(.multiband) = self {
                if p.id.hasPrefix("upper") && values["activeBands"] != 4 { return false }
                let perBand = values["perBandTiming"] == 1
                if ["attack", "release"].contains(p.id) { return !perBand }
                if p.id.hasSuffix("Attack") || p.id.hasSuffix("Release") { return perBand }
                if p.id.hasSuffix("Ratio") { return (values[String(p.id.dropLast(5)) + "Mode"] ?? 0) < 2 }
            }
            if case .catalog(let effect) = self, effect == .bandpass || effect == .bandstop {
                let edges = values["rangeMode"] == 1
                if ["frequency", "q"].contains(p.id) { return !edges }
                if ["fromHz", "toHz", "sweep", "sections"].contains(p.id) { return edges }
                if ["endFromHz", "endToHz"].contains(p.id) { return edges && values["sweep"] == 1 }
            }
            if case .catalog(.compression) = self {
                let mode = values["compressMode"] ?? 0
                if ["multiplier", "anticipate", "smooth"].contains(p.id) { return mode == 1 || mode == 2 }
                if ["ratio", "knee", "detector"].contains(p.id) { return mode == 0 }
                if ["attack", "gain", "dynamicsMix"].contains(p.id) { return mode != 3 }
            }
            if channels == 1 && p.id == "independent" {
                switch self {
                case .basic(.compressor), .catalog(.compression), .catalog(.multiband): return false
                default: break
                }
            }
            if case .catalog(.parametric) = self {
                let field = p.id.split(separator: ".").last.map(String.init) ?? p.id
                let prefix = String(p.id.dropLast(field.count))
                let shape = ParametricFilterShape(setting: values[prefix + "filterShape"])
                switch field {
                case "q": return !shape.isShelf && (!shape.usesWidth || values["widthUnits"] != 1)
                case "width": return shape.usesWidth && values["widthUnits"] == 1
                case "shelfSlope": return shape.isShelf
                case "gain": return shape.usesGain
                default: break
                }
            }
            if case .basic(.reduceVocals) = self {
                if ["cancelGain", "bandLevel", "bandFrom", "bandTo"].contains(p.id) { return values["restoreStereo"] == 1 }
                if p.id == "value" { return values["restoreStereo"] != 1 }
            }
            if case .catalog(.smoother) = self {
                if p.id == "length" { return values["sampleLength"] == 1 }
                if p.id == "radius" { return values["sampleLength"] != 1 }
            }
            if p.id == "dryMix" { return values["separateMix"] == 1 }
            if ["tremoloRate", "tremoloShape"].contains(p.id) { return (values["tremolo"] ?? 0) > 0 }
            if case .catalog(.pitch) = self {
                if p.id == "pitchScale" { return values["pitchInput"] == 1 }
                if ["semitones", "fineTune"].contains(p.id) { return values["pitchInput"] != 1 }
                if p.id == "spectralPitch" { return values["preserveTempo"] != 0 }
                if ["fftSize", "overlap"].contains(p.id) { return values["preserveTempo"] != 0 && values["spectralPitch"] == 1 }
            }
            if case .catalog(.time) = self {
                let preserve = values["preservePitch"] != 0, algorithm = values["timeAlgorithm"] ?? 0
                if p.id == "timeAlgorithm" { return preserve }
                if ["fftSize", "overlap", "synthPhase", "stn"].contains(p.id) { return preserve && algorithm == 2 }
                if ["windowMS", "searchMS", "similarityOverlap"].contains(p.id) { return preserve && algorithm == 1 }
                let unit = values["timeInput"] ?? 0
                if p.id == "speed" { return unit == 0 }
                if p.id == "duration" { return unit == 1 }
                if ["fromBPM", "toBPM"].contains(p.id) { return unit == 2 }
            }
            if case .basic(let effect) = self, effect == .lowpass || effect == .highpass {
                if p.id == "poles" { return values["referenceFilter"] != 1 }
                if p.id == "sections" { return values["referenceFilter"] == 1 }
            }
            if p.id == "toCutoff" { return values["sweep"] == 1 }
            if case .catalog(.mechanize) = self, p.id == "frequency" { return values["modulator"] != 3 }
            if case .catalog(.censor) = self, p.id == "frequency" { return (values["censorSource"] ?? 0) <= 2 }
            if case .basic(.noise) = self {
                if p.id == "noiseLimiter" { return values["profile"] == 3 }
                if p.id == "noiseMaximum" { return values["profile"] != 3 || values["noiseLimiter"] != 1 }
                if p.id == "noiseLinkEnabled" { return channels > 1 }
                if p.id == "time" { return values["profile"] == 1 }
                if p.id == "averaging" { return values["profile"] == 2 }
            }
            return true
        }
    }

    // Validate the data independently of individual controls. Values can also arrive from
    // presets and chains.
    func accepts(_ values: [String: Double], channels: Int) -> Bool {
        guard supports(channels: channels), allParameters(for: channels, values: values).allSatisfy({ $0.accepts(values[$0.id] ?? $0.initial) }) else { return false }
        if let kind = envelope(for: values), kind.logarithmic {
            let low = values["graphMin"] ?? kind.yRange.lowerBound, high = values["graphMax"] ?? kind.yRange.upperBound
            guard low < high, kind.yRange.contains(low), kind.yRange.contains(high) else { return false }
        }
        if case .catalog(.spectrum) = self, values["dynamicSpectrum"] == 1, (try? SpectrumKeyframe.read(values)) == nil { return false }
        if let kind = envelope(for: values), (try? kind.read(values)) == nil { return false }
        switch self {
        case .catalog(.stereoCenter), .catalog(.frequencyBlend):
            return (values["from"] ?? 0) < (values["to"] ?? 16_000)
        case .basic(.reduceVocals): return values["restoreStereo"] != 1 || (values["bandFrom"] ?? 200) < (values["bandTo"] ?? 12500)
        case .catalog(.bandpass), .catalog(.bandstop):
            return values["rangeMode"] != 1 || ((values["fromHz"] ?? 200) < (values["toHz"] ?? 3800)
                && (values["sweep"] != 1 || (values["endFromHz"] ?? 400) < (values["endToHz"] ?? 6000)))
        case .catalog(.multiband):
            let high = values["high"] ?? 3000
            return (values["low"] ?? 250) < high && (values["activeBands"] != 4 || high < (values["upperSplit"] ?? 8000))
        default: return true
        }
    }

    func filterFormatIssue(_ values: [String: Double], rate: Double) -> String? {
        let nyquist = rate / 2
        switch self {
        case .catalog(.bandpass), .catalog(.bandstop):
            if values["rangeMode"] == 1 {
                let low = values["fromHz"] ?? 200, high = values["toHz"] ?? 3800
                let finalLow = values["endFromHz"] ?? 400, finalHigh = values["endToHz"] ?? 6000
                let sweep = values["sweep"] == 1
                if low >= high || (sweep && finalLow >= finalHigh) {
                    return "Enter each lower frequency below its upper frequency."
                }
                if high >= nyquist || (sweep && finalHigh >= nyquist) {
                    return "Enter upper frequencies below half the sample rate."
                }
            } else if (values["frequency"] ?? 1000) >= nyquist {
                return "Enter a centre frequency below half the sample rate."
            }
        case .catalog(.parametric):
            let count = Int(exactly: values["bandCount"] ?? 1) ?? 0
            guard (1...40).contains(count) else { return nil }
            for index in 0..<count {
                let prefix = index == 0 ? "" : "eq.\(index)."
                let shape = ParametricFilterShape(setting: values[prefix + "filterShape"])
                guard values[prefix + "enabled"] != 0, !shape.usesGain || (values[prefix + "gain"] ?? 0) != 0 else { continue }
                if (values[prefix + "frequency"] ?? 1000) >= nyquist {
                    return "Enter a frequency below half the sample rate for Band \(index + 1)."
                }
                if shape.usesWidth, values["widthUnits"] == 1, (values[prefix + "width"] ?? 1000 / 0.707) >= nyquist {
                    return "Enter a bandwidth below half the sample rate for Band \(index + 1)."
                }
            }
        default: break
        }
        return nil
    }
}
