import SwiftUI

struct AnalysisFindingsLane: View {
    let model: AnalysisWorkspace
    let rows: [AnalysisFinding]
    let visible: Range<Int>
    var trackName: String?
    var darkBackground = false
    var compact = false
    @Environment(\.colorScheme) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast

    static func height(compact: Bool) -> CGFloat { compact ? 14 : 22 }

    var body: some View {
        let shown = rows.filter { $0.range.overlaps(visible) }
        if !rows.isEmpty {
            GeometryReader { geometry in
                let scale = WaveformTimeScale(range: visible, width: geometry.size.width)
                Canvas { context, size in
                    draw(in: context, size: size, scale: scale, rows: shown)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { event in
                    // Hit-test against the same visible rows and time scale used to draw the lane
                    // so selecting a marker targets the matching finding.
                    if let id = finding(at: event.location, in: scale, rows: shown) {
                        model.selectInLane(id)
                    }
                })
            }
            .frame(height: Self.height(compact: compact))
            .accessibilityRepresentation {
                let name = trackName.map { "Findings lane for " + $0 } ?? "Findings lane"
                Text(name + ". " + value(shown)).accessibilityIdentifier("analysis.findingsLane")
            }
            .helpTag("Click a finding to select it in Analysis.")
        }
    }

    private func value(_ shown: [AnalysisFinding]) -> String {
        if shown.isEmpty { return "No findings in view." }
        let count = shown.count == 1 ? "1 finding in view" : "\(shown.count.formatted()) findings in view"
        guard let selected = shown.first(where: { $0.id == model.selectedID }) else { return count }
        return "\(count). Selected, \(selected.title), \(model.reviewStatus(of: selected.id).title)."
    }

    private func draw(in context: GraphicsContext, size: CGSize, scale: WaveformTimeScale, rows: [AnalysisFinding]) {
        guard size.width >= 4 else { return }
        let dark = darkBackground || appearance == .dark
        let paper = darkBackground ? Color(red: 0.11, green: 0.13, blue: 0.16) : Color(nsColor: .controlBackgroundColor)
        let ink: Color = dark ? .white : .black
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
        if rows.isEmpty {
            context.draw(Text("No findings in view").font(.caption).foregroundStyle(ink.opacity(0.8)),
                         at: CGPoint(x: 6, y: size.height / 2), anchor: .leading)
            return
        }
        var selected: CGRect?
        // Batch rounded marks by review state. The separate vertical positions communicate the states when
        // increased contrast uses the same ink for every path.
        var paths: [FindingReview: Path] = [:]
        for row in rows {
            let review = model.reviewStatus(of: row.id)
            let span = mark(row, in: scale)
            let thickness = compact ? 2.5 : 4.0
            let rect = CGRect(x: span.lowerBound, y: line(for: review) - thickness / 2,
                              width: span.upperBound - span.lowerBound, height: thickness)
            paths[review, default: Path()].addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2))
            if row.id == model.selectedID { selected = rect }
        }
        for (state, path) in paths {
            let colour: Color
            switch state {
            case .toReview: colour = dark ? Color(red: 1, green: 0.77, blue: 0.43) : Color(red: 0.55, green: 0.28, blue: 0.02)
            case .keep: colour = dark ? Color(red: 0.72, green: 0.78, blue: 1) : Color(red: 0.25, green: 0.30, blue: 0.65)
            case .dismissed: colour = dark ? Color(white: 0.75) : Color(white: 0.34)
            case .repaired: colour = dark ? Color(red: 0.46, green: 0.87, blue: 0.73) : Color(red: 0.01, green: 0.40, blue: 0.34)
            }
            context.fill(path, with: .color(contrast == .increased ? ink : colour))
        }
        if let selected {
            let rect = CGRect(x: max(1, selected.minX - 2), y: 2,
                              width: min(size.width - 2, selected.maxX + 2) - max(1, selected.minX - 2),
                              height: size.height - 4)
            let outline = Path(roundedRect: rect, cornerRadius: 3)
            context.stroke(outline, with: .color(paper), lineWidth: 4)
            context.stroke(outline, with: .color(ink), lineWidth: 2)
        }
    }

    private func mark(_ row: AnalysisFinding, in scale: WaveformTimeScale) -> ClosedRange<CGFloat> {
        let bounds = row.range.clamped(to: visible)
        // Give very short ranges a four-point hit target and keep it on the canvas at the right edge. Drawing
        // and hit testing both use these bounds.
        let start = min(max(0, scale.width - 4), max(0, scale.x(at: bounds.lowerBound)))
        let finish = min(scale.width, max(start + 4, scale.x(at: bounds.upperBound)))
        return start...max(start, finish)
    }

    private func line(for review: FindingReview) -> CGFloat {
        let height = Self.height(compact: compact)
        switch review {
        case .toReview: return height * 0.15
        case .keep: return height * 0.38
        case .repaired: return height * 0.62
        case .dismissed: return height * 0.85
        }
    }

    private func finding(at point: CGPoint, in scale: WaveformTimeScale, rows: [AnalysisFinding]) -> UUID? {
        var best: (AnalysisFinding, CGFloat)?
        for row in rows {
            let span = mark(row, in: scale)
            let horizontal = max(span.lowerBound - point.x, 0, point.x - span.upperBound)
            guard horizontal <= 4 else { continue }
            let distance = horizontal + abs(point.y - line(for: model.reviewStatus(of: row.id)))
            // Choose by glyph distance first. When markings coincide, prefer the shorter finding so a broader
            // interval does not cover a more specific one.
            if let best, (distance, row.range.count) >= (best.1, best.0.range.count) { continue }
            best = (row, distance)
        }
        return best?.0.id
    }
}
