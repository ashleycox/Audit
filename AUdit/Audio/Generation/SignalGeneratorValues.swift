import Foundation

enum SignalGeneratorKind: String, CaseIterable, Sendable {
    case tone, noise, silence

    var parameters: [SignalGeneratorParameter] {
        switch self {
        case .tone: [.length, .duration, .wave, .pulseWidth, .harmonics, .sweep, .frequency, .endFrequency, .phase, .toneChannels, .relativePhase, .level]
        case .noise: [.length, .duration, .color, .spectrum, .distribution, .lowCut, .highCut, .seed, .independentChannels, .level]
        case .silence: [.length, .duration]
        }
    }
}

enum SignalGeneratorParameter: String {
    case length, toneChannels, relativePhase
    case duration, wave, pulseWidth, harmonics, sweep, frequency, endFrequency, phase, level
    case color, spectrum, distribution, lowCut, highCut, seed, independentChannels

    func key(in kind: SignalGeneratorKind) -> String { "defaults." + kind.rawValue + "." + rawValue }

    func label(in kind: SignalGeneratorKind) -> String {
        switch self {
        case .length: "Insertion length"
        case .toneChannels: "Channel signals"
        case .relativePhase: "Phase per channel (degrees)"
        case .duration: "Duration (seconds)"
        case .wave: "Waveform"
        case .pulseWidth: "Pulse width (%)"
        case .harmonics: "Harmonic weights"
        case .sweep: "Frequency sweep"
        case .frequency: "Frequency (Hz)"
        case .endFrequency: "End frequency (Hz)"
        case .phase: "Starting phase (degrees)"
        case .level: kind == .tone ? "Amplitude (dBFS)" : "Peak level (dBFS)"
        case .color: "Noise colour"
        case .spectrum: "Spectrum points"
        case .distribution: "Source distribution"
        case .lowCut: "Low cutoff (Hz)"
        case .highCut: "High cutoff (Hz)"
        case .seed: "Random seed"
        case .independentChannels: "Channel signals"
        }
    }

    func factory(sampleRate: Double? = nil) -> String {
        let rate = sampleRate ?? 44_100
        let format = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.significantDigits(1...12))
        switch self {
        case .length: return "Duration"
        case .toneChannels: return "Identical"
        case .relativePhase: return "90"
        case .duration: return "1"
        case .wave: return ToneGenerator.Wave.sine.rawValue
        case .frequency: return min(440, rate / 4).formatted(format)
        case .endFrequency: return min(880, rate / 3).formatted(format)
        case .phase, .lowCut: return "0"
        case .level: return "-12"
        case .pulseWidth: return "50"
        case .harmonics: return "1 0.5@90 0.25"
        case .sweep: return ToneGenerator.Sweep.fixed.rawValue
        case .color: return NoiseGenerator.Color.white.rawValue
        case .distribution: return NoiseGenerator.Distribution.uniform.rawValue
        case .spectrum:
            return min(20, rate / 16).formatted(format) + "@-12 " + min(1_000, rate / 4).formatted(format) + "@0"
        case .highCut, .seed: return ""
        case .independentChannels: return "Independent"
        }
    }

    var choices: [String]? {
        switch self {
        case .length: ["Duration", "Selection when marked"]
        case .toneChannels: ["Identical", "Phase offset"]
        case .wave: ToneGenerator.Wave.allCases.map(\.rawValue)
        case .sweep: ToneGenerator.Sweep.allCases.map(\.rawValue)
        case .color: NoiseGenerator.Color.allCases.map(\.rawValue)
        case .distribution: NoiseGenerator.Distribution.allCases.map(\.rawValue)
        case .independentChannels: ["Independent", "Identical"]
        default: nil
        }
    }
}

/// Keep the failing parameter with its explanation so the sheet can
/// identify it without guessing from a translated message.
struct SignalIssue: Sendable {
    let field: SignalGeneratorParameter
    let message: String

    init(_ field: SignalGeneratorParameter, _ message: String) {
        self.field = field
        self.message = message
    }
}

/// Generator text fields keep incomplete edits local. Only a valid group of options becomes a default.
struct SignalGeneratorValues: Equatable {
    let kind: SignalGeneratorKind
    private var values: [SignalGeneratorParameter: String]
    private let locale: Locale

    init(_ kind: SignalGeneratorKind, defaults: UserDefaults, sampleRate: Double? = nil, locale: Locale = .current) {
        self.kind = kind
        self.locale = locale
        var initial = [SignalGeneratorParameter: String]()
        for parameter in kind.parameters {
            let stored = defaults.string(forKey: parameter.key(in: kind))
            let value = stored.flatMap { (parameter.choices?.contains($0) ?? true) ? $0 : nil }
                ?? parameter.factory(sampleRate: sampleRate)
            initial[parameter] = value.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
        }
        values = initial
    }

    subscript(parameter: SignalGeneratorParameter) -> String {
        get { values[parameter] ?? "" }
        set { values[parameter] = newValue }
    }

    func shows(_ parameter: SignalGeneratorParameter) -> Bool {
        switch parameter {
        case .relativePhase: self[.toneChannels] == "Phase offset"
        case .pulseWidth: self[.wave] == ToneGenerator.Wave.pulse.rawValue
        case .harmonics: self[.wave] == ToneGenerator.Wave.harmonics.rawValue
        case .endFrequency: self[.sweep] != ToneGenerator.Sweep.fixed.rawValue
        case .spectrum: self[.color] == NoiseGenerator.Color.spectrum.rawValue
        default: true
        }
    }

    private func normalized(_ parameter: SignalGeneratorParameter) -> String {
        self[parameter].trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
            .replacingOccurrences(of: "−", with: "-")
    }

    private func number(_ parameter: SignalGeneratorParameter) -> Double { Double(normalized(parameter)) ?? .nan }

    var duration: Double { number(.duration) }

    func usesSelection(_ selection: Range<Int>) -> Bool {
        !selection.isEmpty && self[.length] == "Selection when marked"
    }

    func insertionFrames(rate: Double, selection: Range<Int>) -> Int {
        if usesSelection(selection) { return selection.count }
        return Int(exactly: (duration * rate).rounded()) ?? 0
    }

    var tone: ToneGenerator {
        ToneGenerator(wave: ToneGenerator.Wave(rawValue: self[.wave]) ?? .sine,
                      sweep: ToneGenerator.Sweep(rawValue: self[.sweep]) ?? .fixed,
                      frequency: number(.frequency), endFrequency: number(.endFrequency),
                      phaseDegrees: number(.phase), phaseStep: shows(.relativePhase) ? number(.relativePhase) : 0,
                      dutyPercent: number(.pulseWidth),
                      harmonics: ToneGenerator.Harmonic.parse(normalized(.harmonics)) ?? [], amplitudeDB: number(.level))
    }

    var noise: NoiseGenerator {
        NoiseGenerator(color: NoiseGenerator.Color(rawValue: self[.color]) ?? .white,
                       distribution: NoiseGenerator.Distribution(rawValue: self[.distribution]) ?? .uniform,
                       peakDB: number(.level), lowCut: number(.lowCut),
                       highCut: normalized(.highCut).isEmpty ? nil : number(.highCut),
                       independentChannels: self[.independentChannels] == "Independent",
                       seed: UInt64(normalized(.seed)), spectrum: NoiseGenerator.parseSpectrum(normalized(.spectrum)) ?? [])
    }

    func initial(_ parameter: SignalGeneratorParameter, rate: Double?) -> String {
        parameter.factory(sampleRate: rate).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    func validationError(sampleRate: Double? = nil, checkDuration: Bool = true) -> String? {
        issue(sampleRate: sampleRate, checkDuration: checkDuration)?.message
    }

    func issue(sampleRate: Double? = nil, checkDuration: Bool = true) -> SignalIssue? {
        if checkDuration, !(duration > 0 && duration <= 86_400) ||
            sampleRate.map({ Int(exactly: (duration * $0).rounded()) ?? 0 < 1 }) == true {
            return SignalIssue(.duration, "Enter a duration of at least one sample frame and up to 24 hours.")
        }
        // A default may be intended for a different document rate. The sheet checks its actual Nyquist limit.
        let rate = sampleRate ?? Double(UInt32.max)
        switch kind {
        case .silence: return nil
        case .tone: return tone.issue(rate: rate)
        case .noise:
            if !normalized(.seed).isEmpty && noise.seed == nil {
                return SignalIssue(.seed, "Enter a nonnegative 64-bit integer seed, or leave it blank.")
            }
            return noise.issue(rate: rate)
        }
    }

    /// Store only parameters used by this sound. A pulse-width draft
    /// should not invalidate a sine wave. Selection lengths are rules,
    /// never frame counts copied from the current document.
    var presetFields: [String: String] {
        Dictionary(uniqueKeysWithValues: kind.parameters.filter(shows).map { ($0.rawValue, normalized($0)) })
    }

    /// Rebuild dependent fields from their factory values so a previously
    /// edited waveform cannot supply hidden settings to the next preset.
    /// Check against the destination rate in the sheet, where the user can
    /// fix frequencies outside the current document's range.
    init?(_ kind: SignalGeneratorKind, preset: [String: String], sampleRate: Double? = nil, locale: Locale = .current) {
        self.kind = kind
        self.locale = locale
        values = [:]
        for parameter in kind.parameters {
            let text = preset[parameter.rawValue] ?? parameter.factory(sampleRate: sampleRate)
            if let choices = parameter.choices, !choices.contains(text) { return nil }
            values[parameter] = text.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
        }
        guard presetFields == preset, validationError() == nil else { return nil }
    }

    func save(in defaults: UserDefaults, changesFrom previous: Self? = nil) {
        guard validationError() == nil else { return }
        // Persist only settings that apply to the current generator mode. Hidden fields keep
        // their previous defaults.
        for parameter in kind.parameters where shows(parameter) {
            let key = parameter.key(in: kind)
            let value = normalized(parameter)
            // Editing one field must preserve pins on other factory values.
            // An explicit choice of the factory value takes precedence over
            // a different inherited value until the user removes the pin.
            if let previous {
                if value != previous.normalized(parameter) { defaults.set(value, forKey: key) }
            } else if value == parameter.factory() { defaults.removeObject(forKey: key) }
            else if defaults.string(forKey: key) != value { defaults.set(value, forKey: key) }
        }
    }
}
