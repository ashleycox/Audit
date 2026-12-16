import Accelerate
import Foundation

/// Numeric values, spoken readings and bars share one scale. Keep the signal in
/// linear amplitude until the final conversion so silence is represented exactly.
struct MeterProfile: Equatable, Sendable {
    enum Signal: String, CaseIterable, Sendable {
        case source = "Source", input = "Input", track = "Track", master = "Master"

        // Keep the original source keys. A linked profile reads these directly,
        // preserving the other signal's settings until it is unlinked.
        func key(_ name: String) -> String {
            self == .source ? name : "meter.\(rawValue.lowercased()).\(name)"
        }
    }

    enum Style: String, CaseIterable, Sendable {
        case peak, rms, truePeak, momentary

        var title: String {
            switch self {
            case .peak: "Sample peak"
            case .rms: "Root mean square"
            case .truePeak: "True peak"
            case .momentary: "Momentary loudness"
            }
        }

        var unit: String {
            switch self {
            case .peak, .rms: "dBFS"
            case .truePeak: "dBTP"
            case .momentary: "LUFS"
            }
        }
    }

    enum ClipReset: String, CaseIterable, Sendable {
        case hold = "With the hold"
        case stop = "When stopped"
        case manual = "Manually"
    }

    var style: Style = .peak
    var floor = -60
    var holdSeconds = 0
    var resetWhenStopped = false
    var clipReset: ClipReset = .hold
    var relative = false
    var reference = -18
    var averageMS = 50

    init() {}

    init(_ signal: Signal, _ defaults: UserDefaults) {
        let linked = signal != .source && defaults.bool(forKey: signal.key("linked"))
        let source = linked ? Signal.source : signal
        func number(_ name: String, _ choices: [Int], or fallback: Int) -> Int {
            let value = defaults.integer(forKey: source.key(name))
            return choices.contains(value) ? value : fallback
        }
        style = Style(rawValue: defaults.string(forKey: source.key("meterStyle")) ?? "") ?? .peak
        floor = number("meterFloor", Self.floors, or: -60)
        holdSeconds = number("meterHoldSeconds", Self.durations, or: 0)
        resetWhenStopped = defaults.bool(forKey: source.key("meterResetWhenStopped"))
        clipReset = ClipReset(rawValue: defaults.string(forKey: source.key("meterClipReset")) ?? "") ?? .hold
        relative = defaults.bool(forKey: source.key("meterRelative"))
        reference = number("meterReference", Self.references, or: -18)
        averageMS = number("meterAverageMS", Self.averages, or: 50)
    }

    static let floors = [-24, -48, -60, -72, -96, -120]
    static let durations = [0, 1, 3, 5, 10]
    static let references = [-9, -12, -14, -16, -18, -20, -23, -24]
    static let averages = [50, 100, 200, 300, 400, 500, 1_000]

    var unit: String { relative ? (style == .momentary ? "LU" : "dB") : style.unit }
    var measurementName: String {
        let name = style == .rms ? "RMS · \(averageMS) ms" : style.title
        return relative ? "\(name) · \(reference) \(style.unit) reference" : name
    }

    func label(_ amplitude: Float) -> String {
        let value = amplitude > 0 ? (20 * log10(amplitude) - Float(relative ? reference : 0))
            .formatted(.number.precision(.fractionLength(1))) : "−∞"
        return "\(value) \(unit)"
    }

    /// A cleared hold is different from a measured silent block. Use the
    /// same wording for the editor and mixer so a reset can be confirmed
    /// without relying on a tick mark, a colour or a disabled button.
    func reading(current: Float, held: Float?, liveOverload: Bool, heldOverload: Bool) -> String {
        let state = liveOverload ? ", clipping now" : heldOverload ? ", held overload" : ""
        let hold = held.map { "hold " + label($0) } ?? "no hold"
        return "\(measurementName), \(label(current)), \(hold)" + state
    }

    /// Relative zero marks a reference, never the overload threshold.
    var referenceFraction: Double? {
        guard relative, reference > floor else { return nil }
        return 1 - Double(reference) / Double(floor)
    }

    func window(for rate: Double) -> Int {
        let ms = style == .rms ? averageMS : style == .momentary ? 400 : 50
        return max(1, Int((rate * Double(ms) / 1_000).rounded()))
    }

    func measuredRange(at frame: Int, count: Int, rate: Double) -> Range<Int> {
        let block = ChannelLevels.windowSize(for: rate)
        let start = min(max(0, frame), max(0, count - 1)) / block * block
        let end = start + min(block, count - start)
        return max(0, end - window(for: rate))..<end
    }

    /// Each input and output channel is measured as a mono feed. Ungated
    /// momentary loudness uses K-weighted mean square over the last 400 ms.
    /// Supply extra context for true peak at the edges of the requested block.
    func measure(_ samples: [Float], rate: Double, within range: Range<Int>? = nil) -> Float {
        let range = range ?? samples.indices
        guard !range.isEmpty else { return 0 }
        switch style {
        case .peak:
            return vDSP.maximumMagnitude(samples[range])
        case .rms:
            return vDSP.rootMeanSquare(samples[range])
        case .truePeak:
            return TruePeakAnalysis.amplitude(samples, within: range)
        case .momentary:
            guard rate >= 4_000 else { return 0 }
            var filters = LevelAnalysis.kWeighting(rate: rate)
            var energy = 0.0
            // Prime the filters with available signal preceding the window,
            // excluding it from the loudness reading itself.
            for i in 0..<range.upperBound {
                let sample = filters.highpass.process(filters.shelf.process(Double(samples[i])))
                if i >= range.lowerBound { energy += sample * sample }
            }
            return Float(sqrt(energy / Double(window(for: rate))) * pow(10, -0.691 / 20))
        }
    }
}
