import SwiftUI

struct WaveformPlot: View {
    let session: EditorSession
    var overview = false
    @AppStorage("waveformColour") private var waveformColour = WaveColour.jade
    @AppStorage("selectionColour") private var selectionColour = WaveColour.blue
    @AppStorage("channelArrangement") private var arrangement = "stacked"
    private var rulers = RulerDisplay()
    @AppStorage("guide.preview") private var previewPattern = GuidePattern.dashes
    private var rulerHeight: CGFloat { rulers.rows * display.textSize.rulerHeight }
    @AppStorage("amplitudeRuler") private var amplitudeRuler = "hidden"
    @AppStorage("markerColour") private var markerColour = WaveColour.blue
    @AppStorage("finishMarkerColour") private var finishColour = "same"
    @AppStorage("markerWidth") private var markerWidth = 1
    @AppStorage("analysis.highlightFinding") private var highlightFinding = true
    @AppStorage("showPreviewRange") private var showPreviewRange = true
    @AppStorage("waveActivityDB") private var activityDB = -60
    @State private var peaks = WaveformPeaks.empty
    @State private var finished: Request?
    @Environment(\.displayScale) private var displayScale
    private var display = EditorDisplay()
    private var overlay: Bool {
        !overview && arrangement == "overlay" && !(display.patterned && session.clip.channelCount > 4)
    }
    private struct Request: Hashable {
        let clip: UUID
        let range: Range<Int>
        let width: Int
        let activityDB: Int
    }

    var body: some View {
        GeometryReader { proxy in
            let range = overview ? 0..<session.clip.frameCount : session.visibleRange
            let request = Request(clip: session.clip.sampleIdentity, range: range, width: max(1, Int(proxy.size.width.rounded(.up))), activityDB: activityDB)
            // An earlier viewport's bins can bridge an in-progress render for the same
            // source. Discard the association when the audio identity changes.
            let peakRange = finished.flatMap { $0.clip == request.clip ? $0.range : nil }
            let markerLaneHeight = overview || session.cues.isEmpty ? 0 : WaveformMarkerLane.height(
                plotHeight: proxy.size.height, ruler: rulerHeight, enlarged: display.enlarged
            )
            let scale = WaveformTimeScale(range: range, width: proxy.size.width)
            let lane = WaveformMarkerLane(markers: session.markers(visibleIn: range), scale: scale, display: display)
            let markerLabels = lane.labels(for: markerLaneHeight)
            ZStack {
                Canvas { context, size in
                    draw(in: &context, size: size, range: range, peaks: peakRange == nil ? .empty : peaks, peakRange: peakRange ?? range,
                         markerLane: lane, markerLaneHeight: markerLaneHeight, markerLabels: markerLabels)
                }.accessibilityHidden(true)
                if highlightFinding, let highlight = session.waveformHighlight {
                    AnalysisRangeMarker(highlight: highlight, visible: range,
                                        channelRows: overview || overlay ? 1 : session.clip.channelCount,
                                        topInset: overview ? 0 : rulerHeight + markerLaneHeight, darkBackground: true)
                }
                WaveformPlayhead(session: session, range: range, overview: overview,
                                 rulerHeight: rulerHeight, width: display.guideWidth)
                if !overview, session.navigation.isDraggingSelection || session.navigation.previewDragRange != nil {
                    dragReadout
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(6)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                WaveformPointer(session: session, overview: overview, signals: finished == request ? peaks.signals : nil,
                                markerLaneHeight: markerLaneHeight, markerLabels: markerLabels)
            }
            .onChange(of: Int((proxy.size.width * displayScale).rounded()), initial: true) { _, pixels in
                if !overview { session.navigation.waveformPixels = max(1, pixels) }
            }
            .onChange(of: request.width, initial: true) { _, width in
                if !overview { session.navigation.waveformWidth = width }
            }
            // Build bins asynchronously for this source and viewport. The plot can keep
            // drawing its guides while a newer request is prepared.
            .task(id: request) {
                guard let result = try? await WaveformPeaks.build(clip: session.clip, range: request.range, width: request.width, activityDB: request.activityDB),
                      !Task.isCancelled else { return }
                peaks = result
                finished = request
            }
        }
    }

    private var dragReadout: some View {
        let rate = session.clip.sampleRate
        let preview = session.navigation.previewDragRange
        let range = preview ?? session.selection
        let start = EditorTime.string(frame: range.lowerBound, rate: rate)
        let finish = EditorTime.string(frame: range.upperBound, rate: rate)
        let length = EditorTime.string(frame: range.count, rate: rate)
        let full = preview == nil ? "Start \(start)   Finish \(finish)   Length \(length)" : "Preview \(start) – \(finish)   Length \(length)"
        let compact = preview == nil ? "\(start) – \(finish)   Length \(length)" : "Preview \(start) – \(finish)"
        return VStack(alignment: .trailing, spacing: 3) {
            if let label = session.navigation.snapLabel, let frame = session.navigation.snappedSelectionMarker {
                Text("\(label)  ·  Frame \(frame)").foregroundStyle(.yellow)
            }
            ViewThatFits(in: .horizontal) {
                Text(full).fixedSize()
                Text(compact).lineLimit(1)
            }
        }
        .font(display.timeFont)
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
    }

    // Draw signal and overlays from the same visible frame scale used by the input view. A
    // peak buffer from a different range keeps its own scale.
    private func draw(in context: inout GraphicsContext, size: CGSize, range: Range<Int>, peaks: WaveformPeaks, peakRange: Range<Int>,
                      markerLane: WaveformMarkerLane, markerLaneHeight: CGFloat, markerLabels: [WaveformMarkerLane.Label]) {
        let area = CGRect(origin: .zero, size: size)
        context.fill(Path(area), with: .color(Color(red: 0.065, green: 0.085, blue: 0.11)))
        guard size.width > 0, size.height > 0 else { return }
        let ruler: CGFloat = overview ? 0 : min(rulerHeight, size.height)
        let waveformTop = ruler + markerLaneHeight
        let scale = WaveformTimeScale(range: range, width: size.width)
        let xScale = scale.width / CGFloat(max(1, range.count))
        func x(_ frame: Int) -> CGFloat { scale.x(at: frame) }
        let selection = session.selection.clamped(to: range)
        let partial = session.playbackChannelScope != nil
        if !selection.isEmpty && (overview || overlay || !partial) {
            let block = CGRect(x: x(selection.lowerBound), y: waveformTop, width: CGFloat(selection.count) * xScale,
                               height: size.height - waveformTop)
            context.fill(Path(block), with: .color(selectionColour.color.opacity(display.highContrast ? 0.38 : 0.17)))
        }

        if !overview {
            EditorTimeRuler.draw(context, width: size.width, rulerHeight: ruler, guideHeight: size.height,
                                 range: range, rate: session.clip.sampleRate, rulers: rulers, reference: .init(clock: session.programmeClock),
                                 display: display, ink: .white)
        }

        let rows = max(1, overview ? 1 : session.clip.channelCount)
        let patternedOverlay = overlay && display.patterned && rows > 1
        let height = max(0, size.height - waveformTop) / CGFloat(overlay ? 1 : rows)
        let overlap = peakRange.clamped(to: range)
        let peakOffset = x(peakRange.lowerBound)
        for channel in 0..<rows {
            let included = overview || session.navigation.channelScope?.contains(channel) != false
            let ink = channelInk(channel, included: included)
            let top = waveformTop + (overlay ? 0 : height * CGFloat(channel))
            if !overview && !overlay && partial && included && !selection.isEmpty {
                let block = CGRect(x: x(selection.lowerBound), y: top, width: CGFloat(selection.count) * xScale, height: height)
                context.fill(Path(block), with: .color(selectionColour.color.opacity(display.highContrast ? 0.38 : 0.17)))
            }
            let mid = top + height / 2
            if !overlay || channel == 0 {
                let guide = Color.white.opacity(display.highContrast ? 0.52 : 0.26)
                stroke(in: context, from: CGPoint(x: 0, y: mid), to: CGPoint(x: size.width, y: mid), color: guide)
                if !overview {
                    stroke(in: context, from: CGPoint(x: 0, y: top), to: CGPoint(x: size.width, y: top), color: guide)
                }
            }
            if !overview && amplitudeRuler != "hidden" && height >= 68 && (!overlay || channel == 0) {
                for magnitude in [0.5, 1.0] {
                    let scale = magnitude / session.navigation.amplitudeScale
                    let value = amplitudeRuler == "db" ? (20 * log10(scale)).formatted(.number.precision(.fractionLength(1))) + " dB" : scale.formatted(.number.precision(.fractionLength(0...2)))
                    context.draw(Text(value).font(display.timeFont).foregroundStyle(.white), at: CGPoint(x: size.width - 3, y: mid - height * 0.44 * magnitude), anchor: .trailing)
                }
            }
            if !overlap.isEmpty && peaks.channels.indices.contains(channel) {
                let bins = peaks.channels[channel]
                let binsPerFrame = Double(bins.count) / Double(peakRange.count)
                let first = Int((Double(overlap.lowerBound - peakRange.lowerBound) * binsPerFrame).rounded(.down))
                let stop = min(bins.count, Int((Double(overlap.upperBound - peakRange.lowerBound) * binsPerFrame).rounded(.up)))
                let indices = first..<max(first, stop)
                let step = xScale / binsPerFrame
                func peakX(_ bin: Int) -> CGFloat { peakOffset + (CGFloat(bin) + 0.5) * step }
                let amplitude = height * 0.44
                var shape = Path()
                func extremum(at bin: Int, upper: Bool) -> CGFloat {
                    if overview {
                        var value: Float = 0
                        for samples in peaks.channels {
                            value = upper ? max(value, samples[bin].high) : min(value, samples[bin].low)
                        }
                        return CGFloat(max(-1, min(1, value)))
                    }
                    return CGFloat(max(-1, min(1, Double(upper ? bins[bin].high : bins[bin].low) * session.navigation.amplitudeScale)))
                }
                if !overview && peakRange.count == bins.count && step >= 1 {
                    for i in indices {
                        let value = Double(bins[i].low + bins[i].high) * session.navigation.amplitudeScale
                        let point = CGPoint(x: peakX(i), y: mid - CGFloat(max(-1, min(1, value))) * amplitude)
                        if i == first { shape.move(to: point) } else { shape.addLine(to: point) }
                        if (step >= 4 && !patternedOverlay) || bins.count == 1 {
                            context.fill(Path(ellipseIn: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3)), with: .color(ink))
                        }
                    }
                    strokeWaveform(shape, in: context, ink: ink, channel: channel, patterned: patternedOverlay)
                } else if patternedOverlay {
                    for upper in [true, false] {
                        var outline = Path()
                        for i in indices {
                            let point = CGPoint(x: peakX(i), y: mid - extremum(at: i, upper: upper) * amplitude)
                            if i == first { outline.move(to: point) } else { outline.addLine(to: point) }
                        }
                        strokeWaveform(outline, in: context, ink: ink, channel: channel, patterned: true)
                    }
                } else {
                    for i in indices {
                        let p = CGPoint(x: peakX(i), y: mid - extremum(at: i, upper: true) * amplitude)
                        if i == first { shape.move(to: p) } else { shape.addLine(to: p) }
                    }
                    for i in indices.reversed() {
                        shape.addLine(to: CGPoint(x: peakX(i), y: mid - extremum(at: i, upper: false) * amplitude))
                    }
                    shape.closeSubpath()
                    context.fill(shape, with: .color(ink))
                    if indices.count == 1 {
                        let y = mid - extremum(at: first, upper: true) * amplitude
                        stroke(in: context, from: CGPoint(x: x(overlap.lowerBound), y: y),
                               to: CGPoint(x: x(overlap.upperBound), y: y), color: ink)
                    }
                }
            }
            if !overview && !patternedOverlay && height >= display.textSize.rulerHeight && (!overlay || channel == 0) {
                let name = channelName(channel)
                context.draw(Text(overlay ? "Overlay" : (included ? name : name + "  ·  unselected")).font(display.font.weight(.semibold)).foregroundStyle(.white.opacity(0.9)),
                             at: CGPoint(x: 8, y: top + 8), anchor: .topLeading)
            }
        }
        if patternedOverlay && height >= 24 {
            let legendHeight = min(height, display.textSize.rulerHeight)
            drawLegend(in: context, y: waveformTop + legendHeight / 2, height: legendHeight, width: size.width, rows: rows)
        }
        if overview {
            let visible = session.visibleRange
            let left = x(visible.lowerBound), right = x(visible.upperBound)
            let rect = CGRect(x: left, y: 1, width: max(1, right - left), height: max(0, size.height - 2))
            if left > 0 { context.fill(Path(CGRect(x: 0, y: 0, width: left, height: size.height)), with: .color(.black.opacity(0.35))) }
            if right < size.width { context.fill(Path(CGRect(x: right, y: 0, width: size.width - right, height: size.height)), with: .color(.black.opacity(0.35))) }
            context.stroke(Path(roundedRect: rect.insetBy(dx: min(0.5, rect.width / 4), dy: 0), cornerRadius: 2),
                           with: .color(.white.opacity(0.92)), lineWidth: display.highContrast ? 2 : 1)
            if rect.width >= 17 {
                for x in [left + 2, right - 5] {
                    let grip = CGRect(x: x, y: size.height / 2 - 5, width: 3, height: 10)
                    context.fill(Path(roundedRect: grip, cornerRadius: 1.5), with: .color(.white))
                }
            }
            markerLane.drawOverviewTicks(in: context, height: size.height)
        } else {
            markerLane.draw(in: context, top: ruler, height: markerLaneHeight, labels: markerLabels)
            if let anchor = session.navigation.zoomAnchor, (range.lowerBound...range.upperBound).contains(anchor) {
                // A ring at the very top of the ruler stays separate from
                // the transport triangle and the square and diamond grips.
                let ring = Path(ellipseIn: CGRect(x: min(size.width - 9, max(1, x(anchor) - 4)), y: 1, width: 8, height: 8))
                context.stroke(ring, with: .color(.black), lineWidth: 4)
                context.stroke(ring, with: .color(display.highContrast ? .white : .yellow), lineWidth: 2)
            }
            let previewDrag = session.navigation.previewDragRange
            if let preview = (previewDrag ?? (showPreviewRange ? session.previewRange : nil))?.clamped(to: range), !preview.isEmpty {
                drawPreview(in: context, start: x(preview.lowerBound), end: x(preview.upperBound), ruler: waveformTop, size: size,
                            showsLabel: previewDrag == nil)
            }
            for (boundary, isStart) in [(session.selection.lowerBound, true), (session.selection.upperBound, false)] {
                guard boundary >= range.lowerBound, boundary <= range.upperBound else { continue }
                let marker = isStart ? markerColour : (WaveColour(rawValue: finishColour) ?? markerColour)
                let width = max(display.highContrast ? 3 : 1, CGFloat(min(4, max(1, markerWidth))))
                let column = min(size.width - width / 2, max(width / 2, x(boundary)))
                EditorGuide.bracket(in: context, x: column, top: waveformTop + 2, bottom: size.height - 1,
                                    startsSelection: isStart, width: isStart ? width : width + 0.5,
                                    ink: display.highContrast ? .white : marker.color, backing: .black.opacity(0.8))
                if size.height - waveformTop >= 105, !session.selection.isEmpty {
                    let interior = isStart ? min(size.width, x(session.selection.upperBound)) - column
                        : column - max(0, x(session.selection.lowerBound))
                    EditorGuide.boundaryLabel(in: context, x: column, y: waveformTop + display.textSize.rulerHeight,
                                              available: interior / 2, startsSelection: isStart, font: display.font,
                                              ink: .white, backing: .black.opacity(0.82))
                }
            }
            if let snapped = session.navigation.snappedSelectionMarker, (range.lowerBound...range.upperBound).contains(snapped) {
                let column = min(size.width - 5, max(5, x(snapped)))
                let center = waveformTop + 5
                let diamond = Path { path in
                    path.move(to: CGPoint(x: column, y: center - 4))
                    path.addLine(to: CGPoint(x: column + 4, y: center))
                    path.addLine(to: CGPoint(x: column, y: center + 4))
                    path.addLine(to: CGPoint(x: column - 4, y: center))
                    path.closeSubpath()
                }
                context.stroke(diamond, with: .color(.black), lineWidth: 3)
                context.fill(diamond, with: .color(.yellow))
            }
        }
    }

    private func channelName(_ channel: Int) -> String {
        switch session.clip.channelCount {
        case 1: "Mono"
        case 2: channel == 0 ? "L" : "R"
        default: "Ch \(channel + 1)"
        }
    }

    private func channelInk(_ channel: Int, included: Bool) -> Color {
        guard included else { return .gray }
        if overlay && display.patterned { return channel == 0 ? .white : waveformColour.color }
        if overlay && channel > 0 {
            return Color(hue: Double(channel % 9) / 9, saturation: 0.58, brightness: 0.96).opacity(display.highContrast ? 0.85 : 0.55)
        }
        return waveformColour.color
    }

    private func outlineStyle(_ channel: Int, patterned: Bool) -> StrokeStyle {
        let patterns: [[CGFloat]] = [[], [6, 4], [1, 4], [10, 3, 1, 3]]
        return StrokeStyle(lineWidth: display.highContrast || patterned ? 2 : 1,
                           lineCap: patterned ? .round : .butt, dash: patterned ? patterns[channel % patterns.count] : [])
    }

    private func strokeWaveform(_ outline: Path, in context: GraphicsContext, ink: Color, channel: Int, patterned: Bool) {
        let stroke = outlineStyle(channel, patterned: patterned)
        if patterned && channel > 0 {
            // The outline remains distinguishable when two otherwise identical traces overlap.
            var halo = stroke
            halo.lineWidth += 2
            context.stroke(outline, with: .color(.black), style: halo)
        }
        context.stroke(outline, with: .color(ink), style: stroke)
    }

    private func drawLegend(in context: GraphicsContext, y: CGFloat, height: CGFloat, width: CGFloat, rows: Int) {
        let cell: CGFloat = rows == 2 ? 64 : (display.enlarged ? 86 : 68)
        let count = min(rows, max(1, Int((width - 16) / cell)))
        let box = CGRect(x: 5, y: y - height / 2 + 3,
                         width: min(width - 5, cell * CGFloat(count) + 6), height: height - 6)
        guard box.width > 0 else { return }
        context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.black.opacity(0.84)))
        for channel in 0..<count {
            let start = 10 + CGFloat(channel) * cell
            let included = session.navigation.channelScope?.contains(channel) != false
            var line = Path()
            line.move(to: CGPoint(x: start, y: y))
            line.addLine(to: CGPoint(x: start + 22, y: y))
            context.stroke(line, with: .color(channelInk(channel, included: included)), style: outlineStyle(channel, patterned: true))
            let name = channelName(channel) + (included ? "" : " ×")
            context.draw(Text(name).font(display.font).foregroundStyle(.white),
                         at: CGPoint(x: start + 27, y: y), anchor: .leading)
        }
    }

    private func drawPreview(in context: GraphicsContext, start: CGFloat, end: CGFloat, ruler: CGFloat, size: CGSize, showsLabel: Bool) {
        guard size.height > ruler + 4 else { return }
        let left = max(1, min(size.width - 1, start))
        let right = max(left, min(size.width - 1, end))
        var outline = Path()
        if right - left < 3 {
            outline.move(to: CGPoint(x: left, y: ruler + 3))
            outline.addLine(to: CGPoint(x: left, y: size.height - 2))
        } else {
            outline.addRect(CGRect(x: left, y: ruler + 3, width: right - left, height: size.height - ruler - 5))
        }
        EditorGuide.previewOutline(in: context, path: outline, width: display.guideWidth, ink: .white, backing: .black, pattern: previewPattern)
        if showsLabel, right - left > 110 {
            let y = size.height - 12
            context.fill(Path(roundedRect: CGRect(x: left + 4, y: y - 10, width: 98, height: 20), cornerRadius: 3), with: .color(.black.opacity(0.86)))
            context.draw(Text("Preview range").font(.caption.weight(.semibold)).foregroundStyle(.white),
                         at: CGPoint(x: left + 8, y: y), anchor: .leading)
        }
    }

    private func stroke(in context: GraphicsContext, from: CGPoint, to: CGPoint, color: Color, width: CGFloat = 1) {
        var line = Path()
        line.move(to: from); line.addLine(to: to)
        context.stroke(line, with: .color(color), lineWidth: width)
    }
}

/// A transport tick only invalidates this transparent canvas while the visible range stays still.
struct WaveformPlayhead: View {
    let session: EditorSession
    let range: Range<Int>
    let overview: Bool
    let rulerHeight: CGFloat
    let width: CGFloat
    @AppStorage("guide.playhead") private var pattern = GuidePattern.solid

    var body: some View {
        let position = session.position
        Canvas { context, size in
            guard position >= range.lowerBound, position <= range.upperBound else { return }
            let column = WaveformTimeScale(range: range, width: size.width).x(at: position)
            EditorGuide.playhead(in: context, size: size, column: column, top: overview ? 0 : rulerHeight - width - 3,
                                 width: width, ink: .white, backing: .black, showsHandle: !overview, pattern: pattern)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
