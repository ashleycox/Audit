import SwiftUI

struct WaveformSpectrogram: View {
    let session: EditorSession
    @AppStorage("selectionColour") private var selectionColour = WaveColour.blue
    @State private var completed: (SpectrogramCache.Request, CGImage)?
    @State private var failed: SpectrogramCache.Request?
    @State private var draft: SpectrogramDrag?
    private var display = EditorDisplay()
    private var preferences = SpectrogramPreferences()
    @AppStorage("guide.preview") private var previewPattern = GuidePattern.dashes

    var body: some View {
        GeometryReader { geometry in
            let clip = session.clip
            let range = session.visibleRange
            let request = SpectrogramCache.Request(clip: clip, frames: range, channel: session.spectrogramChannel, width: geometry.size.width, options: preferences.options)
            let axis = SpectrogramFrequencyAxis(rate: clip.sampleRate, options: request.options)
            let probe = session.spectrogramProbe
            let selection = draft?.frames ?? session.selection
            let band = draft.map { $0.spectralSelection } ?? session.spectralSelection
            let status = completed?.0 == request ? nil : (failed == request ? "Spectrogram unavailable" : "Calculating spectrogram…")
            ZStack {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    let scale = WaveformTimeScale(range: range, width: size.width)
                    context.fill(Path(rect), with: .color(Color(red: 0.067, green: 0.086, blue: 0.125)))
                    if let (source, image) = completed, source.clip == request.clip, source.channel == request.channel, source.options == request.options,
                       source.frames.overlaps(range) {
                        let left = scale.x(at: source.frames.lowerBound)
                        let right = scale.x(at: source.frames.upperBound)
                        let destination = CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)
                        context.draw(Image(decorative: image, scale: 1).interpolation(.medium), in: destination)
                    }
                    drawSelection(context, size: size, scale: scale, selection: selection)
                    if let band { drawBand(context, size: size, scale: scale, axis: axis, band: band) }
                    if let probe, range.contains(probe.frame), axis.contains(probe.frequency) {
                        let point = CGPoint(x: scale.x(at: probe.frame), y: axis.fraction(at: probe.frequency) * size.height)
                        drawProbe(context, at: point)
                    }
                }
                .accessibilityHidden(true)
                WaveformPlayhead(session: session, range: range, overview: true, rulerHeight: 0, width: display.guideWidth)
                // Draw labels last, so the head cannot cut through a number.
                Canvas { context, size in
                    drawFrequencyAxis(context, size: size, axis: axis)
                    let compact = "Ch " + String(request.channel + 1)
                    let label: String
                    if let status { label = status }
                    else if let band { label = compact + " · " + frequencyBounds(band.frequencies) }
                    else if let probe { label = compact + " · " + session.spectrogramPositionText(probe) }
                    else { label = "Spectrogram · " + compact }
                    drawLabel(context, size.width > (display.enlarged ? 500 : 375) ? label : compact,
                              at: CGPoint(x: 6, y: 4), alignment: .leading)
                    if size.height > 65 {
                        let limit = axis.adjusted ? "Frequency limits adjusted" : nil
                        let reading = limit ?? request.options.resolution(rate: clip.sampleRate, compact: true)
                        let available = size.width - (display.enlarged ? 150 : 110)
                        let measured = context.resolve(Text(reading).font(display.timeFont)).measure(in: .init(width: CGFloat.infinity, height: 44))
                        if measured.width < available {
                            drawLabel(context, reading, at: CGPoint(x: 6, y: size.height - measured.height - 4), alignment: .leading)
                        }
                    }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                SpectrogramPointer(session: session, status: status, options: request.options, onDrag: { draft = $0 })
            }
            // The request ties a rendered image to its clip, channel and viewport. Draw only
            // an image belonging to the current request.
            .task(id: request) {
                do {
                    let image = try await SpectrogramCache.shared.image(for: request, in: clip)
                    try Task.checkCancellation()
                    completed = (request, image)
                    failed = nil
                } catch is CancellationError {
                } catch {
                    if !Task.isCancelled { failed = request }
                }
            }
        }
        .clipped()
        .accessibilityIdentifier("waveform.spectrogram")
    }

    private func drawSelection(_ context: GraphicsContext, size: CGSize, scale: WaveformTimeScale, selection: Range<Int>) {
        let range = scale.range
        let visible = selection.clamped(to: range)
        guard !visible.isEmpty else { return }
        let left = scale.x(at: visible.lowerBound)
        let right = scale.x(at: visible.upperBound)
        let fill = CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)
        let ink = display.highContrast ? Color.white : selectionColour.color
        context.fill(Path(fill), with: .color(ink.opacity(display.highContrast ? 0.27 : 0.19)))
        for (frame, isStart) in [(selection.lowerBound, true), (selection.upperBound, false)]
        where frame >= range.lowerBound && frame <= range.upperBound {
            let x = min(size.width - 1, max(1, scale.x(at: frame)))
            EditorGuide.bracket(in: context, x: x, top: 1, bottom: size.height,
                                startsSelection: isStart, width: display.guideWidth, ink: ink, backing: .black)
        }
    }

    private func drawBand(_ context: GraphicsContext, size: CGSize, scale: WaveformTimeScale, axis: SpectrogramFrequencyAxis,
                          band: SpectralSelection) {
        let visible = band.frames.clamped(to: scale.range)
        guard !visible.isEmpty, band.frequencies.overlaps(axis.minimum...axis.maximum) else { return }
        let leading = max(1, scale.x(at: visible.lowerBound))
        let trailing = min(size.width - 1, scale.x(at: visible.upperBound))
        let high = axis.fraction(at: band.frequencies.upperBound) * size.height
        let low = axis.fraction(at: band.frequencies.lowerBound) * size.height
        let top = max(1, min(size.height - 3, high))
        let bottom = max(top + 2, min(size.height - 1, low))
        let box = CGRect(x: leading, y: top, width: max(1, trailing - leading), height: bottom - top)
        let path = Path(box)
        context.fill(path, with: .color(.white.opacity(0.15)))
        EditorGuide.previewOutline(in: context, path: path, width: display.guideWidth, ink: .white, backing: .black, pattern: previewPattern)
        let grips = [(box.minX, box.midY, visible.lowerBound == band.frames.lowerBound),
                     (box.maxX, box.midY, visible.upperBound == band.frames.upperBound),
                     (box.midX, box.minY, axis.contains(band.frequencies.upperBound)),
                     (box.midX, box.maxY, axis.contains(band.frequencies.lowerBound))]
        for (x, y, active) in grips where active {
            let handle = Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
            context.stroke(handle, with: .color(.black), lineWidth: 3)
            context.fill(handle, with: .color(.white))
        }
    }

    // Format the selected frequencies as a text readout so the vertical plot is optional for
    // using the selection.
    private func frequencyBounds(_ band: ClosedRange<Double>) -> String {
        let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return band.lowerBound.formatted(number) + "–" + band.upperBound.formatted(number) + " Hz"
    }

    private func drawFrequencyAxis(_ context: GraphicsContext, size: CGSize, axis: SpectrogramFrequencyAxis) {
        let height = context.resolve(Text("20 Hz").font(display.timeFont)).measure(in: size).height
        guard size.height >= height + 4 else { return }
        if size.height < height * 2 + 12 {
            let limits = frequencyBounds(axis.minimum...axis.maximum)
            drawLabel(context, limits, at: CGPoint(x: size.width - 6, y: 3), alignment: .trailing)
            return
        }
        let bottom = size.height - height - 4
        var previous: CGFloat = 4
        func label(_ frequency: Double, y: CGFloat) {
            let label = frequency.formatted(.number.precision(.fractionLength(0...1))) + " Hz"
            drawLabel(context, label, at: CGPoint(x: size.width - 6, y: y), alignment: .trailing)
            previous = y
        }
        label(axis.maximum, y: 4)
        for frequency in [10_000.0, 1_000, 100] where frequency > axis.minimum && frequency < axis.maximum {
            let preferredY = axis.fraction(at: frequency) * size.height - height / 2
            let y = max(preferredY, previous + height + 3)
            if preferredY > previous && y + height + 3 <= bottom { label(frequency, y: y) }
        }
        label(axis.minimum, y: bottom)
    }

    private func drawLabel(_ context: GraphicsContext, _ label: String, at point: CGPoint, alignment: HorizontalAlignment) {
        let text = context.resolve(Text(label).font(display.timeFont).foregroundStyle(.white))
        let size = text.measure(in: CGSize(width: CGFloat.infinity, height: 44))
        let x = alignment == .leading ? point.x : point.x - size.width
        let backing = CGRect(x: x - 3, y: point.y - 1, width: size.width + 6, height: size.height + 2)
        context.fill(Path(roundedRect: backing, cornerRadius: 3), with: .color(.black.opacity(0.85)))
        context.draw(text, at: point, anchor: alignment == .leading ? .topLeading : .topTrailing)
    }

    private func drawProbe(_ context: GraphicsContext, at point: CGPoint) {
        var cross = Path()
        cross.move(to: CGPoint(x: point.x - 6, y: point.y))
        cross.addLine(to: CGPoint(x: point.x + 6, y: point.y))
        cross.move(to: CGPoint(x: point.x, y: point.y - 6))
        cross.addLine(to: CGPoint(x: point.x, y: point.y + 6))
        context.stroke(cross, with: .color(.black), lineWidth: 4)
        context.stroke(cross, with: .color(.white), lineWidth: 2)
    }
}

struct SpectrogramDrag {
    let frames: Range<Int>
    let frequencies: ClosedRange<Double>?

    var spectralSelection: SpectralSelection? {
        guard !frames.isEmpty, let frequencies else { return nil }
        return SpectralSelection(frames: frames, frequencies: frequencies)
    }
}

private struct SpectrogramPointer: NSViewRepresentable {
    let session: EditorSession
    let status: String?
    let options: SpectrogramOptions
    let onDrag: (SpectrogramDrag?) -> Void
    @AppStorage(HelpTags.preference) private var helpTagsEnabled = true

    func makeNSView(context: Context) -> SpectrogramInput {
        let view = SpectrogramInput()
        view.setAccessibilityIdentifier("waveform.spectrogram.input")
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Spectrogram")
        view.setAccessibilityHelp("Use Inspect Spectrogram to read a point, or Set Spectral Selection to enter start and finish frames and frequency bounds.")
        view.focusRingType = .exterior
        return view
    }

    func updateNSView(_ view: SpectrogramInput, context: Context) {
        view.session = session
        view.onDrag = onDrag
        view.options = options
        view.toolTip = helpTagsEnabled
            ? "Click to inspect a point. Drag to select. Scroll sideways to pan or pinch to zoom." : nil
        let channel = "Channel \(session.spectrogramChannel + 1)"
        let readout = session.spectrogramProbe.map {
            EditorTime.spoken($0.frame, rate: session.clip.sampleRate, units: "seconds", precision: 6)
            + ", " + $0.frequency.formatted(.number.precision(.fractionLength(0...1))) + " hertz"
        }
        let band = session.spectralSelection.map {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
            return "Spectral selection, frame \($0.frames.lowerBound) to \($0.frames.upperBound), "
                + "\($0.frequencies.lowerBound.formatted(format)) to \($0.frequencies.upperBound.formatted(format)) hertz"
        }
        let axis = SpectrogramFrequencyAxis(rate: session.clip.sampleRate, options: options)
        let limits = session.spectralSelection.map {
            SpectralLimits(selection: $0, rate: session.clip.sampleRate, channel: session.spectrogramChannel, options: options)
        }
        let details = [channel, status, band, readout, limits?.description, limits?.warning,
                       options.resolution(rate: session.clip.sampleRate), axis.adjusted ? "Frequency limits adjusted" : nil]
        view.setAccessibilityValue(details.compactMap { $0 }.joined(separator: ", "))
    }

    static func dismantleNSView(_ view: SpectrogramInput, coordinator: Void) {
        view.cancelDrag()
        if let window = view.window as? DocumentWindow, window.firstResponder === view {
            _ = window.focusAudioEditor()
        }
    }
}

final class SpectrogramInput: NSView, EditorKeyTarget {
    let heldShortcutKeys = HeldShortcutKeys()
    weak var session: EditorSession?
    var onDrag: ((SpectrogramDrag?) -> Void)?
    var options = SpectrogramOptions()
    var shortcuts: ShortcutStore = .shared
    private var press: DragPress?
    private var dragging = false
    private let viewportGestures = TimeViewportGestures()
    private let edgeScroll = TimeViewportEdgeScroll()
    private struct DragPress {
        let point: NSPoint
        let frame: Int
        let clip: UUID
        let revision: UInt64
        let viewport: WaveformViewportSnapshot
        var lastPoint: NSPoint
        var panned = false
        var adjustment: (SpectralEdge, SpectralSelection)?
    }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var isFlipped: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
    override func drawFocusRingMask() { focusRingMaskBounds.fill() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func scrollWheel(with event: NSEvent) {
        guard press == nil, let session, session.canPerform(.inspectSpectrogram),
              let update = viewportGestures.scroll(event, range: session.visibleRange, duration: session.clip.frameCount,
                                                   width: bounds.width) else {
            super.scrollWheel(with: event)
            return
        }
        session.applyViewportGesture(update)
    }

    override func magnify(with event: NSEvent) {
        guard press == nil, let session, session.canPerform(.inspectSpectrogram),
              let update = viewportGestures.magnify(event, at: convert(event.locationInWindow, from: nil).x,
                                                    range: session.visibleRange, duration: session.clip.frameCount,
                                                    width: bounds.width) else {
            super.magnify(with: event)
            return
        }
        session.applyViewportGesture(update)
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}", press != nil { cancelDrag(); return }
        guard let command = shortcuts.command(for: event), let session else { super.keyDown(with: event); return }
        guard !event.isARepeat || command.allowsRepeat else { return }
        if command == .playFromPointer, let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            session.navigation.pointerFrame = WaveformTimeScale(range: session.visibleRange, width: bounds.width).frame(at: point.x)
        }
        session.perform(command, inputEvent: event)
    }

    override func keyUp(with event: NSEvent) {
        if session?.pausedWinding.release(event) != true { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        heldShortcutKeys.cancel()
        session?.pausedWinding.lostFocus()
        session?.speech.cancelSeek()
        cancelDrag()
        viewportGestures.reset()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard let session, session.canPerform(.inspectSpectrogram) else { return }
        window?.makeFirstResponder(self)
        cancelDrag()
        viewportGestures.reset()
        let point = convert(event.locationInWindow, from: nil)
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let axis = SpectrogramFrequencyAxis(rate: session.clip.sampleRate, options: options)
        let adjustment = session.spectralSelection.flatMap { selection in
            SpectralEdge.nearest(to: point, selection: selection, scale: scale, axis: axis, height: bounds.height)
                .map { ($0, selection) }
        }
        press = DragPress(point: point, frame: scale.frame(at: point.x), clip: session.clip.sampleIdentity,
                          revision: session.waveformRevision, viewport: WaveformViewportSnapshot(session), lastPoint: point, adjustment: adjustment)
    }

    override func mouseDragged(with event: NSEvent) {
        // A drag must still belong to the same waveform revision before it can update the
        // selection. This prevents committing coordinates from superseded audio.
        guard let press, let session, session.canPerform(.setSelection), press.revision == session.waveformRevision else { return }
        let point = convert(event.locationInWindow, from: nil)
        // A frequency edge needs vertical travel only. Keep a simple
        // click available to inspect the same point.
        let policy = PointerPolicy(defaults: session.defaults)
        let threshold = policy.dragThreshold
        let vertical = press.adjustment?.0 == .low || press.adjustment?.0 == .high
        let distance = vertical ? abs(point.y - press.point.y) : abs(point.x - press.point.x)
        guard dragging || distance >= threshold else { return }
        dragging = true
        self.press?.lastPoint = point
        onDrag?(drag(from: press, to: point, session: session))
        guard !vertical else { return }
        edgeScroll.update(at: point.x, width: bounds.width) { [weak self] distance in
            self?.scrollRangeDrag(by: distance) == true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let press, let session, session.canPerform(.inspectSpectrogram), press.revision == session.waveformRevision else {
            cancelDrag()
            return
        }
        defer { clearDrag() }
        let point = convert(event.locationInWindow, from: nil)
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let frame = scale.frame(at: point.x)
        if dragging {
            if press.panned { press.viewport.finish(in: session) }
            let draft = drag(from: press, to: point, session: session)
            if let band = draft.spectralSelection {
                session.selectSpectrum(band, for: press.clip)
            } else {
                session.navigation.spectralSelection = nil
                session.select(draft.frames)
            }
        } else {
            let axis = SpectrogramFrequencyAxis(rate: session.clip.sampleRate, options: options)
            let frequency = axis.frequency(at: point.y / max(1, bounds.height))
            session.setSpectrogramProbe(SpectrogramProbe(frame: min(frame, session.visibleRange.upperBound - 1), frequency: frequency))
            if event.clickCount == 2 { session.perform(.inspectSpectrogram) }
        }
    }

    func scrollRangeDrag(by distance: CGFloat) -> Bool {
        guard dragging, let press, let session, session.canPerform(.setSelection),
              press.revision == session.waveformRevision else { return false }
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let range = scale.panned(by: distance, duration: session.clip.frameCount, minimumFrameStep: true)
        guard range != session.visibleRange else { return false }
        session.setViewportByUser(range)
        self.press?.panned = true
        onDrag?(drag(from: press, to: press.lastPoint, session: session))
        return true
    }

    func cancelDrag() {
        if let press, press.panned, let session, press.revision == session.waveformRevision {
            press.viewport.restore(in: session)
        }
        clearDrag()
    }

    private func clearDrag() {
        edgeScroll.stop()
        press = nil
        if dragging { onDrag?(nil) }
        dragging = false
    }

    private func drag(from press: DragPress, to point: NSPoint, session: EditorSession) -> SpectrogramDrag {
        let scale = WaveformTimeScale(range: session.visibleRange, width: bounds.width)
        let frame = scale.frame(at: point.x)
        let frames = min(press.frame, frame)..<max(press.frame, frame)
        let axis = SpectrogramFrequencyAxis(rate: session.clip.sampleRate, options: options)
        if let (edge, value) = press.adjustment {
            let frequency = axis.frequency(at: point.y / max(1, bounds.height))
            return edge.moving(value, frame: frame, frequency: frequency)
        }
        let first = axis.frequency(at: press.point.y / max(1, bounds.height))
        let last = axis.frequency(at: point.y / max(1, bounds.height))
        let band = abs(point.y - press.point.y) >= 3 && first != last ? min(first, last)...max(first, last) : nil
        return SpectrogramDrag(frames: frames, frequencies: band)
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let session else { return [] }
        let commands: [EditorCommand] = [.inspectSpectrogram, .chooseSpectrogramChannel, .setSpectralSelection, .clearSpectralSelection,
                                         .attenuateSpectralSelection, .setSelection, .playSelection]
        return commands.filter(session.canPerform).map { command in
            NSAccessibilityCustomAction(name: command.title) { [weak session] in
                guard let session, session.canPerform(command) else { return false }
                session.perform(command)
                return true
            }
        }
    }
}
