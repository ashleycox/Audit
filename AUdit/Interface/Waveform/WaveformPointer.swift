import AppKit
import SwiftUI

struct WaveformTimeScale {
    let range: Range<Int>
    let width: CGFloat

    func x(at frame: Int) -> CGFloat {
        (CGFloat(frame) - CGFloat(range.lowerBound)) * width / CGFloat(max(1, range.count))
    }

    func frame(at x: CGFloat) -> Int {
        let fraction = max(0, min(1, x / max(1, width)))
        let offset = (fraction * Double(range.count)).rounded()
        return offset >= Double(range.count) ? range.upperBound : range.lowerBound + Int(offset)
    }
}

struct WaveformPointer: NSViewRepresentable {
    let session: EditorSession
    var overview = false
    var signals: [WaveformPeaks.Signal]?
    var markerLaneHeight: CGFloat = 0
    var markerLabels: [WaveformMarkerLane.Label] = []
    @AppStorage("spokenPrecision") private var precision = 3
    @AppStorage("waveActivityDB") private var activityDB = -60
    @AppStorage("spokenTimeUnits") private var spokenTimeUnits = "seconds"
    @AppStorage(HelpTags.preference) private var helpTagsEnabled = true
    private var display = EditorDisplay()
    private var rulers = RulerDisplay()

    func makeNSView(context: Context) -> WaveformInput {
        let view = WaveformInput(frame: .zero)
        view.overview = overview
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.focusRingType = .exterior
        return view
    }
    func updateNSView(_ view: WaveformInput, context: Context) {
        view.session = session
        view.overview = overview
        view.focusInset = display.focusInset
        view.boundaryHitWidth = display.enlarged ? 9 : 5
        view.rulerHeight = rulers.rows * display.textSize.rulerHeight
        view.markerLaneHeight = markerLaneHeight
        view.markerLabels = markerLabels
        if helpTagsEnabled {
            if overview { view.toolTip = "Click to seek. Drag the visible range to pan or drag an edge to zoom." }
            else if session.navigation.isPreviewRangeToolActive { view.toolTip = "Drag to mark a preview range. Click to seek." }
            else { view.toolTip = "Click to seek. Drag to select audio. Scroll sideways to pan or pinch to zoom." }
        } else { view.toolTip = nil }
        view.setAccessibilityIdentifier(overview ? "fullFileOverview" : "waveformEditor")
        view.setAccessibilityLabel(overview ? "Full-file overview" : "Waveform editor")
        view.waveformAccessibility.update(view, session: session, overview: overview, units: spokenTimeUnits, signals: signals, precision: precision, activityDB: activityDB)
    }
}

final class WaveformInput: NSView, EditorKeyTarget, NSMenuItemValidation {
    let heldShortcutKeys = HeldShortcutKeys()
    let waveformAccessibility = WaveformAccessibility()
    weak var session: EditorSession?
    var shortcuts: ShortcutStore = .shared
    var overview = false
    var focusInset: CGFloat = 3 {
        didSet { if oldValue != focusInset { noteFocusRingMaskChanged() } }
    }
    var boundaryHitWidth: CGFloat = 5
    var rulerHeight: CGFloat = 0
    var markerLaneHeight: CGFloat = 0
    var markerLabels: [WaveformMarkerLane.Label] = []
    private var anchor = 0
    private var downX: CGFloat = 0
    private var dragged = false
    private var primaryContextClick = false
    private var primaryPressCancelled = false
    private var contextFrame = 0
    private var secondaryAnchor: CGFloat?
    private var secondaryEnd: CGFloat?
    private var secondaryRevision: UInt64?
    private var pointerTracking: NSTrackingArea?
    private var markerPress: Int?
    private var scrub: ScrubGesture?
    private var scrubAudio: AudioTransport?
    private var scrubOrigin = 0
    private var scrubRevision: UInt64?
    private var viewportDrag: ViewportDrag?
    private var rangeDrag: RangeDrag?
    private let viewportGestures = TimeViewportGestures()
    private let edgeScroll = TimeViewportEdgeScroll()
    private enum Edge { case start, finish, move }
    private enum ViewportPart { case body, start, finish }
    private struct ViewportDrag {
        let part: ViewportPart
        let viewport: WaveformViewportSnapshot
        let revision: UInt64
    }
    private struct RangeDrag {
        enum Target { case selection(Edge?), preview }
        let target: Target
        let anchor: Int
        let revision: UInt64
        let selection: Range<Int>
        let previousSelection: Range<Int>?
        let viewport: WaveformViewportSnapshot
        var x: CGFloat
        var bypass = false
        var panned = false
    }

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: focusInset, dy: focusInset) }
    override func drawFocusRingMask() { focusRingMaskBounds.fill() }

    override func layout() {
        super.layout()
        waveformAccessibility.resize(to: bounds)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            _ = cancelPointerDrag()
            viewportGestures.reset()
        }
        if !overview, let window, window.firstResponder === window { window.makeFirstResponder(self) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area); pointerTracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !overview { session?.navigation.pointerFrame = frame(at: point.x) }
        updateCursor(at: point)
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    override func scrollWheel(with event: NSEvent) {
        guard !overview, rangeDrag == nil, secondaryAnchor == nil, let session, !session.isBusy,
              let update = viewportGestures.scroll(event, range: session.visibleRange, duration: session.clip.frameCount,
                                                   width: bounds.width, reverse: PointerPolicy(defaults: session.defaults).reverseScroll
                                                   && !event.modifierFlags.contains(.option)) else {
            super.scrollWheel(with: event)
            return
        }
        session.applyViewportGesture(update)
    }

    override func magnify(with event: NSEvent) {
        guard !overview, rangeDrag == nil, secondaryAnchor == nil, let session, !session.isBusy,
              let update = viewportGestures.magnify(event, at: zoomAnchor(event, in: session), range: session.visibleRange,
                                                    duration: session.clip.frameCount, width: bounds.width) else {
            super.magnify(with: event)
            return
        }
        session.applyViewportGesture(update)
    }

    private func zoomAnchor(_ event: NSEvent, in session: EditorSession) -> CGFloat {
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        return PointerPolicy(defaults: session.defaults).zoomX(pointer: location(event), playhead: session.position,
            selection: session.selection, scale: scale, alternate: event.modifierFlags.contains(.option))
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}", cancelPointerDrag() { return }
        guard let command = shortcuts.command(for: event), let session else { super.keyDown(with: event); return }
        guard !event.isARepeat || command.allowsRepeat else { return }
        if command == .playFromPointer, let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            session.navigation.pointerFrame = frame(at: point.x)
        }
        session.perform(command, inputEvent: event)
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        heldShortcutKeys.cancel()
        session?.pausedWinding.lostFocus()
        session?.speech.cancelSeek()
        _ = cancelPointerDrag()
        viewportGestures.reset()
        return true
    }

    override func keyUp(with event: NSEvent) {
        if session?.pausedWinding.release(event) != true { super.keyUp(with: event) }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let session else { return false }
        contextFrame = session.position
        actionMenu().popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let commands: [EditorCommand] = overview ? [.scrollBackward, .scrollForward, .zoomIn, .zoomOut, .zoomAll, .previousZoom, .goToTime] :
            [.playPause, .markStart, .markFinish, .playSelection, .previewCut, .measureCut, .compareEdit, .togglePreviewRangeTool,
                                         .markPreviewStart, .markPreviewFinish, .playPointerRange, .zoomPointerRange,
                                         .readPosition, .readLength, .readChannels, .addCue,
                                         .browseWaveformMarkers, .cycleWaveformMark, .selectBetweenMarkers, .previousMarker, .nextMarker,
                                         .renameLastMarker, .auditionAroundMarker] + EditorCommand.fineNudges + EditorCommand.snapBrackets
        guard let session else { return [] }
        return commands.filter(session.canPerform).map { command in
            NSAccessibilityCustomAction(name: command.title) { [weak session] in
                guard let session, session.canPerform(command) else { return false }
                session.perform(command)
                return true
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let session else { return }
        window?.makeFirstResponder(self)
        _ = cancelPointerDrag()
        viewportGestures.reset()
        primaryPressCancelled = false
        let point = convert(event.locationInWindow, from: nil)
        let x = point.x
        primaryContextClick = event.modifierFlags.contains(.control)
        if primaryContextClick {
            contextFrame = frame(at: x)
            NSMenu.popUpContextMenu(actionMenu(), with: event, for: self)
            return
        }
        downX = x; dragged = false
        markerPress = nil
        anchor = frame(at: x)
        if overview {
            if let part = viewportPart(at: x, session: session) {
                viewportDrag = ViewportDrag(part: part, viewport: WaveformViewportSnapshot(session), revision: session.waveformRevision)
            }
            return
        }
        guard session.canPerform(.setPreviewRange) else { return }
        if bounds.maxY - point.y < rulerHeight {
            let gesture = ScrubGesture(session.defaults, temporary: event.modifierFlags.contains(.command))
            if gesture.mode != .standard {
                scrubOrigin = session.position
                scrubRevision = session.waveformRevision
                scrub = gesture
                if gesture.mode == .continuous {
                    _ = scrub?.plan(at: anchor, time: event.timestamp, rate: session.clip.sampleRate, duration: session.clip.frameCount)
                }
                return
            }
        }
        markerPress = marker(at: point, session: session)
        if markerPress != nil { return }
        let classic = session.defaults.bool(forKey: "classicMouse")
        let preview = session.navigation.isPreviewRangeToolActive
        let alternate = event.modifierFlags.contains(.option)
        var edge = classic ? nil : selectionEdge(at: x, session: session)
        if !classic, edge == nil, session.selection.contains(anchor), !alternate {
            switch PointerPolicy(defaults: session.defaults).selectedDrag {
            case .select: break
            case .extend: edge = anchor - session.selection.lowerBound <= session.selection.upperBound - anchor ? .start : .finish
            case .move: edge = .move
            }
        }
        rangeDrag = RangeDrag(target: preview ? .preview : .selection(edge),
                              anchor: anchor, revision: session.waveformRevision, selection: session.selection,
                              previousSelection: session.navigation.previousSelection, viewport: WaveformViewportSnapshot(session), x: x)
        // Classic mouse mode sets the selection start immediately. The preview range tool
        // always uses its own gesture behavior.
        if classic && !preview {
            setStart(anchor, in: session, bypass: alternate)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        // A gesture must move far enough to count as a drag. Context clicks and cancelled
        // presses never enter the primary drag path.
        guard let session, !primaryContextClick, !primaryPressCancelled else { return }
        let x = location(event)
        let policy = PointerPolicy(defaults: session.defaults)
        guard dragged || abs(x - downX) >= policy.dragThreshold else { return }
        dragged = true
        let frame = frame(at: x)
        if overview {
            if let drag = viewportDrag {
                guard drag.revision == session.waveformRevision, !session.isBusy else { return }
                let delta = frame - anchor
                let initial = drag.viewport.range
                let range: Range<Int>
                switch drag.part {
                case .body:
                    let offset = min(session.clip.frameCount - initial.upperBound, max(-initial.lowerBound, delta))
                    range = (initial.lowerBound + offset)..<(initial.upperBound + offset)
                    NSCursor.closedHand.set()
                case .start:
                    let offset = min(initial.count - 1, max(-initial.lowerBound, delta))
                    let start = initial.lowerBound + offset
                    range = start..<initial.upperBound
                case .finish:
                    let offset = min(session.clip.frameCount - initial.upperBound, max(1 - initial.count, delta))
                    let finish = initial.upperBound + offset
                    range = initial.lowerBound..<finish
                }
                session.setViewportByUser(range)
            } else if !session.isBusy { session.seek(to: frame, input: .dragging) }
            return
        }
        if scrub != nil {
            updateScrub(session, frame: frame, time: event.timestamp)
            return
        }
        rangeDrag?.bypass = event.modifierFlags.contains(.option)
        guard updateRangeDrag(at: x, in: session) else { return }
        guard policy.edgeSpeed > 0 else { edgeScroll.stop(); return }
        edgeScroll.update(at: x, width: bounds.width) { [weak self] distance in
            self?.scrollRangeDrag(by: distance * policy.edgeSpeed) == true
        }
    }

    // The drag owns the waveform revision at mouse-down. If another edit replaces that
    // source, discard the gesture before it can change selection boundaries.
    @discardableResult private func updateRangeDrag(at x: CGFloat, in session: EditorSession, snappingToZero: Bool = true) -> Bool {
        guard let drag = rangeDrag, drag.revision == session.waveformRevision, !session.isBusy else { return false }
        rangeDrag?.x = x
        let frame = frame(at: x)
        // While marking a preview, update the preview overlay only. Selection handles below
        // can change the actual audio range.
        guard case .selection(let edge) = drag.target else {
            session.navigation.previewDragRange = min(drag.anchor, frame)..<max(drag.anchor, frame)
            return true
        }
        session.navigation.isDraggingSelection = true
        func target(_ value: Int) -> EditSnap.Match? {
            snappedFrame(value, in: session, snappingToZero: snappingToZero, bypass: drag.bypass)
        }
        let first = drag.selection.lowerBound, last = drag.selection.upperBound
        var snap: EditSnap.Match?
        switch edge {
        case .move:
            // A rigid selection move may snap either end but never change
            // its duration or slide the opposite end out of the document.
            let limit = session.clip.frameCount - last
            var delta = min(limit, max(-first, frame - drag.anchor))
            var distance = Int.max
            for value in [first + delta, last + delta] {
                guard let candidate = target(value) else { continue }
                let offset = candidate.frame - value
                guard offset >= -(first + delta), offset <= limit - delta,
                      (candidate.priority, abs(offset)) < (snap?.priority ?? Int.max, abs(distance)) else { continue }
                snap = candidate
                distance = offset
            }
            if snap != nil { delta += distance }
            session.select((first + delta)..<(last + delta))
        case .start:
            snap = target(frame)
            if let match = snap, match.frame > last { snap = nil }
            session.select(min(last, snap?.frame ?? frame)..<last)
        case .finish:
            snap = target(frame)
            if let match = snap, match.frame < first { snap = nil }
            session.select(first..<max(first, snap?.frame ?? frame))
        case nil:
            snap = target(frame)
            let start = target(drag.anchor)?.frame ?? drag.anchor
            let finish = snap?.frame ?? frame
            session.select(min(start, finish)..<max(start, finish))
        }
        session.navigation.snappedSelectionMarker = snap?.frame
        session.navigation.snapLabel = snap?.label
        return true
    }

    func scrollRangeDrag(by distance: CGFloat) -> Bool {
        // Edge scrolling belongs to an active selection drag. Advance the viewport and
        // update the range using the newly visible frames.
        guard dragged, let session, let drag = rangeDrag, drag.revision == session.waveformRevision,
              !session.isBusy else { return false }
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let range = scale.panned(by: distance, duration: session.clip.frameCount, minimumFrameStep: true)
        guard range != session.visibleRange else { return false }
        session.setViewportByUser(range)
        // During edge scroll, update with the pointer at its recorded position and defer
        // zero-crossing search until a normal pointer update or release.
        rangeDrag?.panned = true
        return updateRangeDrag(at: drag.x, in: session, snappingToZero: false)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            markerPress = nil
            viewportDrag = nil
            finishRangeDrag(cancelled: false)
            updateCursor(at: convert(event.locationInWindow, from: nil))
        }
        if primaryContextClick { primaryContextClick = false; return }
        guard let session, !primaryPressCancelled else { return }
        if overview {
            if !dragged, !session.isBusy { session.seek(to: anchor) }
            else if let drag = viewportDrag {
                if drag.revision == session.waveformRevision { drag.viewport.finish(in: session) }
            } else { session.speech.finishSeek(.dragging) }
            return
        }
        if scrub != nil {
            let current = scrubRevision == session.waveformRevision
            stopScrub()
            if current && !session.isBusy { session.seek(to: frame(at: location(event))) }
            return
        }
        guard !session.isBusy else { finishRangeDrag(cancelled: true); return }
        rangeDrag?.bypass = event.modifierFlags.contains(.option)
        if !dragged, let markerPress {
            if event.clickCount > 1 { session.editMarker(at: markerPress) }
            else { session.goToMarker(at: markerPress) }
        } else if dragged, updateRangeDrag(at: location(event), in: session) {
            if let range = session.navigation.previewDragRange, !range.isEmpty { session.setPreviewRange(range) }
        } else if !dragged, let drag = rangeDrag, drag.revision == session.waveformRevision {
            if case .preview = drag.target { session.seek(to: anchor) }
            else if !session.defaults.bool(forKey: "classicMouse") { session.seek(to: anchor) }
        }
    }

    // Clean up temporary overlays on every exit. Restore the original selection and viewport
    // only when cancellation still refers to the same source.
    private func finishRangeDrag(cancelled: Bool) {
        edgeScroll.stop()
        let drag = rangeDrag
        rangeDrag = nil
        guard let session, let drag else { return }
        session.navigation.previewDragRange = nil
        session.navigation.snappedSelectionMarker = nil
        session.navigation.snapLabel = nil
        session.navigation.isDraggingSelection = false
        guard drag.revision == session.waveformRevision else { return }
        if cancelled {
            if case .selection = drag.target {
                session.select(drag.selection)
                session.navigation.previousSelection = drag.previousSelection
            }
            if drag.panned { drag.viewport.restore(in: session) }
        } else {
            if case .selection = drag.target {
                session.navigation.previousSelection = session.selection == drag.selection ? drag.previousSelection : drag.selection
            }
            if drag.panned { drag.viewport.finish(in: session) }
        }
    }

    private func updateScrub(_ session: EditorSession, frame: Int, time: TimeInterval) {
        guard !session.isBusy, scrubRevision == session.waveformRevision else { stopScrub(); return }
        let rate = session.clip.sampleRate
        if scrubAudio == nil {
            session.halt()
            scrubAudio = AudioTransport(defaults: session.defaults)
        }
        session.seek(to: frame, input: .dragging)
        guard let plan = scrub?.plan(at: frame, time: time, rate: rate, duration: session.clip.frameCount),
              let audio = scrubAudio else { return }
        if audio.adjustScrub(plan, tolerance: Int(rate * 0.12)) { return }
        do {
            audio.prepareScrub(plan)
            try audio.start(session.clip, at: plan.start, rate: plan.speed, until: plan.finish, selectedChannels: session.playbackChannelScope)
        } catch {
            stopScrub()
            session.present(error)
        }
    }

    private func stopScrub() {
        scrubAudio?.stop()
        scrubAudio = nil
        scrub = nil
        scrubRevision = nil
        session?.speech.finishSeek(.dragging)
    }

    private func cancelPointerDrag() -> Bool {
        if scrub != nil {
            let current = scrubRevision == session?.waveformRevision
            stopScrub()
            if current { session?.seek(to: scrubOrigin) }
            primaryPressCancelled = true
            return true
        }
        let hadDrag = rangeDrag != nil || viewportDrag != nil || secondaryAnchor != nil
        if let drag = viewportDrag, let session, drag.revision == session.waveformRevision {
            drag.viewport.restore(in: session)
        }
        viewportDrag = nil
        finishRangeDrag(cancelled: true)
        if secondaryAnchor != nil { clearSecondaryDrag() }
        if hadDrag { primaryPressCancelled = true }
        return hadDrag
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let session else { return }
        window?.makeFirstResponder(self)
        _ = cancelPointerDrag()
        viewportGestures.reset()
        contextFrame = frame(at: location(event))
        if session.defaults.bool(forKey: "classicMouse") && !event.modifierFlags.contains(.control) {
            setFinish(contextFrame, in: session, bypass: event.modifierFlags.contains(.option))
        } else {
            secondaryAnchor = location(event)
            secondaryRevision = session.waveformRevision
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard let secondaryAnchor, let session, session.canPerform(.setPreviewRange),
              secondaryRevision == session.waveformRevision else { return }
        let x = location(event)
        guard secondaryEnd != nil || abs(x - secondaryAnchor) >= PointerPolicy(defaults: session.defaults).dragThreshold else { return }
        secondaryEnd = x
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let start = secondaryAnchor, let end = secondaryEnd else { return }
        let rect = NSRect(x: min(start, end), y: bounds.minY, width: abs(end - start), height: bounds.height).intersection(bounds)
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.26).setFill()
        rect.fill()
        NSColor.keyboardFocusIndicatorColor.setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    override func rightMouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        menuAfterSecondaryClick(at: point.x)?.popUp(positioning: nil, at: point, in: self)
    }

    func menuAfterSecondaryClick(at x: CGFloat) -> NSMenu? {
        guard secondaryAnchor != nil else { return nil }
        let end = frame(at: x)
        // A secondary gesture can either open the ordinary context menu or supply a
        // temporary playback range. An edit during the gesture invalidates that range.
        let isRange = secondaryEnd != nil && end != contextFrame && secondaryRevision == session?.waveformRevision
        clearSecondaryDrag()
        let menu: NSMenu
        if isRange, let session, session.canPerform(.setPreviewRange) {
            session.setPreviewRange(min(contextFrame, end)..<max(contextFrame, end))
            menu = NSMenu(title: "Preview Range")
            for command: EditorCommand in [.playPointerRange, .zoomPointerRange] {
                let item = menu.addItem(withTitle: command.title, action: #selector(runMenuCommand(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = command.rawValue
            }
        } else {
            menu = actionMenu()
        }
        HelpTags.apply(to: menu)
        return menu
    }

    private func clearSecondaryDrag() {
        secondaryAnchor = nil
        secondaryEnd = nil
        secondaryRevision = nil
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextFrame = frame(at: location(event))
        return actionMenu()
    }

    private func actionMenu() -> NSMenu {
        if overview {
            let menu = NSMenu(title: "Full-file Overview")
            for command: EditorCommand in [.scrollBackward, .scrollForward, .zoomIn, .zoomOut, .zoomAll, .previousZoom, .goToTime] {
                let item = menu.addItem(withTitle: command.title, action: #selector(runMenuCommand(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = command.rawValue
            }
            HelpTags.apply(to: menu)
            return menu
        }
        let menu = NSMenu(title: "Waveform Actions")
        // Preserve the exact frame and identity of each nearby target until
        // the menu closes. A moving transport cannot redirect this choice.
        if let session, session.canPerform(.cycleWaveformMark) {
            let nearby = session.marks(near: contextFrame)
            if !nearby.isEmpty {
                let marks = NSMenu(title: "Marks Here")
                for mark in nearby {
                    let item = marks.addItem(withTitle: mark.label, action: #selector(chooseMark(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = mark
                }
                menu.addItem(withTitle: marks.title, action: nil, keyEquivalent: "").submenu = marks
                menu.addItem(.separator())
            }
        }
        let positions = [("Play from Here", #selector(playHere)), ("Set Start Here", #selector(startHere)), ("Set Finish Here", #selector(finishHere))]
        for (title, action) in positions { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        // Keep the common edit and playback commands at the first level.
        // Nested copies still dispatch by command, preserving custom keys.
        func append(_ commands: [EditorCommand], to destination: NSMenu) {
            for command in commands {
                let item = destination.addItem(withTitle: command.title, action: #selector(runMenuCommand(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = command.rawValue
            }
        }
        func section(_ title: String, _ commands: [EditorCommand]) {
            let child = NSMenu(title: title)
            append(commands, to: child)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
        }
        menu.addItem(.separator())
        append([.cut, .copy, .paste, .deleteSelection, .trim], to: menu)
        menu.addItem(.separator())
        append([.playSelection, .previewCut, .compareEdit, .measureCut], to: menu)
        section("Selection", [.selectionDetails, .setSelection, .selectAll, .selectionEnds, .goToTime, .selectBetweenMarkers,
                              .selectView, .previousSelection, .storeSelection, .recallSelection, .saveNamedRange])
        section("Adjust Selection", EditorCommand.fineNudges + EditorCommand.snapBrackets)
        section("Preview Range", [.togglePreviewRangeTool, .setPreviewRange, .markPreviewStart, .markPreviewFinish,
                                  .playPointerRange, .zoomPointerRange, .clearPreviewRange])
        menu.addItem(.separator())
        append([.changeVolume, .normalize, .noiseReduction], to: menu)
        SelectionAnalysisMenuItem.append(to: menu, document: session?.analysisDocument)
        HelpTags.apply(to: menu)
        return menu
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let session else { return false }
        if let identifier = item.representedObject as? String, let command = EditorCommand(rawValue: identifier) {
            if command == .togglePreviewRangeTool { item.state = session.navigation.isPreviewRangeToolActive ? .on : .off }
            return session.canPerform(command)
        }
        if item.action == #selector(playHere) { return session.canPerform(.play) && contextFrame < session.clip.frameCount }
        return !session.isBusy && session.clip.frameCount > 0
    }

    @objc private func chooseMark(_ item: NSMenuItem) {
        guard let session, !session.isBusy, let target = item.representedObject as? WaveformMark,
              let index = session.marks(near: contextFrame).firstIndex(of: target) else { return }
        session.chooseMark(near: contextFrame, index: index)
    }

    @objc private func runMenuCommand(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let command = EditorCommand(rawValue: raw),
              validateMenuItem(item) else { return }
        session?.perform(command)
    }
    @objc private func playHere() {
        guard let session, session.canPerform(.play), contextFrame < session.clip.frameCount else { return }
        if session.dictation.active { session.play(rate: session.navigation.normalRate, from: contextFrame) }
        else { session.seek(to: contextFrame); session.perform(.play) }
    }
    @objc private func startHere() { if let session { setStart(contextFrame, in: session) } }
    @objc private func finishHere() { if let session { setFinish(contextFrame, in: session) } }

    private func setStart(_ value: Int, in session: EditorSession, bypass: Bool = false) {
        guard !session.isBusy else { return }
        let value = snappedFrame(value, in: session, snappingToZero: true, bypass: bypass)?.frame ?? value
        let end = session.selection.upperBound
        session.select(value..<(value > end ? session.clip.frameCount : end))
    }

    private func setFinish(_ value: Int, in session: EditorSession, bypass: Bool = false) {
        guard !session.isBusy else { return }
        let value = snappedFrame(value, in: session, snappingToZero: true, bypass: bypass)?.frame ?? value
        let start = session.selection.lowerBound
        session.select((value < start ? 0 : start)..<value)
    }

    private func location(_ event: NSEvent) -> CGFloat { convert(event.locationInWindow, from: nil).x }
    private func frame(at x: CGFloat) -> Int {
        guard let session else { return 0 }
        let range = overview ? 0..<session.clip.frameCount : session.visibleRange
        return WaveformTimeScale(range: range, width: bounds.width).frame(at: x)
    }

    private func viewportPart(at x: CGFloat, session: EditorSession) -> ViewportPart? {
        let visible = session.visibleRange
        guard !visible.isEmpty, !session.isBusy else { return nil }
        let scale = WaveformTimeScale(range: 0..<session.clip.frameCount, width: bounds.width)
        let left = scale.x(at: visible.lowerBound), right = scale.x(at: visible.upperBound)
        let target = min(boundaryHitWidth + 2, (right - left) / 3)
        if abs(x - left) <= target { return .start }
        if abs(x - right) <= target { return .finish }
        if x >= left && x <= right { return .body }
        return nil
    }

    private func selectionEdge(at x: CGFloat, session: EditorSession) -> Edge? {
        let range = session.selection, visible = session.visibleRange
        guard !range.isEmpty else { return nil }
        let scale = WaveformTimeScale(range: visible, width: bounds.width)
        let limit = visible.lowerBound...visible.upperBound
        let start = limit.contains(range.lowerBound) ? abs(x - scale.x(at: range.lowerBound)) : .infinity
        let finish = limit.contains(range.upperBound) ? abs(x - scale.x(at: range.upperBound)) : .infinity
        guard min(start, finish) <= boundaryHitWidth else { return nil }
        return start <= finish ? .start : .finish
    }

    private func marker(at point: NSPoint, session: EditorSession) -> Int? {
        let depth = bounds.maxY - point.y
        guard !overview, !session.isBusy, depth >= rulerHeight, depth < rulerHeight + markerLaneHeight else { return nil }
        if let label = markerLabels.first(where: { $0.horizontalBounds.contains(point.x) }), session.canUseMarker(at: label.frame) {
            return label.frame
        }
        return nearbyMarker(frame(at: point.x), session: session)
    }

    private func nearbyMarker(_ frame: Int, session: EditorSession) -> Int? {
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let x = scale.x(at: frame)
        let radius = max(frame - scale.frame(at: x - 8), scale.frame(at: x + 8) - frame)
        return session.nearestMarker(to: frame, within: radius, visibleIn: session.visibleRange)
    }

    private func snappedFrame(_ frame: Int, in session: EditorSession, snappingToZero: Bool, bypass: Bool) -> EditSnap.Match? {
        guard !bypass else { return nil }
        let policy = EditSnap(defaults: session.defaults)
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        // The marker index does a binary search. Never enumerate a whole
        // recording's cues at pointer-event frequency.
        let marker = policy.markers == nil ? nil : session.nearestMarker(to: frame, within: .max, visibleIn: session.visibleRange)
        var zero: Int?
        if snappingToZero, session.defaults.bool(forKey: "snapMarkersToZero"), frame > 0, frame < session.clip.frameCount,
           let channel = session.zeroCrossingChannel {
            zero = SoundSearch.nearestZeroCrossing(in: session.clip, near: frame, channel: channel,
                milliseconds: session.zeroCrossingMilliseconds, within: 0...session.clip.frameCount)
        }
        return policy.resolve(frame: frame, scale: scale, rate: session.clip.sampleRate, markers: marker.map { [$0] } ?? [],
                              edges: [], zero: zero, bypass: false, bounds: 0...session.clip.frameCount)
    }

    private func updateCursor(at point: NSPoint) {
        guard let session, !session.isBusy else { NSCursor.arrow.set(); return }
        if overview {
            switch viewportPart(at: point.x, session: session) {
            case .start, .finish: NSCursor.columnResize.set()
            case .body: NSCursor.openHand.set()
            case nil: NSCursor.arrow.set()
            }
        } else if marker(at: point, session: session) != nil {
            NSCursor.pointingHand.set()
        } else if session.navigation.isPreviewRangeToolActive {
            NSCursor.crosshair.set()
        } else if !session.defaults.bool(forKey: "classicMouse"), selectionEdge(at: point.x, session: session) != nil {
            NSCursor.columnResize.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}
