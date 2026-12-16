import SwiftUI

/// These settings describe only a visual analysis. The repair processor
/// retains its independent FFT, overlap and gain even after a view change.
struct SpectrogramOptions: Sendable, Equatable {
    enum Window: String, CaseIterable, Sendable {
        case hann = "Hann", hamming = "Hamming", blackman = "Blackman", rectangular = "Rectangular"

        func value(_ phase: Double) -> Float {
            switch self {
            case .hann: Float(0.5 - 0.5 * cos(phase))
            case .hamming: Float(0.54 - 0.46 * cos(phase))
            case .blackman: Float(0.42 - 0.5 * cos(phase) + 0.08 * cos(phase * 2))
            case .rectangular: 1
            }
        }
    }

    enum Palette: String, CaseIterable, Sendable {
        case jade = "Jade", heat = "Heat", grey = "Greyscale", contrast = "High contrast"
    }

    static let sizes = [256, 512, 1_024, 2_048, 4_096, 8_192, 16_384]
    static let overlaps = [0.0, 25, 50, 75, 87.5]
    var fft = 0
    var window = Window.hann
    var overlap = -1.0
    var logarithmic = true
    var low = 20.0
    var high = 0.0
    var floor = -90.0
    var range = 90.0
    var palette = Palette.jade

    init() {}

    init(_ defaults: UserDefaults) {
        fft = defaults.integer(forKey: "spectrum.fft")
        window = Window(rawValue: defaults.string(forKey: "spectrum.window") ?? "") ?? .hann
        overlap = defaults.object(forKey: "spectrum.overlap") as? Double ?? -1
        logarithmic = defaults.object(forKey: "spectrum.logarithmic") as? Bool ?? true
        low = defaults.object(forKey: "spectrum.low") as? Double ?? 20
        high = defaults.object(forKey: "spectrum.high") as? Double ?? 0
        floor = defaults.object(forKey: "spectrum.floor") as? Double ?? -90
        range = defaults.object(forKey: "spectrum.range") as? Double ?? 90
        palette = Palette(rawValue: defaults.string(forKey: "spectrum.palette") ?? "") ?? .jade
        validate()
    }

    mutating func validate() {
        if !Self.sizes.contains(fft) { fft = 0 }
        if !Self.overlaps.contains(overlap) { overlap = -1 }
        if !(0...384_000).contains(low) { low = 20 }
        if !(0...384_000).contains(high) { high = 0 }
        if !(-160...0).contains(floor) { floor = -90 }
        if !(1...180).contains(range) { range = 90 }
    }

    func size(rate: Double) -> Int {
        if Self.sizes.contains(fft) { return fft }
        return 1 << min(13, max(8, Int(log2(max(1, rate * 0.1)).rounded())))
    }

    func hop(rate: Double) -> Int { max(1, Int((Double(size(rate: rate)) * (overlap < 0 ? 0.5 : 1 - overlap / 100)).rounded())) }

    func colour(_ decibels: Double) -> (UInt8, UInt8, UInt8) {
        let level = min(1, max(0, (decibels - floor) / range))
        switch palette {
        case .jade: return (UInt8(17 + 225 * pow(level, 3)), UInt8(22 + 227 * level), UInt8(32 + 160 * sqrt(level)))
        case .heat:
            return (UInt8(255 * min(1, 3 * level)), UInt8(255 * max(0, 2 * level - 1)), UInt8(160 * sin(.pi * level)))
        case .grey:
            let value = UInt8(255 * level)
            return (value, value, value)
        case .contrast:
            switch level {
            case ..<0.15: return (0, 0, 0)
            case ..<0.35: return (36, 49, 135)
            case ..<0.55: return (0, 190, 240)
            case ..<0.75: return (255, 224, 0)
            default: return (255, 255, 255)
            }
        }
    }

    func resolution(rate: Double, compact: Bool = false) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
        let size = size(rate: rate)
        let bins = (rate / Double(size)).formatted(format)
        let stride = (Double(hop(rate: rate)) * 1_000 / rate).formatted(format)
        let time = (Double(size) * 1_000 / rate).formatted(format)
        let step = overlap < 0 ? "Adaptive step" : stride + " ms step"
        if compact { return "\(bins) Hz/bin · \(time) ms · " + step }
        return "\(size) points · \(bins) Hz per bin · \(time) ms window · " + step
    }
}

struct SpectrogramPreferences: DynamicProperty {
    @AppStorage("spectrum.fft") var fft = 0
    @AppStorage("spectrum.window") var window = SpectrogramOptions.Window.hann
    @AppStorage("spectrum.overlap") var overlap = -1.0
    @AppStorage("spectrum.logarithmic") var logarithmic = true
    @AppStorage("spectrum.low") var low = 20.0
    @AppStorage("spectrum.high") var high = 0.0
    @AppStorage("spectrum.floor") var floor = -90.0
    @AppStorage("spectrum.range") var range = 90.0
    @AppStorage("spectrum.palette") var palette = SpectrogramOptions.Palette.jade

    var options: SpectrogramOptions {
        var result = SpectrogramOptions()
        result.fft = fft
        result.window = window
        result.overlap = overlap
        result.logarithmic = logarithmic
        result.low = low
        result.high = high
        result.floor = floor
        result.range = range
        result.palette = palette
        result.validate()
        return result
    }
}
