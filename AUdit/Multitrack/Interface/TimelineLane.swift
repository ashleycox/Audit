import AppKit
import AVFAudio
import SwiftUI

struct RegionDrawing: Sendable {
    let region: TimelineRegion
    let visible: Range<Int>
    let channels: [[WaveformPeaks.Bin]]
    let media: UUID
    let format: TrackFormat

    @concurrent static func bins(for region: TimelineRegion, track: TimelineTrack, project: TimelineProject,
                                 visible: Range<Int>, width: Int) async throws -> [[WaveformPeaks.Bin]] {
        guard let media = project.assets[region.asset], width > 0, !visible.isEmpty else { return [] }
        let lower = region.source.lowerBound + (visible.lowerBound - region.start)
        let source = lower..<(lower + visible.count)
        let format = project.format(of: track)
        // Reuse source waveform peaks when playback needs no gain, fade or channel projection.
        // Otherwise derive peaks from the projected samples.
        if region.gainDB == 0, region.fadeIn == 0, region.fadeOut == 0,
           media.channelCount <= 2, format == .stereo || media.channelCount == 1, !StereoDownmix.needsStereoRemap(media) {
            return try await WaveformPeaks.build(clip: media, range: source, width: width).channels
        }

        // Use the same dry samples as playback and passage edits.
        let projection = WaveformPeakCache.Projection(fadeIn: region.fadeInRange, fadeOut: region.fadeOutRange,
                                                       mono: format == .mono, layout: media.sourceFormat?.channelLayout,
                                                       gainDB: region.gainDB, fadeInShape: region.fadeInShape,
                                                       fadeOutShape: region.fadeOutShape)
        return try await WaveformPeakCache.shared.peaks(clip: media, range: source, width: width, projection: projection) { subrange in
            let start = region.start + (subrange.lowerBound - region.source.lowerBound)
            let mix = try TimelineMixer.drySamples(track, in: project, within: start..<(start + subrange.count), regions: [region])
            if projection.mono { return stride(from: 0, to: mix.count, by: 2).map { mix[$0] } }
            return mix
        }.channels
    }

}

struct TimelineLane: View {
    let track: TimelineTrack
    let session: TimelineSession
    var highlight: AnalysisHighlight?
    var interaction: TimelineLaneInteraction?
    @State private var drawings: [UUID: RegionDrawing] = [:]
    @State private var dragPreview: TimelineClipDragPreview?
    private var display = EditorDisplay()
    private var labelHeight: CGFloat { min(30, display.textSize.rulerHeight - 7) }

    private struct DrawRequest: Hashable {
        let media: [UUID?]
        let regions: [TimelineRegion]
        let frames: Range<Int>
        let width: Int
        let format: TrackFormat
    }

    var body: some View {
        GeometryReader { geometry in
            let visible = session.visibleRange
            let project = session.project
            let layout = TimelineClipGeometry(size: geometry.size, visible: visible, labelHeight: labelHeight)
            let clips = track.regions.filter { layout.box(for: $0) != nil }
            let selected = clips.first { $0.id == session.selectedRegion }
            let editable = session.editingAvailable && session.trackDialog == nil && !track.locked
            let joins = session.directCrossfadeTargets(on: track)
            // Key waveform work to the media revisions, regions, view range and track format. A
            // resized or edited lane must request new peaks even when clip IDs stay the same.
            let request = DrawRequest(media: track.regions.map { project.assets[$0.asset]?.sampleIdentity }, regions: track.regions, frames: visible, width: max(1, Int(geometry.size.width)), format: project.format(of: track))
            Canvas { context, size in
                guard size.width > 2, size.height > 6 else { return }
                let stereo = request.format == .stereo
                let channels = stereo ? 2 : 1
                let rowHeight = layout.waveformRowHeight(channels: channels)
                for clip in clips {
                    guard let box = layout.box(for: clip) else { continue }
                    let path = Path(roundedRect: box, cornerRadius: 3)
                    let missing = project.assets[clip.asset] == nil
                    let ink: Color = display.highContrast || display.patterned ? .primary : .accentColor
                    let border = StrokeStyle(lineWidth: selected?.id == clip.id ? display.guideWidth + 1 : 1,
                                             dash: missing ? [5, 4] : [])
                    context.fill(path, with: .color(ink.opacity(display.highContrast ? 0.24 : 0.20)))
                    context.stroke(path, with: .color(ink), style: border)
                    // The old drawing may remain in state while new peaks are prepared. Validate
                    // region, sample identity and format, then map the drawing's own frames into
                    // the current viewport.
                    guard let drawing = drawings[clip.id], drawing.region == clip, drawing.format == request.format,
                          drawing.media == project.assets[clip.asset]?.sampleIdentity, !drawing.channels.isEmpty else { continue }
                    let left = layout.x(at: drawing.visible.lowerBound)
                    let right = layout.x(at: drawing.visible.upperBound)
                    for row in 0..<channels {
                        let bins = drawing.channels[min(row, drawing.channels.count - 1)]
                        let middle = layout.waveformMidpoint(channel: row, channels: channels)
                        let amplitude = max(1, rowHeight * 0.5 - 4)
                        var waveform = Path()
                        for (index, bin) in bins.enumerated() {
                            let column = left + Double(index) * (right - left) / Double(bins.count)
                            waveform.move(to: CGPoint(x: column, y: middle - CGFloat(min(1, bin.high)) * amplitude))
                            waveform.addLine(to: CGPoint(x: column, y: middle - CGFloat(max(-1, bin.low)) * amplitude))
                        }
                        context.stroke(waveform, with: .color(.primary.opacity(display.highContrast ? 1 : 0.8)), lineWidth: 1)
                    }
                }
                if session.selectedTracks.contains(track.id), !session.selection.isEmpty {
                    let start = layout.x(at: session.selection.lowerBound), end = layout.x(at: session.selection.upperBound)
                    // Limit the selection fill to the active channel row only for a stereo lane.
                    // The time bounds still come from the project's selection.
                    let channelOnly = stereo && session.passageChannel != .both
                    let y = channelOnly ? layout.waveformTop + (session.passageChannel == .right ? rowHeight : 0) : 0
                    let height = channelOnly ? rowHeight : size.height
                    context.fill(Path(CGRect(x: start, y: y, width: max(0, end - start), height: height)),
                                 with: .color(.accentColor.opacity(display.highContrast ? 0.30 : 0.14)))
                    for (column, isStart) in [(start, true), (end, false)] where column >= 0 && column <= size.width {
                        let edge = min(size.width - 1, max(1, column))
                        EditorGuide.bracket(in: context, x: edge, top: y + 2, bottom: y + height - 2,
                                            startsSelection: isStart, width: display.guideWidth,
                                            ink: .primary, backing: Color(nsColor: .windowBackgroundColor))
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .accessibilityHidden(true)
            .overlay { clipLabels(clips, joins: joins, layout: layout) }
            .overlay {
                if let highlight, highlight.tracks.contains(track.id) {
                    AnalysisRangeMarker(highlight: highlight, visible: visible,
                                        channelRows: request.format == .stereo ? 2 : 1,
                                        topInset: layout.waveformTop, edge: .top)
                }
            }
            .overlay { TimelinePlayhead(session: session, visible: visible, width: display.guideWidth) }
            .overlay { clipGuides(clips, selected: editable ? selected : nil, joins: joins, layout: layout) }
            .overlay {
                LaneInput(track: track, session: session, focusInset: display.focusInset, layout: layout,
                          interaction: interaction) { dragPreview = $0 }
            }
            .task(id: request) {
                var result: [UUID: RegionDrawing] = [:]
                for region in request.regions {
                    let lower = max(region.start, visible.lowerBound)
                    let upper = min(region.end, visible.upperBound)
                    guard upper > lower, let media = project.assets[region.asset]?.sampleIdentity else { continue }
                    // Give the visible part of each clip a share of the lane's pixel budget.
                    // Offscreen clip material has no bins to draw.
                    let width = max(1, Int(Double(upper - lower) / Double(max(1, visible.count)) * Double(request.width)))
                    guard let bins = try? await RegionDrawing.bins(for: region, track: track, project: project, visible: lower..<upper, width: width),
                          !Task.isCancelled else { return }
                    result[region.id] = RegionDrawing(region: region, visible: lower..<upper, channels: bins, media: media, format: request.format)
                }
                drawings = result
            }
        }
    }

    private func clipLabels(_ clips: [TimelineRegion], joins: [TimelineCrossfadeDraft], layout: TimelineClipGeometry) -> some View {
        let labels = layout.titleBoxes(for: clips)
        let cutFrames = Set(joins.map(\.join.frame).filter { layout.crossfadeHandle(at: $0) != nil })
        return ZStack(alignment: .topLeading) {
            ForEach(clips) { clip in
                if let box = labels[clip.id] {
                    Text(clip.name)
                        .font(display.font.weight(.semibold))
                        .lineLimit(1)
                        .padding(.leading, cutFrames.contains(clip.start) ? 11 : 5)
                        .padding(.trailing, cutFrames.contains(clip.end) ? 11 : 5)
                        .frame(width: box.width, height: box.height, alignment: .leading)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.94))
                        .clipped()
                        .position(x: box.midX, y: box.midY)
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func clipGuides(_ clips: [TimelineRegion], selected: TimelineRegion?, joins: [TimelineCrossfadeDraft],
                            layout: TimelineClipGeometry) -> some View {
        let incoming = interaction?.clipPlacement.flatMap { $0.0 == track.id ? $0.1 : nil }
        let file = interaction?.filePlacement.flatMap { $0.track == track.id ? $0 : nil }
        let preview = (incoming ?? dragPreview).flatMap { preview -> TimelineClipDragPreview? in
            guard preview.revision == session.revision, preview.layout == layout else { return nil }
            switch preview.edit {
            case .adjust(_, let clip): return clip.id == selected?.id ? preview : nil
            case .move: return session.clipPlacementAvailable ? preview : nil
            case .crossfade(let join, _): return joins.contains { $0.join == join } ? preview : nil
            }
        }
        let adjusted: (TimelineClipAdjustment, TimelineRegion)?
        if case .adjust(let adjustment, let clip) = preview?.edit, clip.id == selected?.id { adjusted = (adjustment, clip) }
        else { adjusted = nil }
        return Canvas { context, _ in
            for clip in clips {
                let displayed = adjusted?.1.id == clip.id ? adjusted?.1 ?? clip : clip
                if let box = layout.box(for: displayed) {
                    drawFades(for: displayed, in: context, box: box, layout: layout)
                }
            }
            if let selected {
                drawHandles(for: adjusted?.1 ?? selected, active: adjusted?.0, in: context, layout: layout)
            }
            for join in joins {
                if let rect = layout.crossfadeHandle(at: join.join.frame) { drawCrossfadeHandle(in: context, rect: rect) }
            }
            if let plan = interaction?.movePlan, interaction?.clipPlacement?.1.revision == session.revision {
                for linked in plan.changed[track.id] ?? [] {
                    if let box = layout.box(for: linked) {
                        context.fill(Path(box), with: .color(.accentColor.opacity(0.18)))
                        context.stroke(Path(box), with: .color(.primary), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    }
                }
                if incoming != nil {
                    for (spans, colour) in [(plan.overlaps, Color.orange), (plan.gaps, Color.secondary)] {
                        for span in spans where span.overlaps(layout.visible) {
                            let rect = CGRect(x: layout.x(at: span.lowerBound), y: 0,
                                              width: layout.x(at: span.upperBound) - layout.x(at: span.lowerBound),
                                              height: layout.size.height)
                            context.fill(Path(rect), with: .color(colour.opacity(0.26)))
                        }
                    }
                }
            }
            if let preview { drawEditPreview(preview.edit, in: context, layout: layout) }
            if let file, session.audioImportTrack(track.id) != nil { drawImportPreview(file, in: context, layout: layout) }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func drawCrossfadeHandle(in context: GraphicsContext, rect: CGRect) {
        let box = rect.insetBy(dx: 1, dy: 2)
        let outline = Path(roundedRect: box, cornerRadius: 3)
        context.fill(outline, with: .color(Color(nsColor: .windowBackgroundColor)))
        context.stroke(outline, with: .color(.primary))
        var ramps = Path()
        ramps.move(to: CGPoint(x: box.minX + 2, y: box.minY + 3))
        ramps.addLine(to: CGPoint(x: box.maxX - 2, y: box.maxY - 3))
        ramps.addLine(to: CGPoint(x: box.maxX - 2, y: box.minY + 3))
        ramps.addLine(to: CGPoint(x: box.minX + 2, y: box.maxY - 3))
        ramps.closeSubpath()
        context.stroke(ramps, with: .color(.primary), lineWidth: display.highContrast ? 1.5 : 1)
    }

    private func drawEditPreview(_ edit: TimelineClipDragPreview.Edit, in context: GraphicsContext, layout: TimelineClipGeometry) {
        let box: CGRect
        let label: String
        switch edit {
        case .adjust(let adjustment, let clip):
            guard let bounds = layout.box(for: clip) else { return }
            box = bounds
            let before = track.regions.first { $0.id == clip.id } ?? clip
            let delta = adjustment.frame(in: clip) - adjustment.frame(in: before)
            label = "\(adjustment.value(in: clip)) · \(delta >= 0 ? "+" : "")\(delta)"
            let x = layout.x(at: adjustment.frame(in: clip))
            context.fill(Path(CGRect(x: x, y: 0, width: 2, height: layout.size.height)), with: .color(.accentColor))
        case .move(let clip, let snap):
            guard let bounds = layout.box(for: clip) else { return }
            box = bounds
            let start = "Move · \(clip.start.formatted()) · \(interaction?.movePlan?.summary ?? session.trackNames[track])"
            if let snap {
                let x = layout.x(at: snap.frame)
                var guide = Path()
                guide.move(to: CGPoint(x: x, y: 0))
                guide.addLine(to: CGPoint(x: x, y: layout.size.height))
                EditorGuide.previewOutline(in: context, path: guide, width: display.guideWidth, ink: .primary,
                                           backing: Color(nsColor: .windowBackgroundColor))
                label = "\(snap.name) · \(start)"
            } else { label = start }
        case .crossfade(let join, let frames):
            guard let overlap = join.overlap(frames: frames) else { return }
            let start = max(0, layout.x(at: overlap.lowerBound))
            let finish = min(layout.size.width, layout.x(at: overlap.upperBound))
            box = CGRect(x: start, y: 4, width: max(2, finish - start), height: max(1, layout.size.height - 8))
            context.fill(Path(box), with: .color(.primary.opacity(0.17)))
            label = "Crossfade · \(frames.formatted()) frames"
        }
        EditorGuide.previewOutline(in: context, path: Path(roundedRect: box, cornerRadius: 3),
                                   width: display.guideWidth, ink: .primary, backing: Color(nsColor: .windowBackgroundColor))
        let problem = interaction?.blockedMove
        drawDragValue(problem ?? label, context: context, box: box, layout: layout,
                      fallback: problem == nil ? interaction?.movePlan?.summary ?? label : "Move blocked")
    }

    private func drawImportPreview(_ file: TimelineLaneInteraction.Placement, in context: GraphicsContext,
                                   layout: TimelineClipGeometry) {
        let column = min(max(1, layout.x(at: file.frame)), layout.size.width - 1)
        let guide = Path { path in
            path.move(to: CGPoint(x: column, y: 0))
            path.addLine(to: CGPoint(x: column, y: layout.size.height))
        }
        EditorGuide.previewOutline(in: context, path: guide, width: display.guideWidth, ink: Color(nsColor: .systemTeal),
                                   backing: Color(nsColor: .textBackgroundColor))
        let time = EditorTime.string(frame: file.frame, rate: session.rate)
        let number = session.project.tracks.firstIndex(where: { $0.id == track.id }).map { $0 + 1 } ?? 1
        drawDragValue("\(file.name) · \(session.trackNames[track]) · \(time)", context: context,
                      box: CGRect(x: column, y: 0, width: 0, height: layout.size.height), layout: layout,
                      fallback: "Track \(number.formatted()) · \(time)")
    }

    private func drawFades(for clip: TimelineRegion, in context: GraphicsContext, box: CGRect, layout: TimelineClipGeometry) {
        let top = max(box.minY + 8, layout.waveformTop + 3)
        let height = min(18, box.maxY - top - 6)
        guard height >= 5 else { return }
        for (ramp, rising) in [(clip.fadeInRange, true), (clip.fadeOutRange, false)] {
            guard let ramp else { continue }
            let sourceStart = clip.source.lowerBound + (max(layout.visible.lowerBound, clip.start) - clip.start)
            let sourceFinish = clip.source.upperBound - (clip.end - min(layout.visible.upperBound, clip.end))
            let source = sourceStart..<sourceFinish
            // Restrict the drawing to the visible part of the original source ramp. Calculate gains
            // from the full ramp so a trimmed or scrolled fade keeps its original slope.
            let span = ramp.clamped(to: source)
            guard !span.isEmpty else { continue }
            func point(_ frame: Int) -> CGPoint {
                let progress = CGFloat(frame - ramp.lowerBound) / CGFloat(ramp.count)
                let x = layout.x(at: clip.start + (frame - clip.source.lowerBound))
                let shape = (rising ? clip.fadeInShape : clip.fadeOutShape) ?? .linear
                return CGPoint(x: x, y: top + height * (1 - shape.amplitude(rising ? progress : 1 - progress)))
            }
            var line = Path()
            line.move(to: point(span.lowerBound))
            let steps = min(32, span.count)
            for step in 1...steps {
                let frame = span.lowerBound + (span.count / steps) * step + ((span.count % steps) * step) / steps
                line.addLine(to: point(frame))
            }
            context.stroke(line, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 3)
            context.stroke(line, with: .color(.primary), lineWidth: display.highContrast ? 2 : 1)
        }
    }

    private func drawHandles(for clip: TimelineRegion, active: TimelineClipAdjustment?, in context: GraphicsContext,
                             layout: TimelineClipGeometry) {
        if let grip = layout.moveGrip(for: clip) {
            context.fill(Path(roundedRect: grip, cornerRadius: 3), with: .color(Color(nsColor: .windowBackgroundColor)))
            context.draw(Image(systemName: "arrow.left.and.right"), at: CGPoint(x: grip.midX, y: grip.midY))
        }
        for adjustment in TimelineClipAdjustment.allCases {
            guard let point = layout.handleCenter(adjustment, for: clip) else { continue }
            var handle = Path()
            if adjustment.trims {
                handle = Path(roundedRect: CGRect(x: point.x - 2.5, y: point.y - 5, width: 5, height: 10), cornerRadius: 1.5)
            } else {
                handle.move(to: CGPoint(x: point.x, y: point.y - 4.5))
                handle.addLine(to: CGPoint(x: point.x + 4.5, y: point.y))
                handle.addLine(to: CGPoint(x: point.x, y: point.y + 4.5))
                handle.addLine(to: CGPoint(x: point.x - 4.5, y: point.y))
                handle.closeSubpath()
            }
            context.stroke(handle, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 4)
            context.fill(handle, with: .color(adjustment == active && !display.highContrast ? .accentColor : .primary))
        }
    }

    private func drawDragValue(_ label: String, context: GraphicsContext, box: CGRect,
                               layout: TimelineClipGeometry, fallback: String? = nil) {
        var value = context.resolve(Text(label).font(display.timeFont))
        let proposal = CGSize(width: .infinity, height: layout.size.height)
        var measured = value.measure(in: proposal)
        if measured.width + 12 >= layout.size.width, let fallback {
            value = context.resolve(Text(fallback).font(display.timeFont))
            measured = value.measure(in: proposal)
        }
        guard measured.width + 12 < layout.size.width else { return }
        let width = measured.width + 12, height = measured.height + 4
        let x = min(layout.size.width - width - 2, max(2, box.midX - width / 2))
        let rect = CGRect(x: x, y: box.midY - height / 2, width: width, height: height)
        context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color(nsColor: .windowBackgroundColor)))
        context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(.primary))
        context.draw(value, at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

private struct TimelinePlayhead: View {
    @AppStorage("guide.preview") private var previewPattern = GuidePattern.dashes
    @AppStorage("guide.playhead") private var playheadPattern = GuidePattern.solid
    let session: TimelineSession
    let visible: Range<Int>
    let width: CGFloat

    var body: some View {
        let position = session.position
        let audition = session.auditionPosition
        Canvas { context, size in
            let scale = WaveformTimeScale(range: visible, width: size.width)
            if let audition, (visible.lowerBound...visible.upperBound).contains(audition), size.width > 2 {
                let x = min(size.width - 1, max(1, scale.x(at: audition)))
                let line = Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                EditorGuide.previewOutline(in: context, path: line, width: width, ink: Color(nsColor: .systemTeal),
                                           backing: Color(nsColor: .textBackgroundColor), pattern: previewPattern)
            }
            guard position >= visible.lowerBound, position <= visible.upperBound, size.width > width + 2 else { return }
            let column = scale.x(at: position)
            EditorGuide.playhead(in: context, size: size, column: column, top: 0, width: width,
                                 ink: .primary, backing: Color(nsColor: .textBackgroundColor), pattern: playheadPattern)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct LaneInput: NSViewRepresentable {
    let track: TimelineTrack
    let session: TimelineSession
    let focusInset: CGFloat
    let layout: TimelineClipGeometry
    let interaction: TimelineLaneInteraction?
    let preview: (TimelineClipDragPreview?) -> Void
    @AppStorage(HelpTags.preference) private var helpTagsEnabled = true
    func makeNSView(context: Context) -> LaneResponder {
        LaneResponder(session: session, track: track)
    }
    func updateNSView(_ view: LaneResponder, context: Context) {
        view.session = session
        view.track = track
        view.interaction = interaction
        view.focusInset = focusInset
        view.labelHeight = layout.labelHeight
        view.previewClip = preview
        view.updateHandleCursors()
        view.toolTip = helpTagsEnabled ? "Drag the waveform to select audio or a clip name to move it." : nil
        view.applyFocusRequest(session.keyboardFocusRequest)
        view.updateAccessibility(in: session)
    }
}

final class LaneResponder: TimelineNavigationResponder, EditorKeyTarget {
    let heldShortcutKeys = HeldShortcutKeys()
    var track: TimelineTrack
    var shortcuts = ShortcutStore.shared
    var labelHeight: CGFloat = 17
    var previewClip: ((TimelineClipDragPreview?) -> Void)?
    weak var interaction: TimelineLaneInteraction? {
        didSet {
            guard oldValue !== interaction else { return }
            oldValue?.remove(self)
            interaction?.add(self)
        }
    }
    var focusInset: CGFloat = 3 {
        didSet { if oldValue != focusInset { noteFocusRingMaskChanged() } }
    }
    private var scheduledFocus: UUID?
    private var clipDrag: ClipDrag?
    private var selectionDrag: (anchor: Int, initial: Range<Int>, revision: UUID)?
    private var pointerViewport: TimelineViewportSnapshot?
    private var movingSelectionFrom: Int?
    private var latestDragPoint: CGPoint?
    private var lastDragModifiers: NSEvent.ModifierFlags = []
    private let edgeScroll = TimeViewportEdgeScroll()
    private var handleCursors: [CGRect] = []
    private var moveCursors: [CGRect] = []

    private struct ClipDrag {
        enum Action {
            case adjust(TimelineClipAdjustment, TimelineRegion, mediaFrames: Int)
            case move(TimelineRegion, targets: [TimelineClipSnap], playhead: Int, selection: Range<Int>)
            case crossfade(TimelineCrossfadeDraft)
        }

        let action: Action
        let revision: UUID
        let layout: TimelineClipGeometry
        let initialPoint: CGPoint
        let pointer: PointerPolicy
        let snapping: EditSnap
        let rate: Double

        func preview(at point: CGPoint, in currentLayout: TimelineClipGeometry, movingAcrossTracks: Bool = false,
                     targets destinationTargets: [TimelineClipSnap]? = nil, bypassSnap: Bool) -> TimelineClipDragPreview? {
            let distance = point.x - initialPoint.x
            // Add the viewport shift to the mouse movement so edge scrolling continues to change
            // the edit even if the pointer stays against the window edge.
            let offset = currentLayout.visible.lowerBound - layout.visible.lowerBound
            guard abs(distance) >= pointer.dragThreshold || offset != 0 || movingAcrossTracks else { return nil }
            let movement = layout.delta(for: distance)
            let (sum, overflow) = movement.addingReportingOverflow(offset)
            let delta = overflow ? (offset > 0 ? Int.max : Int.min) : sum
            let edit: TimelineClipDragPreview.Edit
            switch action {
            case .adjust(let adjustment, let clip, let mediaFrames):
                guard let adjusted = adjustment.applying(delta, to: clip, mediaFrames: mediaFrames) else { return nil }
                edit = .adjust(adjustment, adjusted)
            case .move(let clip, let targets, _, _):
                let placement = TimelineClipPlacement(clip, delta: delta, targets: destinationTargets ?? targets,
                                                      rule: snapping, scale: WaveformTimeScale(range: layout.visible, width: layout.size.width),
                                                      rate: rate, bypass: bypassSnap)
                edit = .move(placement.clip, placement.snap)
            case .crossfade(let draft):
                let join = draft.join
                let magnitude = delta.magnitude
                // A crossfade drag describes half the overlap width. Double the distance safely and
                // clamp it to the overlap supported by the adjacent sources.
                let width = magnitude >= UInt(Int.max / 2) ? Int.max : Int(magnitude) * 2
                edit = .crossfade(join, frames: min(join.maximumFrames, max(join.minimumFrames, width)))
            }
            return TimelineClipDragPreview(edit: edit, revision: revision, layout: currentLayout)
        }
    }

    init(session: TimelineSession, track: TimelineTrack) {
        self.track = track
        super.init(frame: .zero)
        self.session = session
        setAccessibilityElement(true)
        // The drawing is a single press target. Giving a childless lane
        // the group role invited VoiceOver to interact with an empty group.
        setAccessibilityRole(.button)
        setAccessibilityHelp("Focus this track without changing the selection.")
        updateAccessibility(in: session)
        focusRingType = .exterior
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }

    /// Keep the lane value about this track. The project clock is available
    /// separately and via Read Playhead. Republishing it on every visible
    /// lane during playback interrupts navigation through the track list.
    func updateAccessibility(in session: TimelineSession) {
        let label = session.trackNames[track] + " timeline"
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
        if isAccessibilityEnabled() != session.timelineNavigationAvailable {
            setAccessibilityEnabled(session.timelineNavigationAvailable)
        }
        var parts = [session.selectedTracks.contains(track.id) ? "Selected" : "Unselected"]
        if track.locked { parts.append("locked") }
        let count = track.regions.count
        parts.append(count == 1 ? "1 clip" : "\(count.formatted()) clips")
        if let id = session.selectedRegion, let clip = track.regions.first(where: { $0.id == id }) {
            parts.append("Selected clip \(clip.name)")
        }
        let value = parts.joined(separator: ", ")
        if accessibilityValue() as? String != value { setAccessibilityValue(value) }
    }

    override var isFlipped: Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        // Tabbing or clicking into a lane supersedes any queued request.
        // Neither changes the tracks selected for editing.
        session?.setTrackCommandTarget(track.id)
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // SwiftUI can configure a lane before attaching it to a window.
        // Wait for attachment before scheduling the one-shot focus change.
        if let session { applyFocusRequest(session.keyboardFocusRequest) }
    }

    @discardableResult func applyFocusRequest(_ request: TrackFocusRequest?) -> Task<Void, Never>? {
        guard let request, request.track == track.id, scheduledFocus != request.id,
              let window, session?.keyboardFocusRequest == request else { return nil }
        scheduledFocus = request.id
        let previous = window.firstResponder
        return Task { @MainActor [weak self, weak window, weak previous] in
            guard let self, self.scheduledFocus == request.id else { return }
            self.scheduledFocus = nil
            // A view being replaced must leave the request for the new lane.
            // Once attached, consume it even if the user has since moved to a
            // different control. Never replay that jump on a later redraw.
            guard let window, self.window === window, self.track.id == request.track,
                  // While a sheet is disappearing its owner will honour
                  // the request on didEndSheet. Do not consume it early.
                  window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                  let session = self.session, session.consumeTrackFocus(request),
                  window.firstResponder === previous || window.firstResponder === window else { return }
            // ScrollViewReader first creates a distant row using the list's
            // estimated row heights. Once the waveform has its real size,
            // ensure the target is actually on screen before focusing it.
            if !self.bounds.isEmpty, !self.visibleRect.contains(self.bounds) {
                self.scrollToVisible(self.bounds)
            }
            window.makeFirstResponder(self)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let session, session.timelineNavigationAvailable,
              let window, window.makeFirstResponder(self) else { return false }
        session.setTrackCommandTarget(track.id)
        return true
    }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: focusInset, dy: focusInset) }
    override func drawFocusRingMask() { focusRingMaskBounds.fill() }

    override func keyDown(with event: NSEvent) {
        if (clipDrag != nil || selectionDrag != nil), event.charactersIgnoringModifiers == "\u{1b}" {
            cancelPointerDrag(restoringSelection: true)
            return
        }
        guard let command = shortcuts.command(for: event) else { super.keyDown(with: event); return }
        if event.isARepeat && !command.allowsRepeat { return }
        guard let session else { super.keyDown(with: event); return }
        let menus = ApplicationActions.auxiliaryMenus
        if ApplicationActions.run(command, from: window.flatMap { menus?.scoped(to: $0) } ?? menus) { return }
        // Use the key event's host time for commands that depend on audible position. Pass
        // unhandled events to AppKit.
        if !session.perform(command, at: AVAudioTime.hostTime(forSeconds: event.timestamp), inputEvent: event) {
            super.keyDown(with: event)
        }
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        heldShortcutKeys.cancel()
        cancelPointerDrag(restoringSelection: true)
        session?.pausedWinding.lostFocus()
        session?.speech.cancelSeek()
        return true
    }

    override func keyUp(with event: NSEvent) {
        if session?.pausedWinding.release(event) != true { super.keyUp(with: event) }
    }

    override func layout() {
        super.layout()
        updateHandleCursors()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            cancelNavigationGesture()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func cancelNavigationGesture() {
        cancelPointerDrag(restoringSelection: true)
        clearFilePlacement()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for rect in moveCursors { addCursorRect(rect, cursor: .openHand) }
        for rect in handleCursors { addCursorRect(rect, cursor: .resizeLeftRight) }
    }

    func updateHandleCursors() {
        var areas: [CGRect] = []
        var labels: [CGRect] = []
        if let session {
            let layout = clipLayout(in: session)
            if let clip = editableSelectedClip(in: session) {
                areas = TimelineClipAdjustment.allCases.compactMap { layout.handleArea($0, for: clip)?.intersection(bounds) }
            }
            if session.canSeekTimelineRuler, session.selectedTracks.contains(track.id) {
                areas += layout.selectionHandleAreas(session.selection, trackChannel: pointerSelectionChannel(in: session))
            }
            if session.clipPlacementAvailable, let track = editableTrack(in: session) {
                let boxes = layout.titleBoxes(for: track.regions)
                labels = track.regions.compactMap { session.project.assets[$0.asset] != nil ? boxes[$0.id] : nil }
                if let selected = editableSelectedClip(in: session), let grip = layout.moveGrip(for: selected) { labels.append(grip) }
                areas += session.directCrossfadeTargets(on: track).compactMap { layout.crossfadeHandle(at: $0.join.frame) }
            }
        }
        guard areas != handleCursors || labels != moveCursors else { return }
        handleCursors = areas
        moveCursors = labels
        window?.invalidateCursorRects(for: self)
    }

    private func clipLayout(in session: TimelineSession) -> TimelineClipGeometry {
        .init(size: bounds.size, visible: session.visibleRange, labelHeight: labelHeight)
    }

    private func editableTrack(in session: TimelineSession) -> TimelineTrack? {
        session.project.tracks.first { $0.id == track.id && !$0.locked }
    }

    private func pointerSelectionChannel(in session: TimelineSession) -> StereoEditTarget {
        session.project.format(of: track) == .stereo ? session.passageChannel : .both
    }

    private func editableSelectedClip(in session: TimelineSession) -> TimelineRegion? {
        guard session.editingAvailable, session.trackDialog == nil,
              let lane = editableTrack(in: session),
              let clip = lane.regions.first(where: { $0.id == session.selectedRegion }),
              session.project.assets[clip.asset] != nil else { return nil }
        return clip
    }

    private func currentClipDrag(in session: TimelineSession) -> ClipDrag? {
        let current = clipLayout(in: session)
        // Keep a drag tied to the original edit revision and zoom. A horizontal pan contributes
        // a separate offset. Resizing or zooming changes the drag scale.
        guard let clipDrag, clipDrag.revision == session.revision, clipDrag.layout.size == current.size,
              clipDrag.layout.visible.count == current.visible.count else { return nil }
        switch clipDrag.action {
        case .adjust(_, let clip, _):
            guard editableSelectedClip(in: session) == clip else { return nil }
        case .move(let clip, _, let playhead, let selection):
            guard session.clipPlacementAvailable, editableTrack(in: session)?.regions.contains(clip) == true,
                  session.currentPosition() == playhead, session.selection == selection else { return nil }
        case .crossfade(let draft):
            guard session.crossfadeTarget(at: draft.join.frame, on: track.id) == draft else { return nil }
        }
        return clipDrag
    }

    private func cancelPointerDrag(restoringSelection: Bool = false) {
        edgeScroll.stop()
        // Restore the pre-drag selection only in its own revision. Otherwise its saved positions
        // could refer to audio that has since moved.
        if restoringSelection, let selectionDrag, let session, session.revision == selectionDrag.revision {
            session.selection = selectionDrag.initial
        }
        if restoringSelection, let session { pointerViewport?.restore(in: session) }
        pointerViewport = nil
        movingSelectionFrom = nil
        selectionDrag = nil
        let placed = clipDrag != nil
        clipDrag = nil
        latestDragPoint = nil
        if placed {
            previewClip?(nil)
            interaction?.clipPlacement = nil
            interaction?.movePlan = nil
            interaction?.blockedMove = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let session, session.timelineNavigationAvailable else { return }
        window?.makeFirstResponder(self)
        session.setTrackCommandTarget(track.id)
        cancelPointerDrag(restoringSelection: true)
        if event.modifierFlags.contains(.command), session.project.tracks.count > 1 {
            session.selectTrackFromHeader(track.id)
            return
        }
        let layout = clipLayout(in: session)
        let point = convert(event.locationInWindow, from: nil)
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        pointerViewport = TimelineViewportSnapshot(session)
        // Test clip and crossfade handles before selection handles or a waveform click. The same
        // point can be near both kinds of gesture.
        if event.clickCount == 1, let action = dragAction(at: point, layout: layout, modifiers: modifiers, session: session) {
            clipDrag = ClipDrag(action: action, revision: session.revision, layout: layout, initialPoint: point,
                                pointer: PointerPolicy(defaults: session.defaults, timeline: true),
                                snapping: EditSnap(defaults: session.defaults, timeline: true), rate: session.rate)
            return
        }
        if event.clickCount == 1, modifiers.isEmpty, session.selectedTracks.contains(track.id), !session.selection.isEmpty,
           let start = layout.selectionHandle(at: point, in: session.selection, trackChannel: pointerSelectionChannel(in: session)) {
            selectionDrag = (start ? session.selection.upperBound : session.selection.lowerBound, session.selection, session.revision)
            return
        }
        if event.clickCount == 1, modifiers.isEmpty, session.selectedTracks.contains(track.id),
           session.selection.contains(layout.frame(at: point.x)) {
            switch PointerPolicy(defaults: session.defaults, timeline: true).selectedDrag {
            case .move:
                let initial = layout.frame(at: point.x)
                movingSelectionFrom = initial
                selectionDrag = (initial, session.selection, session.revision)
                return
            case .extend:
                seekAndSelectClip(at: point, layout: layout, clicks: 1, extending: true, session: session)
                return
            case .select: break
            }
        }
        seekAndSelectClip(at: point, layout: layout, clicks: event.clickCount, extending: modifiers.contains(.shift), session: session)
    }

    private func dragAction(at point: CGPoint, layout: TimelineClipGeometry, modifiers: NSEvent.ModifierFlags,
                            session: TimelineSession) -> ClipDrag.Action? {
        guard modifiers.isEmpty || modifiers == .option else { return nil }
        if modifiers.isEmpty {
            if let draft = session.directCrossfadeTargets(on: track).first(where: { layout.crossfadeHandle(at: $0.join.frame)?.contains(point) == true }) {
                return .crossfade(draft)
            }
            if let clip = editableSelectedClip(in: session), let adjustment = layout.adjustment(at: point, for: clip),
               let mediaFrames = session.project.assets[clip.asset]?.frameCount {
                return .adjust(adjustment, clip, mediaFrames: mediaFrames)
            }
        }
        guard session.clipPlacementAvailable, let lane = editableTrack(in: session) else { return nil }
        let labels = layout.titleBoxes(for: lane.regions)
        guard let clip = lane.regions.first(where: { $0.id == session.selectedRegion && layout.moveGrip(for: $0)?.contains(point) == true })
                    ?? lane.regions.last(where: { labels[$0.id]?.contains(point) == true }),
              session.project.assets[clip.asset] != nil else { return nil }
        return .move(clip, targets: session.clipSnapTargets(for: clip, on: lane),
                     playhead: session.currentPosition(), selection: session.selection)
    }

    private func seekAndSelectClip(at point: CGPoint, layout: TimelineClipGeometry, clicks: Int, extending: Bool,
                                   session: TimelineSession) {
        guard let lane = session.project.tracks.first(where: { $0.id == track.id }) else { return }
        if !session.selectedTracks.contains(track.id) { session.selectTrack(track.id) }
        let frame = layout.frame(at: point.x)
        let initial = session.selection
        let clip = lane.regions.last { frame >= $0.start && frame < $0.end }
        session.selectedRegion = clip?.id
        session.seek(frame)
        if clicks == 2, let clip { session.selection = clip.start..<clip.end }
        else if extending {
            // Shift-drag moves the nearer end of the existing selection and uses the opposite end
            // as its fixed anchor.
            let midpoint = initial.lowerBound + initial.count / 2
            let anchor = frame < midpoint ? initial.upperBound : initial.lowerBound
            selectionDrag = (anchor, initial, session.revision)
            session.selection = min(anchor, frame)..<max(anchor, frame)
        } else { selectionDrag = (frame, initial, session.revision) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let session, session.timelineNavigationAvailable, clipDrag != nil || selectionDrag != nil else {
            cancelPointerDrag()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        latestDragPoint = point
        lastDragModifiers = event.modifierFlags
        updatePointerDrag(in: session, at: point)
        guard clipDrag != nil || selectionDrag != nil else { return }
        edgeScroll.update(at: point.x, width: bounds.width) { [weak self, weak session] distance in
            guard let self, let session, session.canSeekTimelineRuler, let point = latestDragPoint,
                  window == nil || window?.isKeyWindow == true else { self?.cancelPointerDrag(restoringSelection: true); return false }
            let time = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
            let speed = PointerPolicy(defaults: session.defaults, timeline: true).edgeSpeed
            guard speed > 0 else { return false }
            let next = time.panned(by: distance * speed, duration: session.duration, minimumFrameStep: true)
            guard next != session.visibleRange else { return false }
            session.setTimelineViewport(next, restoring: pointerViewport?.range)
            updatePointerDrag(in: session, at: point)
            return clipDrag != nil || selectionDrag != nil
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard let session, let point = latestDragPoint, let drag = currentClipDrag(in: session),
              case .move = drag.action else { super.flagsChanged(with: event); return }
        lastDragModifiers = event.modifierFlags
        updatePointerDrag(in: session, at: point)
    }

    override func mouseUp(with event: NSEvent) {
        defer { cancelPointerDrag() }
        guard let session, session.timelineNavigationAvailable else { return }
        let point = convert(event.locationInWindow, from: nil)
        if movingSelectionFrom != nil, latestDragPoint == nil {
            seekAndSelectClip(at: point, layout: clipLayout(in: session), clicks: 1, extending: false, session: session)
            return
        }
        if selectionDrag != nil, latestDragPoint != nil {
            updatePointerDrag(in: session, at: point)
            return
        }
        guard let drag = currentClipDrag(in: session) else { return }
        let destination = dragDestination(for: drag, at: point, in: session)
        // Recompute the preview from the release point and latest modifiers before making any
        // document change. A drag can cross lanes or change snap behavior after its last redraw.
        let edit = drag.preview(at: point, in: destination?.layout ?? clipLayout(in: session),
                                movingAcrossTracks: destination?.track.id != nil && destination?.track.id != track.id,
                                targets: destination?.targets, bypassSnap: event.modifierFlags.contains(.option))?.edit
        switch (drag.action, edit) {
        case (.adjust(_, let original, _), .adjust(let adjustment, let adjusted)) where adjusted != original:
            _ = session.applyClipEdit(adjusted, replacing: original, on: track.id, action: adjustment.action)
        case (.move(let original, _, _, _), .move(let placed, _)):
            guard let destination else { return }
            _ = session.moveClip(to: placed.start, replacing: original, from: track.id, into: destination.track.id)
        case (.move, nil) where latestDragPoint == nil && destination?.track.id == track.id:
            seekAndSelectClip(at: drag.initialPoint, layout: drag.layout,
                              clicks: 1, extending: false, session: session)
        case (.crossfade(let draft), .crossfade(_, let frames)):
            session.openCrossfade(at: draft.join.frame, on: track.id, initialFrames: frames)
        case (.crossfade(let draft), nil) where latestDragPoint == nil:
            session.openCrossfade(at: draft.join.frame, on: track.id)
        default: break
        }
    }

    private func updatePointerDrag(in session: TimelineSession, at point: CGPoint) {
        if clipDrag != nil {
            guard let drag = currentClipDrag(in: session) else { cancelPointerDrag(); return }
            let destination = dragDestination(for: drag, at: point, in: session)
            let bypass = lastDragModifiers.contains(.option)
            if case .move = drag.action {
                let incoming = destination.flatMap { destination in
                    drag.preview(at: point, in: destination.layout, movingAcrossTracks: destination.track.id != track.id,
                                 targets: destination.targets, bypassSnap: bypass)
                        .map { (destination.track.id, $0) }
                }
                interaction?.movePlan = nil
                interaction?.blockedMove = nil
                if let incoming, case .move(let placed, _) = incoming.1.edit,
                   case .move(let original, _, _, _) = drag.action {
                    do {
                        interaction?.movePlan = try TimelineMovePlan(session.project, moving: original, to: placed.start,
                                                                    from: track.id, into: incoming.0)
                    } catch { interaction?.blockedMove = error.localizedDescription }
                }
                interaction?.clipPlacement = incoming
                previewClip?(incoming.flatMap { $0.0 == track.id ? $0.1 : nil })
            } else {
                previewClip?(drag.preview(at: point, in: clipLayout(in: session), bypassSnap: bypass))
            }
        } else if let selectionDrag {
            guard session.revision == selectionDrag.revision else { cancelPointerDrag(); return }
            let frame = clipLayout(in: session).frame(at: point.x)
            if let initial = movingSelectionFrom {
                let interval = selectionDrag.initial
                let delta = max(-interval.lowerBound, min(session.duration - interval.upperBound, frame - initial))
                session.selection = (interval.lowerBound + delta)..<(interval.upperBound + delta)
            } else {
                session.selection = min(selectionDrag.anchor, frame)..<max(selectionDrag.anchor, frame)
            }
        }
    }

    private func dragDestination(for drag: ClipDrag, at point: CGPoint, in session: TimelineSession)
        -> (track: TimelineTrack, layout: TimelineClipGeometry, targets: [TimelineClipSnap]?)? {
        guard case .move(let clip, _, _, _) = drag.action else { return nil }
        let destination: LaneResponder?
        if let interaction { destination = interaction.lane(at: convert(point, to: nil), from: self) }
        else { destination = self }
        guard let destination, let track = destination.editableTrack(in: session) else { return nil }
        // Keep the starting snap targets within the original lane. Crossing lanes replaces them
        // with targets from the destination.
        let targets = destination === self ? nil : session.clipSnapTargets(for: clip, on: track)
        return (track, destination.clipLayout(in: session), targets)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { updateFilePlacement(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { updateFilePlacement(sender) }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { clearFilePlacement() }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { updateFilePlacement(sender) == .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { clearFilePlacement() }
        guard let session, session.audioImportTrack(track.id) != nil else { return false }
        let urls = TimelineLaneInteraction.audioFiles(in: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        session.importFiles(urls, at: clipLayout(in: session).frame(at: point.x), into: track.id)
        return true
    }

    private func updateFilePlacement(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let session, session.audioImportTrack(track.id) != nil, sender.draggingSourceOperationMask.contains(.copy) else {
            clearFilePlacement()
            return []
        }
        let urls = TimelineLaneInteraction.audioFiles(in: sender.draggingPasteboard)
        guard let url = urls.first else { clearFilePlacement(); return [] }
        let point = convert(sender.draggingLocation, from: nil)
        let name = urls.count == 1 ? url.deletingPathExtension().lastPathComponent : "\(urls.count.formatted()) audio files"
        let placement = TimelineLaneInteraction.Placement(track: track.id, frame: clipLayout(in: session).frame(at: point.x), name: name)
        if interaction?.filePlacement != placement { interaction?.filePlacement = placement }
        return .copy
    }

    private func clearFilePlacement() {
        if interaction?.filePlacement?.track == track.id { interaction?.filePlacement = nil }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        actionMenu()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard session != nil else { return false }
        actionMenu().popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let session else { return [] }
        // Build VoiceOver actions from current command availability and use the same editor
        // operations as keyboard and menu entry points.
        let commands = [EditorCommand.readPosition, .readEditTarget] + EditorCommand.fineNudges
        var actions = commands.filter { session.canPerform($0) }.map { command in
            NSAccessibilityCustomAction(name: command.title) { [weak session] in session?.perform(command) ?? false }
        }
        if session.canPerform(.previewCut) {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.previewCut.title) { [weak session] in
                session?.perform(.previewCut) ?? false
            })
        }
        let trackID = track.id
        if session.canPerformTrackMenuCommand(.splitAtPlayhead, trackID: trackID) {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.splitAtPlayhead.title) { [weak session] in
                session?.performTrackMenuCommand(.splitAtPlayhead, trackID: trackID) ?? false
            })
        }
        if session.crossfadeTarget(at: session.currentPosition(), on: trackID) != nil {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.crossfadeAtCut.title) { [weak session] in
                guard let session else { return false }
                return session.openCrossfade(at: session.currentPosition(), on: trackID)
            })
        }
        if session.clipSettingsTarget(at: session.currentPosition(), on: trackID) != nil {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.clipSettings.title) { [weak session] in
                guard let session else { return false }
                return session.openClipSettings(at: session.currentPosition(), on: trackID)
            })
        }
        if session.clipAlignmentTarget(at: session.currentPosition(), on: trackID) != nil {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.alignClipStartToPlayhead.title) { [weak session] in
                guard let session else { return false }
                return session.alignClipStart(to: session.currentPosition(), on: trackID)
            })
        }
        if session.selectedClipForTrackMove(on: trackID) != nil {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.moveClipToTrack.title) { [weak self] in
                self?.openMoveClip() ?? false
            })
        }
        if session.audioImportTrack(trackID) != nil {
            actions.append(NSAccessibilityCustomAction(name: EditorCommand.importAudioIntoTrack.title) { [weak session] in
                session?.chooseAudioForTrack(trackID) ?? false
            })
        }
        return actions
    }

    private func actionMenu() -> NSMenu {
        let menu = NSMenu(title: "Track Actions")
        menu.autoenablesItems = false
        for (command, title) in [(EditorCommand.selectOnlyFocusedTrack, "Select Only This Track"),
                                 (.splitAtPlayhead, EditorCommand.splitAtPlayhead.title)] {
            let item = menu.addItem(withTitle: title, action: #selector(performTrackMenuCommand(_:)), keyEquivalent: "")
            item.target = self
            item.setAccessibilityIdentifier(command.contextMenuIdentifier)
            item.isEnabled = session?.canPerformTrackMenuCommand(command, trackID: track.id) == true
        }
        menu.addItem(.separator())
        let preview = menu.addItem(withTitle: EditorCommand.previewCut.title, action: #selector(previewCut), keyEquivalent: "")
        preview.representedObject = EditorCommand.previewCut.rawValue
        preview.target = self
        preview.isEnabled = session?.canPerform(.previewCut) == true
        // Time selections are distinct from the clicked track or clip.
        // Per-track actions above still validate against this lane.
        let selection = NSMenu(title: "Selection")
        selection.autoenablesItems = false
        for command: EditorCommand in [.selectionDetails, .setSelection, .selectAll, .selectionEnds, .goToTime,
                                       .compareEdit, .trim, .saveNamedRange, .moveSelectionCloseGap, .moveSelectionLeaveSilence,
                                       .allChannels, .editLeftChannel, .editRightChannel] {
            let item = selection.addItem(withTitle: command.title, action: #selector(performSelectionCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.rawValue
            item.isEnabled = session?.canPerform(command) == true
        }
        menu.addItem(withTitle: selection.title, action: nil, keyEquivalent: "").submenu = selection
        // The same submenu in a waveform or a track operates on the
        // current time brackets, independent of the clicked clip.
        let adjust = NSMenu(title: "Adjust Selection")
        adjust.autoenablesItems = false
        for command in EditorCommand.fineNudges {
            let item = adjust.addItem(withTitle: command.title, action: #selector(performSelectionCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.rawValue
            item.isEnabled = session?.canPerform(command) == true
        }
        let heading = menu.addItem(withTitle: adjust.title, action: nil, keyEquivalent: "")
        heading.submenu = adjust
        heading.isEnabled = adjust.items.contains(where: \.isEnabled)
        menu.addItem(.separator())
        let clip = menu.addItem(withTitle: EditorCommand.clipSettings.title, action: #selector(openClipSettings), keyEquivalent: "")
        clip.representedObject = EditorCommand.clipSettings.rawValue
        clip.target = self
        clip.isEnabled = session.map { $0.clipSettingsTarget(at: $0.currentPosition(), on: track.id) != nil } ?? false
        let align = menu.addItem(withTitle: EditorCommand.alignClipStartToPlayhead.title, action: #selector(alignClip), keyEquivalent: "")
        align.representedObject = EditorCommand.alignClipStartToPlayhead.rawValue
        align.target = self
        align.isEnabled = session.map { $0.clipAlignmentTarget(at: $0.currentPosition(), on: track.id) != nil } ?? false
        let move = menu.addItem(withTitle: EditorCommand.moveClipToTrack.title, action: #selector(moveClipToTrack), keyEquivalent: "")
        move.representedObject = EditorCommand.moveClipToTrack.rawValue
        move.target = self
        move.isEnabled = session?.selectedClipForTrackMove(on: track.id) != nil
        let importAudio = menu.addItem(withTitle: EditorCommand.importAudioIntoTrack.title, action: #selector(importIntoTrack), keyEquivalent: "")
        importAudio.representedObject = EditorCommand.importAudioIntoTrack.rawValue
        importAudio.target = self
        importAudio.isEnabled = session?.audioImportTrack(track.id) != nil
        let crossfade = menu.addItem(withTitle: EditorCommand.crossfadeAtCut.title, action: #selector(openCrossfade), keyEquivalent: "")
        crossfade.representedObject = EditorCommand.crossfadeAtCut.rawValue
        crossfade.target = self
        crossfade.isEnabled = session.map { $0.crossfadeTarget(at: $0.currentPosition(), on: track.id) != nil } ?? false
        SelectionAnalysisMenuItem.append(to: menu, document: session?.analysisDocument, track: track.id)
        HelpTags.apply(to: menu, defaults: session?.defaults ?? .standard)
        return menu
    }
    @objc private func performTrackMenuCommand(_ item: NSMenuItem) {
        guard let command = EditorCommand.contextMenuCommand(for: item) else { return }
        session?.performTrackMenuCommand(command, trackID: track.id)
    }
    @objc private func previewCut() { _ = session?.perform(.previewCut) }
    @objc private func performSelectionCommand(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let command = EditorCommand(rawValue: raw),
              let session, session.canPerform(command) else { return }
        session.perform(command)
    }
    @objc private func openClipSettings() {
        guard let session else { return }
        session.openClipSettings(at: session.currentPosition(), on: track.id)
    }
    @objc private func alignClip() {
        guard let session else { return }
        _ = session.alignClipStart(to: session.currentPosition(), on: track.id)
    }
    private func openMoveClip() -> Bool {
        guard let session, let (track, clip) = session.selectedClipForTrackMove(on: track.id) else { return false }
        session.trackDialog = .moveClipToTrack(source: track.id, clip: clip)
        return true
    }
    @objc private func moveClipToTrack() { _ = openMoveClip() }
    @objc private func importIntoTrack() { _ = session?.chooseAudioForTrack(track.id) }
    @objc private func openCrossfade() {
        guard let session else { return }
        session.openCrossfade(at: session.currentPosition(), on: track.id)
    }
}
