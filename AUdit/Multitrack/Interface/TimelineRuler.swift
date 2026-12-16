import AppKit
import SwiftUI

struct TimelineRuler: View {
    let session: TimelineSession
    let compact: Bool

    var body: some View {
        EditorTimeRuler(range: session.visibleRange, rate: session.rate, compact: compact)
            .overlay(alignment: .bottom) {
                GeometryReader { geometry in
                    let time = WaveformTimeScale(range: session.visibleRange, width: geometry.size.width)
                    if !session.visibleRange.isEmpty, (session.visibleRange.lowerBound...session.visibleRange.upperBound).contains(session.position) {
                        Image(systemName: "triangle.fill")
                            .font(.system(size: 8))
                            .rotationEffect(.degrees(180))
                            .foregroundStyle(.primary)
                            .position(x: min(max(4, time.x(at: session.position)), max(4, geometry.size.width - 4)), y: geometry.size.height - 5)
                    }
                }
                .accessibilityHidden(true).allowsHitTesting(false)
            }
            .overlay { TimelineRulerInput(session: session) }
            .background(Color(nsColor: .controlBackgroundColor))
            .helpTag("Click to move the playhead without changing the selection. Pinch to zoom or use a two-finger horizontal swipe to scroll.")
            .accessibilityActions {
                if session.canPerform(.goToTime) {
                    Button(EditorCommand.goToTime.title) { session.perform(.goToTime) }
                }
                if session.canPerform(.toggleTimelineRulerScrub) {
                    Button(EditorCommand.toggleTimelineRulerScrub.title) { session.perform(.toggleTimelineRulerScrub) }
                }
            }
    }
}

struct TimelineViewportBar: View {
    let session: TimelineSession
    @State private var origin: Range<Int>?

    var body: some View {
        let maximum = max(0, session.duration - session.visibleRange.count)
        Slider(value: Binding(get: { Double(session.visibleRange.lowerBound) }, set: { value in
            // Apply the same transport availability checks to accessibility seeking as to the
            // visual ruler.
            guard maximum > 0, session.canSeekTimelineRuler else { return }
            let start = value >= Double(maximum) ? maximum : max(0, Int(value.rounded()))
            session.setTimelineViewport(start..<(start + session.visibleRange.count), restoring: origin)
        }), in: 0...Double(max(1, maximum)), onEditingChanged: { editing in
            origin = editing ? session.visibleRange : nil
        }) {
            Text("Visible timeline position")
        }
        .labelsHidden()
        .controlSize(.small)
        .accessibilityValue(EditorTime.string(frame: session.visibleRange.lowerBound, rate: session.rate))
        .accessibilityIdentifier("timeline.viewportPosition")
        .helpTag("Move the visible range without moving the playhead or selection.")
        .disabled(maximum == 0 || !session.canSeekTimelineRuler)
        .contextMenu {
            ForEach([EditorCommand.scrollBackward, .scrollForward, .previousZoom], id: \.self) { command in
                Button(command.title) { session.perform(command) }
                    .disabled(!session.canPerform(command))
                    .accessibilityIdentifier(command.rawValue)
            }
        }
    }
}

class TimelineNavigationResponder: NSView {
    weak var session: TimelineSession?
    private let gestures = TimeViewportGestures()

    override func scrollWheel(with event: NSEvent) {
        guard let session, session.canSeekTimelineRuler,
              let update = gestures.scroll(event, range: session.visibleRange, duration: session.duration, width: bounds.width,
                                           reverse: PointerPolicy(defaults: session.defaults, timeline: true).reverseScroll) else {
            super.scrollWheel(with: event)
            return
        }
        session.setTimelineViewport(update.range, restoring: update.initial)
    }

    override func magnify(with event: NSEvent) {
        guard let session, session.canSeekTimelineRuler,
              let update = gestures.magnify(event, at: PointerPolicy(defaults: session.defaults, timeline: true).zoomX(
                pointer: convert(event.locationInWindow, from: nil).x, playhead: session.position, selection: session.selection,
                scale: WaveformTimeScale(range: session.visibleRange, width: bounds.width), alternate: event.modifierFlags.contains(.option)),
                                            range: session.visibleRange, duration: session.duration, width: bounds.width) else {
            super.magnify(with: event)
            return
        }
        session.setTimelineViewport(update.range, restoring: update.initial)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window) }
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowLostFocus(_:)), name: NSWindow.didResignKeyNotification, object: newWindow)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func windowLostFocus(_ notification: Notification) {
        gestures.reset()
        cancelNavigationGesture()
    }

    func cancelNavigationGesture() {}
}

private struct TimelineRulerInput: NSViewRepresentable {
    let session: TimelineSession

    func makeNSView(context: Context) -> TimelineRulerResponder {
        let view = TimelineRulerResponder()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: TimelineRulerResponder, context: Context) { view.session = session }
}

final class TimelineRulerResponder: TimelineNavigationResponder {
    private var tracing = false
    private var lastScrub: TimeInterval?
    private var startFrame = 0
    private var keyMonitor: Any?

    override func mouseDown(with event: NSEvent) {
        guard let session, session.canSeekTimelineRuler else { return }
        tracing = true
        lastScrub = nil
        startFrame = frame(at: event)
        session.seekTimelineRuler(startFrame)
    }

    override func mouseDragged(with event: NSEvent) {
        guard tracing, let session, session.canSeekTimelineRuler, session.editingAvailable, session.rulerScrubEnabled,
              session.timelineRulerScrubbing || !session.playing && session.status != "Preparing playback" else { return }
        let frame = frame(at: event)
        if lastScrub == nil {
            session.rulerScrubTracking = true
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === window, event.charactersIgnoringModifiers == "\u{1b}" else { return event }
                finishGesture(restoringPosition: true)
                return nil
            }
        }
        session.position = frame
        if let lastScrub, event.timestamp - lastScrub < 0.12 { return }
        lastScrub = event.timestamp
        session.scrubTimelineRuler(at: frame)
    }

    override func mouseUp(with event: NSEvent) {
        guard tracing, let session else { return }
        let scrubbed = lastScrub != nil
        finishGesture()
        if scrubbed { session.seekTimelineRuler(frame(at: event)) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { finishGesture(restoringPosition: true) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func cancelNavigationGesture() { finishGesture(restoringPosition: true) }

    private func finishGesture(restoringPosition: Bool = false) {
        guard tracing else { return }
        tracing = false
        let scrubbed = lastScrub != nil
        lastScrub = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        session?.stopTimelineRulerScrub()
        session?.rulerScrubTracking = false
        if restoringPosition, scrubbed { session?.seekTimelineRuler(startFrame, announce: false) }
    }

    private func frame(at event: NSEvent) -> Int {
        WaveformTimeScale(range: session?.visibleRange ?? 0..<0, width: bounds.width)
            .frame(at: convert(event.locationInWindow, from: nil).x)
    }
}
