import AppKit

struct TimeViewportUpdate {
    let range: Range<Int>
    let initial: Range<Int>
    fileprivate let id: UUID
    var anchor: Int?
}

@MainActor final class TimeViewportGestures {
    private struct Scroll {
        let id = UUID()
        let initial: Range<Int>
        var last: Range<Int>
        var horizontal: Bool?
        var remainder: CGFloat = 0
    }

    private struct Magnification {
        let id = UUID()
        let initial: WaveformTimeScale
        let anchor: CGFloat
        var last: Range<Int>
        var factor: CGFloat = 1
    }

    private var scrolling: Scroll?
    private var magnifying: Magnification?

    func reset() {
        scrolling = nil
        magnifying = nil
    }

    func scroll(_ event: NSEvent, range: Range<Int>, duration: Int, width: CGFloat, reverse: Bool = false) -> TimeViewportUpdate? {
        let pointsPerUnit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        return pan(horizontal: event.scrollingDeltaX * pointsPerUnit * (reverse ? -1 : 1), vertical: event.scrollingDeltaY * pointsPerUnit,
                   phase: event.phase, momentum: event.momentumPhase, range: range, duration: duration, width: width)
    }

    func pan(horizontal: CGFloat, vertical: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase = [],
             range: Range<Int>, duration: Int, width: CGFloat) -> TimeViewportUpdate? {
        guard width.isFinite, width > 0, !range.isEmpty, horizontal.isFinite, vertical.isFinite else { return nil }
        magnifying = nil
        let discrete = phase.isEmpty && momentum.isEmpty
        if discrete || phase.contains(.began) || phase.contains(.mayBegin) || scrolling?.last != range {
            scrolling = Scroll(initial: range, last: range)
        }
        defer {
            if discrete || phase.contains(.cancelled) || momentum.contains(.ended) || momentum.contains(.cancelled) {
                scrolling = nil
            }
        }
        guard var scroll = scrolling else { return nil }
        if scroll.horizontal == nil, horizontal != 0 || vertical != 0 {
            scroll.horizontal = abs(horizontal) > abs(vertical)
        }
        scrolling = scroll
        // Lock the axis for a scroll gesture so sideways navigation does not take over a
        // vertical interaction mid-gesture.
        guard scroll.horizontal == true else { return nil }
        guard horizontal != 0 else { return TimeViewportUpdate(range: range, initial: scroll.initial, id: scroll.id) }

        let frames = WaveformTimeScale(range: range, width: width).frames(for: -horizontal) + scroll.remainder
        let proposed = WaveformTimeScale.panning(range, byFrames: frames, duration: duration)
        // Carry sub-frame movement into the next event. Stop accumulating it at a clipped
        // boundary so direction changes do not have to undo old outward motion.
        let remainder = frames - CGFloat(proposed.lowerBound - range.lowerBound)
        scroll.remainder = abs(remainder) <= 0.5 ? remainder : 0
        scroll.last = proposed
        scrolling = scroll
        return TimeViewportUpdate(range: proposed, initial: scroll.initial, id: scroll.id)
    }

    func magnify(_ event: NSEvent, at x: CGFloat, range: Range<Int>, duration: Int, width: CGFloat) -> TimeViewportUpdate? {
        magnify(by: event.magnification, phase: event.phase, at: x, range: range, duration: duration, width: width)
    }

    func magnify(by amount: CGFloat, phase: NSEvent.Phase, at x: CGFloat, range: Range<Int>, duration: Int,
                 width: CGFloat) -> TimeViewportUpdate? {
        guard width.isFinite, width > 0, x.isFinite, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= duration,
              amount.isFinite else { return nil }
        scrolling = nil
        let scale = WaveformTimeScale(range: range, width: width)
        if phase.isEmpty || phase.contains(.began) || magnifying?.last != range {
            magnifying = Magnification(initial: scale, anchor: x, last: range)
        }
        guard var pinch = magnifying else { return nil }
        // Apply the cumulative magnification to the starting range and cursor anchor. This
        // avoids compounding frame rounding after each event.
        let initialLength = CGFloat(pinch.initial.range.count)
        pinch.factor = min(initialLength, max(initialLength / CGFloat(duration), pinch.factor + amount))
        pinch.last = pinch.initial.zoomed(to: initialLength / pinch.factor, around: pinch.anchor, duration: duration)
        magnifying = phase.isEmpty || phase.contains(.ended) || phase.contains(.cancelled) ? nil : pinch
        return TimeViewportUpdate(range: pinch.last, initial: pinch.initial.range, id: pinch.id,
                                  anchor: pinch.initial.frame(at: pinch.anchor))
    }

    static func edgeScrollDistance(at x: CGFloat, width: CGFloat) -> CGFloat {
        guard x.isFinite, width.isFinite, width > 0 else { return 0 }
        let margin = min(24, width / 4)
        guard margin > 0 else { return 0 }
        let pressure = min(1, max(-1, (max(0, x - width + margin) - max(0, margin - x)) / margin))
        return pressure * (2 + 30 * abs(pressure))
    }
}

@MainActor final class TimeViewportEdgeScroll {
    private var timer: Timer?
    private var distance: CGFloat = 0

    func update(at x: CGFloat, width: CGFloat, tick: @escaping @MainActor (CGFloat) -> Bool) {
        distance = TimeViewportGestures.edgeScrollDistance(at: x, width: width)
        guard distance != 0 else { stop(); return }
        // The existing timer reads the latest distance on each tick. Keep a single timer
        // even as a drag changes its edge speed.
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                if !tick(self.distance) { self.stop() }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

extension WaveformTimeScale {
    fileprivate func frames(for distance: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0, distance.isFinite else { return 0 }
        return distance / width * CGFloat(range.count)
    }

    func panned(by distance: CGFloat, duration: Int, minimumFrameStep: Bool = false) -> Range<Int> {
        let frames = frames(for: distance)
        let step = minimumFrameStep && frames != 0 && abs(frames) < 1 ? (frames < 0 ? -1 : 1) : frames
        return Self.panning(range, byFrames: step, duration: duration)
    }

    fileprivate static func panning(_ range: Range<Int>, byFrames frames: CGFloat, duration: Int) -> Range<Int> {
        guard range.lowerBound >= 0, range.upperBound <= duration else { return range }
        let movement = rounded(frames, minimum: -range.lowerBound, maximum: duration - range.upperBound)
        return (range.lowerBound + movement)..<(range.upperBound + movement)
    }

    fileprivate func zoomed(to length: CGFloat, around x: CGFloat, duration: Int) -> Range<Int> {
        let count = Self.rounded(length, minimum: 1, maximum: duration)
        guard count != range.count else { return range }
        let fraction = max(0, min(1, x / width))
        let offset = Self.rounded(fraction * CGFloat(count), minimum: 0, maximum: count)
        let start = max(0, min(duration - count, frame(at: x) - offset))
        return start..<(start + count)
    }

    private static func rounded(_ value: CGFloat, minimum: Int, maximum: Int) -> Int {
        let rounded = value.rounded()
        if rounded <= CGFloat(minimum) { return minimum }
        if rounded >= CGFloat(maximum) { return maximum }
        return Int(exactly: rounded) ?? 0
    }
}

@MainActor struct WaveformViewportSnapshot {
    let range: Range<Int>
    let previousZoom: Range<Int>?
    let view: WaveformZoom
    let previousView: WaveformZoom?
    let holdsViewport: Bool

    init(_ session: EditorSession) {
        range = session.visibleRange
        previousZoom = session.navigation.previousZoom
        previousView = session.navigation.previousView
        view = WaveformZoom(session)
        holdsViewport = session.navigation.isHoldingViewport
    }

    func finish(in session: EditorSession) {
        if session.visibleRange == range { restore(in: session) }
        else { session.navigation.recordView(view) }
    }

    func restore(in session: EditorSession) {
        session.setVisibleRange(range)
        session.navigation.previousZoom = previousZoom
        session.navigation.previousView = previousView
        session.navigation.zoomAnchor = view.anchor
        session.navigation.isHoldingViewport = holdsViewport
    }
}

extension EditorSession {
    func applyViewportGesture(_ update: TimeViewportUpdate) {
        guard update.range != visibleRange else { return }
        // Capture the previous zoom and viewport hold once per gesture. Returning to the
        // original range also restores that metadata.
        if navigation.viewportGesture?.id != update.id {
            navigation.viewportGesture = (update.id, WaveformViewportSnapshot(self))
        }
        setViewportByUser(update.range)
        if visibleRange == update.initial, let gesture = navigation.viewportGesture {
            gesture.snapshot.restore(in: self)
        } else if let gesture = navigation.viewportGesture {
            navigation.recordView(gesture.snapshot.view)
            navigation.zoomAnchor = update.anchor
        }
    }
}
