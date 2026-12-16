import AppKit
import SwiftUI

struct WaveformMarkerLane {
    struct Label {
        let frame: Int
        let text: String
        let horizontalBounds: Range<CGFloat>
    }

    let markers: ArraySlice<AudioClip.Cue>
    let scale: WaveformTimeScale
    let display: EditorDisplay

    private var pointSize: CGFloat {
        switch display.textSize {
        case .standard: 11
        case .large: 13
        case .extraLarge: 16
        }
    }

    static func height(plotHeight: CGFloat, ruler: CGFloat, enlarged: Bool) -> CGFloat {
        let available = max(0, (plotHeight - ruler) * 0.3)
        let height = min(available, enlarged ? 24 : 18)
        return height >= 8 ? height : 0
    }

    func draw(in context: GraphicsContext, top: CGFloat, height: CGFloat, labels: [Label]) {
        guard height > 0, scale.width > 0 else { return }
        let ink = display.highContrast ? Color.white : Color.yellow
        let rect = CGRect(x: 0, y: top, width: scale.width, height: height)
        context.fill(Path(rect), with: .color(.white.opacity(display.highContrast ? 0.10 : 0.045)))

        var flags = Path()
        var previous: CGFloat = -.infinity
        for marker in markers {
            let x = column(marker.frame)
            // Coalesce nearby marker columns at this zoom. Labels and hit targets retain
            // their frame positions independently of overlapping guide lines.
            guard x - previous >= 2 else { continue }
            previous = x
            let tip = x + (x + 5 < scale.width ? 5 : -5)
            let flagTop = top + 2
            flags.move(to: CGPoint(x: x, y: flagTop))
            flags.addLine(to: CGPoint(x: tip, y: flagTop))
            flags.addLine(to: CGPoint(x: x, y: min(top + height - 1, flagTop + 5)))
            flags.closeSubpath()
            flags.addRect(CGRect(x: x - 0.5, y: flagTop, width: 1, height: height - 3))
        }
        context.fill(flags, with: .color(ink))

        for label in labels {
            let text = Text(label.text).font(.system(size: pointSize)).foregroundStyle(.white)
            context.draw(text, at: CGPoint(x: label.horizontalBounds.lowerBound, y: top + height / 2), anchor: .leading)
        }
    }

    // Place labels in the rows available at this height. The input layer uses the same
    // placed labels for hit testing.
    func labels(for height: CGFloat) -> [Label] {
        guard height >= (display.enlarged ? 21 : 16), !markers.isEmpty else { return [] }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: pointSize)]
        var labels: [Label] = []
        var labelEnd: CGFloat = 0
        // Adjacent flags can form a continuous row at low zoom. Reserve
        // one label for the run, retaining every cue in the target menu.
        var nextIndex = markers.startIndex
        while nextIndex < markers.endIndex {
            let index = nextIndex
            let marker = markers[index]
            nextIndex += 1
            while nextIndex < markers.endIndex,
                  column(markers[nextIndex].frame) - column(markers[nextIndex - 1].frame) < 6 {
                nextIndex += 1
            }
            let count = nextIndex - index
            guard let name = count > 1 ? "×" + String(count) : marker.displayName else { continue }
            let x = column(marker.frame)
            let next = nextIndex < markers.endIndex ? column(markers[nextIndex].frame) - 6 : scale.width - 3
            let rightOrigin = x + 8
            if let label = fit(name, width: next - rightOrigin, attributes: attributes) {
                labelEnd = rightOrigin + label.width
                labels.append(Label(frame: marker.frame, text: label.text, horizontalBounds: rightOrigin..<labelEnd))
            } else if count > 1 || (nextIndex == markers.endIndex && x > scale.width - 48) {
                let previous = index > markers.startIndex ? column(markers[index - 1].frame) + 8 : 3
                let anchor = x - 8
                if let label = fit(name, width: anchor - max(labelEnd + 5, previous), attributes: attributes) {
                    labels.append(Label(frame: marker.frame, text: label.text, horizontalBounds: (anchor - label.width)..<anchor))
                }
            }
        }
        return labels
    }

    func drawOverviewTicks(in context: GraphicsContext, height: CGFloat) {
        var ticks = Path()
        var previous: CGFloat = -.infinity
        for marker in markers {
            let x = column(marker.frame)
            guard x - previous >= 1.5 else { continue }
            previous = x
            ticks.move(to: CGPoint(x: x, y: 2))
            ticks.addLine(to: CGPoint(x: x, y: min(8, height - 1)))
        }
        context.stroke(ticks, with: .color(display.highContrast ? .white : .yellow), lineWidth: display.highContrast ? 2 : 1)
    }

    private func column(_ frame: Int) -> CGFloat { min(scale.width - 1, max(1, scale.x(at: frame))) }

    private func fit(_ name: String, width: CGFloat, attributes: [NSAttributedString.Key: Any]) -> (text: String, width: CGFloat)? {
        guard width >= (name.hasPrefix("×") ? 14 : (display.enlarged ? 40 : 28)) else { return nil }
        let singleLine = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        func measuredWidth(_ text: String) -> CGFloat {
            (text as NSString).size(withAttributes: attributes).width.rounded(.up)
        }
        let fullWidth = measuredWidth(singleLine)
        guard fullWidth > width else { return (singleLine, fullWidth) }
        var low = 1
        var high = min(singleLine.count, Int(width))
        var best: (String, CGFloat)?
        while low <= high {
            let count = low + (high - low) / 2
            let text = String(singleLine.prefix(count)) + "…"
            let labelWidth = measuredWidth(text)
            if labelWidth <= width {
                best = (text, labelWidth)
                low = count + 1
            } else { high = count - 1 }
        }
        return best
    }
}
