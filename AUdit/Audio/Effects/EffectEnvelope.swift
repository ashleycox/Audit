import Foundation

struct EnvelopePoint: Equatable, Sendable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

struct EffectCurve: Sendable {
    let points: [EnvelopePoint]
    let logarithmic: Bool

    /// Extend the outer segments only for signed dynamics, so floating-point
    /// peaks above full scale retain the previous transfer function.
    func value(at x: Double, extrapolate: Bool = false) -> Double {
        var lower = 0, upper = points.count - 1
        if !extrapolate {
            if x <= points[lower].x { return points[lower].y }
            if x >= points[upper].x { return points[upper].y }
        }
        while upper - lower > 1 {
            let mid = lower + (upper - lower) / 2
            if x >= points[mid].x { lower = mid } else { upper = mid }
        }
        let a = points[lower], b = points[upper]
        // Spectral curves interpolate in log frequency so equal ratios have the same interpolation
        // distance at different points on the frequency axis.
        let fraction = logarithmic ? log(x / a.x) / log(b.x / a.x) : (x - a.x) / (b.x - a.x)
        return a.y + fraction * (b.y - a.y)
    }
}

enum EffectEnvelope: Sendable {
    case volume, dynamics, speed, balance, spectrum, noise

    var xRange: ClosedRange<Double> {
        switch self {
        case .spectrum, .noise: 1...192_000
        case .dynamics: -100...100
        default: 0...100
        }
    }
    var yRange: ClosedRange<Double> {
        switch self {
        case .volume: -160...24
        case .speed: 25...200
        case .dynamics, .balance: -100...100
        case .spectrum: -100...30
        case .noise: -140...0
        }
    }
    var logarithmic: Bool { self == .spectrum || self == .noise }
    var xLabel: String { logarithmic ? "Frequency (Hz)" : (self == .dynamics ? "Input amplitude (%)" : "Position (%)") }
    var yLabel: String {
        switch self {
        case .volume, .spectrum: "Gain (dB)"
        case .speed: "Speed (%)"
        case .dynamics: "Output amplitude (%)"
        case .balance: "Balance (%)"
        case .noise: "Noise level (dBFS)"
        }
    }

    func read(_ values: [String: Double], prefix: String = "curve.") throws -> EffectCurve {
        let points: [EnvelopePoint]
        if let count = values[prefix + "count"] {
            guard let n = Int(exactly: count), n >= 2, n <= (values.count - 1) / 2 else { throw AudioEditError.invalidParameter }
            points = try (0..<n).map { i in
                guard let x = values[prefix + "\(i).x"], let y = values[prefix + "\(i).y"] else { throw AudioEditError.invalidParameter }
                return EnvelopePoint(x, y)
            }
        } else {
            switch self {
            case .volume, .speed:
                points = [EnvelopePoint(0, values["start"] ?? (self == .speed ? 100 : 0)),
                          EnvelopePoint(values["position"] ?? 50, values["middle"] ?? (self == .speed ? 120 : -6)),
                          EnvelopePoint(100, values["end"] ?? (self == .speed ? 80 : 0))]
            case .dynamics:
                points = [-100, -50, 0, 50, 100].map { EnvelopePoint(Double($0), values["point_\($0)"] ?? Double($0)) }
            case .balance:
                points = [EnvelopePoint(0, values["value"] ?? 0), EnvelopePoint(100, values["value"] ?? 0)]
            case .spectrum:
                points = CatalogEffect.eqBands.map { EnvelopePoint(Double($0), values["band_\($0)"] ?? 0) }
            case .noise:
                points = [EnvelopePoint(20, -60), EnvelopePoint(20_000, -60)]
            }
        }
        guard points.allSatisfy({ xRange.contains($0.x) && yRange.contains($0.y) }),
              zip(points, points.dropFirst()).allSatisfy({ $0.x < $1.x }),
              logarithmic || (points.first?.x == xRange.lowerBound && points.last?.x == xRange.upperBound) else {
            throw AudioEditError.invalidParameter
        }
        return EffectCurve(points: points, logarithmic: logarithmic)
    }

    func write(_ points: [EnvelopePoint], to values: inout [String: Double], prefix: String = "curve.") {
        values = values.filter { !$0.key.hasPrefix(prefix) }
        values[prefix + "count"] = Double(points.count)
        for (i, point) in points.enumerated() {
            values[prefix + "\(i).x"] = point.x
            values[prefix + "\(i).y"] = point.y
        }
    }

    func replacesParameter(_ id: String) -> Bool {
        switch self {
        case .volume, .speed: ["start", "middle", "end", "position"].contains(id)
        case .dynamics: id.hasPrefix("point_")
        case .spectrum: id.hasPrefix("band_")
        case .balance: id == "value"
        case .noise: false
        }
    }
}
