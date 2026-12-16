import CoreGraphics
import Foundation

struct TimelineClipGeometry: Equatable {
    let size: CGSize
    let visible: Range<Int>
    let labelHeight: CGFloat

    private var scale: WaveformTimeScale { .init(range: visible, width: size.width) }
    var showsLabels: Bool { size.height >= labelHeight + 34 }
    var waveformTop: CGFloat { showsLabels ? labelHeight + 5 : 0 }

    func x(at frame: Int) -> CGFloat { scale.x(at: frame) }
    func frame(at x: CGFloat) -> Int { scale.frame(at: x) }
    func waveformRowHeight(channels: Int) -> CGFloat { (size.height - waveformTop) / CGFloat(channels) }
    func waveformMidpoint(channel: Int, channels: Int) -> CGFloat {
        waveformTop + (CGFloat(channel) + 0.5) * waveformRowHeight(channels: channels)
    }

    func delta(for distance: CGFloat) -> Int {
        let frames = (distance * CGFloat(visible.count) / max(1, size.width)).rounded()
        return Int(exactly: frames) ?? (frames < 0 ? Int.min : Int.max)
    }

    func box(for clip: TimelineRegion) -> CGRect? {
        let lower = max(visible.lowerBound, clip.start)
        let upper = min(visible.upperBound, clip.end)
        // Clip each box to the visible interval. Exclude empty intersections and lanes that have no
        // room for the drawing insets.
        guard size.width > 2, size.height > 6, lower < upper else { return nil }
        let left = x(at: lower)
        return CGRect(x: left, y: 3, width: max(1, x(at: upper) - left), height: size.height - 6)
    }

    func labelBox(for clip: TimelineRegion) -> CGRect? {
        guard showsLabels, let box = box(for: clip), box.width >= 34 else { return nil }
        return CGRect(x: box.minX + 1, y: box.minY + 1, width: box.width - 2, height: labelHeight)
    }

    /// A crossfade has two source rectangles but only one title row.
    /// Allocate the overlap once, with the frontmost clip taking precedence
    /// at a shared start. Suppress a label that cannot fit an ellipsis.
    func titleBoxes(for clips: [TimelineRegion]) -> [UUID: CGRect] {
        var right = size.width
        var result = [UUID: CGRect]()
        for clip in clips.sorted(by: { $0.start < $1.start }).reversed() {
            guard var box = labelBox(for: clip) else { continue }
            box.size.width = min(box.width, right - box.minX - 2)
            guard box.width >= 32 else { continue }
            right = box.minX
            result[clip.id] = box
        }
        return result
    }

    func crossfadeHandle(at frame: Int) -> CGRect? {
        guard showsLabels, frame > visible.lowerBound, frame < visible.upperBound else { return nil }
        return CGRect(x: x(at: frame) - 7, y: 4, width: 14, height: labelHeight)
    }

    /// At long zoom ranges the title may be narrower than a legible
    /// label. Give a selected clip a separate grip in the same top band.
    func moveGrip(for clip: TimelineRegion) -> CGRect? {
        guard showsLabels, let box = box(for: clip), box.width < 34, size.width > 28 else { return nil }
        return CGRect(x: max(1, min(size.width - 23, box.midX - 11)), y: 4, width: 22, height: labelHeight)
    }

    func handleCenter(_ adjustment: TimelineClipAdjustment, for clip: TimelineRegion) -> CGPoint? {
        let frame = adjustment.frame(in: clip)
        guard let box = box(for: clip), size.width >= 28, box.height >= 32,
              frame >= visible.lowerBound, frame <= visible.upperBound else { return nil }
        let edge = x(at: frame)
        let center = min(size.width - 5, max(5, edge))
        if adjustment.trims {
            // Keep trim handles just inside their clip edges at the bottom. Fade handles use a
            // different vertical band even when they refer to the same frame.
            if box.width < 24 {
                let middle = min(size.width - 12, max(12, box.midX))
                return CGPoint(x: middle + (adjustment == .trimStart ? -7 : 7), y: box.maxY - 6)
            }
            let inset = adjustment == .trimStart ? min(box.maxX - 3, center + 2) : max(box.minX + 3, center - 2)
            return CGPoint(x: inset, y: box.maxY - 6)
        }
        let y = min(box.maxY - 20, max(box.minY + 8, waveformTop + 3))
        // Separate handles when fade in and fade out meet at the same frame.
        let fadeIn = x(at: TimelineClipAdjustment.fadeIn.frame(in: clip))
        let fadeOut = x(at: TimelineClipAdjustment.fadeOut.frame(in: clip))
        let fadesMeet = abs(fadeIn - fadeOut) < 14
        let offset: CGFloat = fadesMeet ? (adjustment == .fadeIn ? -3 : 5) : 0
        return CGPoint(x: center, y: y + offset)
    }

    func handleArea(_ adjustment: TimelineClipAdjustment, for clip: TimelineRegion) -> CGRect? {
        guard let point = handleCenter(adjustment, for: clip) else { return nil }
        return CGRect(x: point.x - 9, y: point.y - 8, width: 18, height: 16)
    }

    func selectionHandleAreas(_ selection: Range<Int>, trackChannel: StereoEditTarget = .both) -> [CGRect] {
        guard !selection.isEmpty else { return [] }
        return [selection.lowerBound, selection.upperBound].compactMap {
            selectionHandleArea(at: $0, trackChannel: trackChannel)
        }
    }

    func selectionHandle(at point: CGPoint, in selection: Range<Int>, trackChannel: StereoEditTarget = .both) -> Bool? {
        let start = selectionHandleArea(at: selection.lowerBound, trackChannel: trackChannel)
        let finish = selectionHandleArea(at: selection.upperBound, trackChannel: trackChannel)
        let hitsStart = start?.contains(point) == true
        let hitsFinish = finish?.contains(point) == true
        // Zoomed-out selection handles can share a hit area. Resolve the overlap by distance to the
        // displayed endpoint.
        if hitsStart && hitsFinish { return abs(point.x - x(at: selection.lowerBound)) <= abs(point.x - x(at: selection.upperBound)) }
        return hitsStart ? true : hitsFinish ? false : nil
    }

    private func selectionHandleArea(at frame: Int, trackChannel: StereoEditTarget) -> CGRect? {
        guard frame >= visible.lowerBound, frame <= visible.upperBound, size.height > 28 else { return nil }
        let y = switch trackChannel {
        case .both: size.height / 2
        case .left: waveformMidpoint(channel: 0, channels: 2)
        case .right: waveformMidpoint(channel: 1, channels: 2)
        }
        return CGRect(x: x(at: frame) - 8, y: y - 10, width: 16, height: 20)
            .intersection(CGRect(origin: .zero, size: size))
    }

    func adjustment(at point: CGPoint, for clip: TimelineRegion) -> TimelineClipAdjustment? {
        var closest: TimelineClipAdjustment?
        var squaredDistance = CGFloat.infinity
        for adjustment in TimelineClipAdjustment.allCases {
            guard let rect = handleArea(adjustment, for: clip), rect.contains(point) else { continue }
            let dx = point.x - rect.midX, dy = point.y - rect.midY
            let distance = dx * dx + dy * dy
            if distance < squaredDistance {
                closest = adjustment
                squaredDistance = distance
            }
        }
        return closest
    }
}

struct TimelineClipDragPreview: Equatable {
    enum Edit: Equatable {
        case adjust(TimelineClipAdjustment, TimelineRegion)
        case move(TimelineRegion, TimelineClipSnap?)
        case crossfade(TimelineCutJoin, frames: Int)
    }

    let edit: Edit
    let revision: UUID
    let layout: TimelineClipGeometry

    var clip: TimelineRegion? {
        switch edit {
        case .adjust(_, let clip), .move(let clip, _): clip
        case .crossfade: nil
        }
    }
}
