import SwiftUI

struct EditorTimeRuler: View {
    let range: Range<Int>
    let rate: Double
    var compact = false
    @AppStorage("rulerUnits") private var units = "time"
    private var display = EditorDisplay()

    var body: some View {
        Canvas { context, size in
            Self.draw(context, width: size.width, rulerHeight: size.height, guideHeight: size.height,
                      range: range, rate: rate, units: units, display: display, ink: .primary)
        }
        .frame(height: compact ? min(32, display.textSize.rulerHeight) : display.textSize.rulerHeight)
        .accessibilityElement()
        .accessibilityLabel("Timeline ruler")
        .accessibilityValue(rangeDescription)
        .helpTag("Shows the time or sample frames in the visible project range.")
    }

    private var rangeDescription: String {
        let start = Self.position(range.lowerBound, rate: rate, units: units)
        let end = Self.position(range.upperBound, rate: rate, units: units)
        let suffix = units == "frames" ? " sample frames" : ""
        return "\(start) to \(end)" + suffix
    }

    static func draw(_ context: GraphicsContext, width: CGFloat, rulerHeight: CGFloat, guideHeight: CGFloat,
                     range: Range<Int>, rate: Double, units: String, display: EditorDisplay, ink: Color) {
        let grid = ticks(range: range, rate: rate, frames: units == "frames", width: width,
                         labelSpacing: display.enlarged ? 150 : 110)
        for tick in grid {
            let column = min(width - 0.5, tick.fraction * width)
            var line = Path()
            line.move(to: CGPoint(x: column, y: rulerHeight - (tick.major ? 7 : 4)))
            line.addLine(to: CGPoint(x: column, y: tick.major ? guideHeight : rulerHeight))
            let opacity = display.highContrast ? 0.56 : (tick.major ? 0.22 : 0.36)
            context.stroke(line, with: .color(ink.opacity(opacity)), lineWidth: display.highContrast ? 1.5 : 1)
            guard tick.major else { continue }
            let label: String
            switch units {
            case "frames": label = tick.value.formatted(.number.precision(.fractionLength(0)))
            case "seconds": label = tick.value.formatted(.number.precision(.fractionLength(0...tick.decimals))) + " s"
            default:
                label = Duration.seconds(tick.value).formatted(.time(pattern: .minuteSecond(
                    padMinuteToLength: 1, fractionalSecondsLength: tick.decimals)))
            }
            let text = context.resolve(Text(label)
                .font(display.timeFont).foregroundStyle(ink.opacity(display.highContrast ? 1 : 0.86))
            )
            let textSize = text.measure(in: CGSize(width: .infinity, height: rulerHeight))
            if column + 5 + textSize.width <= width - 4 {
                context.draw(text, at: CGPoint(x: column + 5, y: rulerHeight / 2 - 2), anchor: .leading)
            }
        }
    }

    struct Tick {
        let value: Double
        let fraction: CGFloat
        let major: Bool
        let decimals: Int
    }

    static func ticks(range: Range<Int>, rate: Double, frames: Bool, width: CGFloat, labelSpacing: CGFloat) -> [Tick] {
        // Ticks only make sense on a valid frame scale. Choose the major spacing from the
        // visible range and available label width.
        guard !range.isEmpty, rate.isFinite, rate > 0, width.isFinite, width > 0, labelSpacing > 0 else { return [] }
        let factor = frames ? 1 : rate
        let lower = Double(range.lowerBound) / factor
        let span = Double(range.count) / factor
        let desired = max(1 / factor, span * Double(labelSpacing / width))
        let power = pow(10, floor(log10(desired)))
        let scaled = desired / power
        let majorStep = (scaled <= 1 ? 1 : scaled <= 2 ? 2 : scaled <= 5 ? 5 : 10) * power
        let divisions = majorStep / 5 >= 1 / factor ? 5 : (majorStep / 2 >= 1 / factor && !frames ? 2 : 1)
        let increment = majorStep / Double(divisions)
        let first = ceil(lower / increment - 1e-8)
        let count = Int(min(ceil(span / increment) + 1, 4096))
        let decimals = min(6, max(3, Int(ceil(-log10(majorStep)))))
        return (0..<count).compactMap { offset in
            let index = first + Double(offset)
            let value = index * increment
            let fraction = (value - lower) / span
            guard (-1e-8...1.00000001).contains(fraction) else { return nil }
            return Tick(value: value, fraction: max(0, min(1, fraction)),
                        major: index.truncatingRemainder(dividingBy: Double(divisions)) == 0, decimals: decimals)
        }
    }

    private static func position(_ frame: Int, rate: Double, units: String) -> String {
        switch units {
        case "frames": frame.formatted()
        case "seconds": (Double(frame) / rate).formatted(.number.precision(.fractionLength(0...3))) + " s"
        default: EditorTime.string(frame: frame, rate: rate)
        }
    }
}
