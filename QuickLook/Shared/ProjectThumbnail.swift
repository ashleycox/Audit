import CoreGraphics

enum ProjectThumbnail {
    static func draw(_ summary: ProjectPreviewSummary, in context: CGContext, size: CGSize) -> Bool {
        guard size.width >= 16, size.height >= 16 else { return false }
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.height * 0.04)
        let radius = min(rect.width, rect.height) * 0.1
        context.setFillColor(red: 0.10, green: 0.16, blue: 0.23, alpha: 1)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()

        let diagram = rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.16)
        let tracks = summary.tracks.prefix(6)
        let rowHeight = diagram.height / CGFloat(max(3, tracks.count))
        for (index, track) in tracks.enumerated() {
            let y = diagram.maxY - CGFloat(index + 1) * rowHeight
            let lane = CGRect(x: diagram.minX, y: y + rowHeight * 0.12, width: diagram.width, height: rowHeight * 0.76)
            context.setFillColor(red: 0.19, green: 0.27, blue: 0.35, alpha: 1)
            context.fill(lane)
            context.setFillColor(red: 0.41, green: 0.83, blue: 0.96, alpha: 1)
            // Limit drawing work per track at thumbnail scale. The package can contain many more
            // clips than can be distinguished here.
            for clip in track.regions.prefix(1024) {
                guard let end = clip.end, summary.frames > 0 else { continue }
                let start = lane.width * CGFloat(clip.start) / CGFloat(summary.frames)
                let finish = lane.width * CGFloat(end) / CGFloat(summary.frames)
                context.fill(CGRect(x: lane.minX + start, y: lane.minY, width: max(1, finish - start), height: lane.height).intersection(lane))
            }
        }
        if tracks.isEmpty {
            context.setStrokeColor(red: 0.41, green: 0.83, blue: 0.96, alpha: 1)
            context.setLineWidth(max(1, rect.height * 0.035))
            context.move(to: .init(x: diagram.minX, y: diagram.midY))
            context.addLine(to: .init(x: diagram.maxX, y: diagram.midY))
            context.strokePath()
        }
        return true
    }
}
