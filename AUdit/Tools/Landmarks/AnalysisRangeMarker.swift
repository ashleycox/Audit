import SwiftUI

/// A snapshot of the browsed result. A mix-level result belongs to every audible lane.
struct AnalysisHighlight {
    let range: Range<Int>
    let channel: Int?
    let tracks: Set<UUID>

    @MainActor init?(model: AnalysisWorkspace?, displayRange: Range<Int>? = nil) {
        guard let model, model.current, let finding = model.selected else { return nil }
        range = displayRange ?? finding.range
        channel = finding.channel ?? model.channel
        if let id = finding.trackID ?? model.track { tracks = [id] }
        else { tracks = Set(model.source.timeline?.project.audibleTracks.map(\.id) ?? []) }
    }
}

/// A bracket at the edge of the affected channel leaves the waveform, playhead and edit boundaries visible.
struct AnalysisRangeMarker: View {
    let highlight: AnalysisHighlight
    let visible: Range<Int>
    let channelRows: Int
    var topInset: CGFloat = 0
    var edge: VerticalEdge = .bottom

    @Environment(\.colorScheme) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    var darkBackground = false

    var body: some View {
        Canvas { context, size in
            guard let bracket = bracket(in: size) else { return }
            let dark = darkBackground || appearance == .dark
            context.stroke(bracket, with: .color(dark ? .black : .white), lineWidth: contrast == .increased ? 5 : 4)
            context.stroke(bracket, with: .color(dark ? Color(red: 0.86, green: 0.68, blue: 1)
                                                      : Color(red: 0.37, green: 0.13, blue: 0.64)),
                           lineWidth: contrast == .increased ? 3 : 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    func bracket(in size: CGSize) -> Path? {
        let clipped = highlight.range.clamped(to: visible)
        guard !clipped.isEmpty, channelRows > 0, size.width >= 2, size.height > topInset else { return nil }
        let rowHeight = (size.height - topInset) / CGFloat(channelRows)
        let top: CGFloat
        let bottom: CGFloat
        if channelRows > 1, let channel = highlight.channel {
            guard (0..<channelRows).contains(channel) else { return nil }
            top = topInset + CGFloat(channel) * rowHeight
            bottom = topInset + CGFloat(channel + 1) * rowHeight
        } else {
            top = topInset
            bottom = size.height
        }
        let scale = size.width / CGFloat(visible.count)
        let left = CGFloat(clipped.lowerBound - visible.lowerBound) * scale
        let right = CGFloat(clipped.upperBound - visible.lowerBound) * scale
        let margin = min(4, rowHeight * 0.2)
        let y = edge == .top ? top + margin : bottom - margin
        let cap = y + (edge == .top ? 1 : -1) * min(5, rowHeight * 0.35)
        var path = Path()
        // Keep a very short finding visible even when its frame range projects to less than a few
        // pixels.
        if right - left < 3 {
            // The wings remain visible even when the playhead covers a single-frame finding.
            let centre = min(size.width - 1, max(1, (left + right) / 2))
            path.move(to: CGPoint(x: max(1, centre - 3), y: cap))
            path.addLine(to: CGPoint(x: centre, y: y))
            path.addLine(to: CGPoint(x: min(size.width - 1, centre + 3), y: cap))
        } else {
            let start = max(1, left), finish = min(size.width - 1, right)
            path.move(to: CGPoint(x: start, y: clipped.lowerBound == highlight.range.lowerBound ? cap : y))
            path.addLine(to: CGPoint(x: start, y: y))
            path.addLine(to: CGPoint(x: finish, y: y))
            if clipped.upperBound == highlight.range.upperBound {
                path.addLine(to: CGPoint(x: finish, y: cap))
            }
        }
        return path
    }
}
