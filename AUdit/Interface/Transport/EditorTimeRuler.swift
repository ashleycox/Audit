import SwiftUI

struct EditorTimeRuler: View {
    let range: Range<Int>
    let rate: Double
    var compact = false
    var reference = RulerReference()
    private var rulers = RulerDisplay()
    private var display = EditorDisplay()

    var body: some View {
        Canvas { context, size in
            Self.draw(context, width: size.width, rulerHeight: size.height, guideHeight: size.height,
                      range: range, rate: rate, rulers: rulers, reference: reference, display: display, ink: .primary)
        }
        .frame(height: rulers.rows * (compact ? min(32, display.textSize.rulerHeight) : display.textSize.rulerHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Timeline ruler")
        .accessibilityValue(rangeDescription)
        .helpTag("Shows the time or sample frames in the visible project range.")
    }

    private var rangeDescription: String {
        func description(_ units: String, origin: RulerOrigin) -> String {
            let start = rulers.label(range.lowerBound, rate: rate, units: units, origin: origin, reference: reference, decimals: 3)
            let end = rulers.label(range.upperBound, rate: rate, units: units, origin: origin, reference: reference, decimals: 3)
            let suffix = units == "frames" ? " sample frames" : ""
            return (origin == .source ? "Source " : "") + start + " to " + end + suffix
        }
        let first = description(rulers.primary, origin: rulers.primaryOrigin)
        return rulers.second == "off" ? first : first + ". " + description(rulers.second, origin: rulers.secondOrigin)
    }

    static func draw(_ context: GraphicsContext, width: CGFloat, rulerHeight: CGFloat, guideHeight: CGFloat,
                     range: Range<Int>, rate: Double, rulers: RulerDisplay, reference: RulerReference,
                     display: EditorDisplay, ink: Color) {
        let rowHeight = rulerHeight / rulers.rows
        func drawRow(_ units: String, origin: RulerOrigin, y: CGFloat, bottom: Bool) {
            let spacing = (display.enlarged ? 150.0 : 110.0) * (units == "timecode" ? 1.3 : 1)
            let grid = ticks(range: range, rate: rate, frames: units == "frames", width: width, labelSpacing: spacing)
            var previous: String?
            var end: CGFloat = 0
            for tick in grid {
                let column = min(width - 0.5, tick.fraction * width)
                var line = Path()
                line.move(to: CGPoint(x: column, y: y + rowHeight - (tick.major ? 7 : 4)))
                line.addLine(to: CGPoint(x: column, y: tick.major && bottom ? guideHeight : y + rowHeight))
                let opacity = display.highContrast ? 0.56 : (tick.major ? 0.22 : 0.36)
                context.stroke(line, with: .color(ink.opacity(opacity)), style: rulers.grid.stroke(width: display.highContrast ? 1.5 : 1))
                guard tick.major, column >= end else { continue }
                let frame = WaveformTimeScale(range: range, width: width).frame(at: tick.fraction * width)
                let label = rulers.label(frame, rate: rate, units: units, origin: origin, reference: reference, decimals: tick.decimals)
                guard label != previous else { continue }
                let text = context.resolve(Text(label).font(display.timeFont).foregroundStyle(ink.opacity(display.highContrast ? 1 : 0.86)))
                let textSize = text.measure(in: CGSize(width: .infinity, height: rowHeight))
                if column + 5 + textSize.width <= width - 4 {
                    context.draw(text, at: CGPoint(x: column + 5, y: y + rowHeight / 2 - 2), anchor: .leading)
                    previous = label
                    end = column + 10 + textSize.width
                }
            }
        }
        drawRow(rulers.primary, origin: rulers.primaryOrigin, y: 0, bottom: rulers.second == "off")
        if rulers.second != "off" {
            drawRow(rulers.second, origin: rulers.secondOrigin, y: rowHeight, bottom: true)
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
}
