import SwiftUI

enum EditorGuide {
    static func previewOutline(in context: GraphicsContext, path: Path, width: CGFloat, ink: Color, backing: Color,
                               pattern: GuidePattern = .dashes) {
        context.stroke(path, with: .color(backing), lineWidth: width + 2)
        context.stroke(path, with: .color(ink), style: pattern.stroke(width: width))
    }

    static func bracket(in context: GraphicsContext, x: CGFloat, top: CGFloat, bottom: CGFloat,
                        startsSelection: Bool, width: CGFloat, ink: Color, backing: Color) {
        guard bottom > top else { return }
        let length = width > 2 ? 10.0 : 7.0
        let end = x + (startsSelection ? length : -length)
        let path = Path { path in
            path.move(to: CGPoint(x: end, y: top))
            path.addLine(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: bottom))
        }
        let outlined = StrokeStyle(lineWidth: width + 2, lineCap: .round, lineJoin: .round)
        let line = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        context.stroke(path, with: .color(backing), style: outlined)
        context.stroke(path, with: .color(ink), style: line)
        if bottom - top >= 28 {
            // Separate the two grips vertically as well as horizontally.
            // The diamond remains identifiable with both brackets beneath
            // the playhead, even when the user has chosen a single colour.
            let y = top + (bottom - top) * (startsSelection ? 0.34 : 0.66)
            let size = width + 5
            let knob: Path
            if startsSelection {
                knob = Path(roundedRect: CGRect(x: x, y: y - 6, width: size, height: 12), cornerRadius: 2)
            } else {
                knob = Path { path in
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x - size * 0.7, y: y - 7))
                    path.addLine(to: CGPoint(x: x - size * 1.4, y: y))
                    path.addLine(to: CGPoint(x: x - size * 0.7, y: y + 7))
                    path.closeSubpath()
                }
            }
            context.stroke(knob, with: .color(backing), lineWidth: 2)
            context.fill(knob, with: .color(ink))
        }
    }

    static func boundaryLabel(in context: GraphicsContext, x: CGFloat, y: CGFloat, available: CGFloat,
                              startsSelection: Bool, font: Font, ink: Color, backing: Color) {
        let title = startsSelection ? "Start" : "Finish"
        let text = context.resolve(Text(title).font(font.weight(.medium)).foregroundStyle(ink))
        let metrics = text.measure(in: CGSize(width: 160, height: 40))
        let width = metrics.width + 8
        // The label needs padding around the measured text. If the boundary has too little
        // room, the line remains the visible guide.
        guard width + 10 <= available else { return }
        let leading = startsSelection ? x + 8 : x - 8 - width
        let rect = CGRect(x: leading, y: y, width: width, height: metrics.height + 4)
        context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(backing))
        context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
    }

    static func playhead(in context: GraphicsContext, size: CGSize, column: CGFloat, top: CGFloat,
                         width: CGFloat, ink: Color, backing: Color, showsHandle: Bool = true, pattern: GuidePattern = .solid) {
        let inset = width / 2 + 1
        guard size.width > 2 * inset, size.height > top else { return }
        let x = min(size.width - inset, max(inset, column))
        let line = Path { path in
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(line, with: .color(backing), lineWidth: width + 2)
        context.stroke(line, with: .color(ink), style: pattern.stroke(width: width))
        if showsHandle {
            let tip = width + 3
            let head = Path { path in
                path.move(to: CGPoint(x: x - tip, y: top))
                path.addLine(to: CGPoint(x: x + tip, y: top))
                path.addLine(to: CGPoint(x: x, y: top + tip))
                path.closeSubpath()
            }
            context.fill(head, with: .color(ink))
        }
    }
}
