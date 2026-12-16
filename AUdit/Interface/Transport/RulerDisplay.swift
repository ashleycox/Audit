import SwiftUI

enum GuidePattern: String, CaseIterable {
    case solid = "Solid", dashes = "Dashed", dots = "Dotted", alternating = "Dash and dot"

    func stroke(width: CGFloat) -> StrokeStyle {
        let dash: [CGFloat] = switch self {
        case .solid: []
        case .dashes: [5, 4]
        case .dots: [max(1, width), max(3, width * 2)]
        case .alternating: [7, 3, 2, 3]
        }
        return StrokeStyle(lineWidth: width, dash: dash)
    }
}

enum RulerOrigin: String, CaseIterable {
    case document = "Project", source = "Source"
}

/// Keep display preferences outside the document clock. Picture labels
/// use exact rational frame rates, including each valid drop-frame rate.
struct RulerReference {
    var clock: ProgrammeTimecode?
    var sourceOffset = 0

    func value(_ frame: Int, origin: RulerOrigin) -> Int {
        origin == .source ? frame + sourceOffset : frame
    }

    func timecode(_ frame: Int, rate: Double, origin: RulerOrigin, displayRate: String) -> String {
        let actual = clock ?? ProgrammeTimecode()
        let picture = ProgrammeTimecode.Rate(rawValue: displayRate) ?? actual.rate
        var code = ProgrammeTimecode(rate: picture)
        if origin == .document {
            // A different display rate changes labels, never the stored
            // clock. Preserve elapsed time at the programme origin.
            let start = actual.origin % actual.rate.day
            if picture == actual.rate { code.origin = start }
            else {
                let seconds = Double(start * actual.rate.denominator) / Double(actual.rate.numerator)
                code.origin = Int((seconds * Double(picture.numerator) / Double(picture.denominator)).rounded(.down))
            }
        }
        let sample = value(frame, origin: origin)
        return (sample < 0 ? "−" : "") + ((try? code.string(sample: abs(sample), clock: rate)) ?? "—")
    }

    @MainActor static func project(_ session: TimelineSession) -> Self {
        let selected = session.selectedRegion.flatMap { id in
            session.project.tracks.lazy.flatMap(\.regions).first { $0.id == id }
        }
        return Self(clock: session.project.programmeClock, sourceOffset: selected.map { $0.source.lowerBound - $0.start } ?? 0)
    }
}

struct RulerDisplay: DynamicProperty {
    @AppStorage("rulerUnits") var primary = "time"
    @AppStorage("ruler.secondary") var second = "off"
    @AppStorage("ruler.origin") var primaryOrigin = RulerOrigin.document
    @AppStorage("ruler.secondOrigin") var secondOrigin = RulerOrigin.document
    @AppStorage("ruler.rate") var timecode = "Document"
    @AppStorage("guide.grid") var grid = GuidePattern.solid
    var rows: CGFloat { second == "off" ? 1 : 2 }

    func label(_ frame: Int, rate: Double, units: String, origin: RulerOrigin,
               reference: RulerReference, decimals: Int) -> String {
        let value = reference.value(frame, origin: origin)
        switch units {
        case "frames": return value.formatted()
        case "seconds":
            return (Double(value) / rate).formatted(.number.precision(.fractionLength(0...decimals))) + " s"
        case "timecode":
            return reference.timecode(frame, rate: rate, origin: origin, displayRate: timecode)
        default:
            return Duration.seconds(Double(value) / rate).formatted(.time(pattern: .minuteSecond(
                padMinuteToLength: 1, fractionalSecondsLength: decimals)))
        }
    }
}
