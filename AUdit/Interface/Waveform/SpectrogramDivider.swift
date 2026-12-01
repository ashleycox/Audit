import SwiftUI

struct SpectrogramSplitLayout: Equatable {
    static let dividerHeight: CGFloat = 6

    let minimum: CGFloat
    let maximum: CGFloat
    let automatic: CGFloat

    init(height: CGFloat, waveformMinimum: CGFloat) {
        let available = max(0, height - Self.dividerHeight)
        minimum = min(24, available / 3)
        maximum = max(minimum, available - waveformMinimum)
        automatic = min(maximum, max(minimum, min(168, max(32, available * 0.32))))
    }

    func height(for proposed: CGFloat?) -> CGFloat { min(maximum, max(minimum, proposed ?? automatic)) }
}

struct SpectrogramDivider: NSViewRepresentable {
    let session: EditorSession
    let layout: SpectrogramSplitLayout
    let height: CGFloat

    func makeNSView(context: Context) -> SpectrogramDividerInput {
        let view = SpectrogramDividerInput()
        view.focusRingType = .exterior
        view.setAccessibilityIdentifier("waveform.spectrogram.divider")
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityOrientation(.horizontal)
        view.setAccessibilityLabel("Spectrogram Height")
        view.setAccessibilityHelp("Drag or use the Up and Down arrow keys to change the height.")
        return view
    }

    func updateNSView(_ view: SpectrogramDividerInput, context: Context) {
        session.navigation.spectrogramLayout = layout
        view.session = session
        view.height = height
        view.setAccessibilityMinValue(layout.minimum)
        view.setAccessibilityMaxValue(layout.maximum)
        view.setAccessibilityValue(height)
        let adjustable = !session.isBusy && layout.maximum > layout.minimum
        if adjustable != view.isAccessibilityEnabled() {
            view.setAccessibilityEnabled(adjustable)
            view.needsDisplay = true
            view.window?.invalidateCursorRects(for: view)
        }
    }

    static func dismantleNSView(_ view: SpectrogramDividerInput, coordinator: Void) {
        if let window = view.window as? DocumentWindow, window.firstResponder === view {
            _ = window.focusAudioEditor()
        }
    }
}

final class SpectrogramDividerInput: NSView, EditorKeyTarget {
    let heldShortcutKeys = HeldShortcutKeys()
    weak var session: EditorSession?
    var height: CGFloat = 0
    private var drag: (y: CGFloat, height: CGFloat)?
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }

    override func resetCursorRects() {
        if isAccessibilityEnabled() { addCursorRect(bounds, cursor: .resizeUpDown) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.minX, y: bounds.midY, width: bounds.width, height: 1).fill()
        (isAccessibilityEnabled() ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor).setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 12, y: bounds.midY - 1, width: 24, height: 3),
                     xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard isAccessibilityEnabled() else { return }
        window?.makeFirstResponder(self)
        drag = (event.locationInWindow.y, height)
    }

    override func mouseDragged(with event: NSEvent) {
        // Apply the drag relative to the height and mouse position at mouse-down. Clamp with
        // the same layout constraints used by the keyboard controls.
        guard let drag else { return }
        session?.setSpectrogramHeight(drag.height + event.locationInWindow.y - drag.y)
    }

    override func mouseUp(with event: NSEvent) { drag = nil }

    override func keyDown(with event: NSEvent) {
        let allowedModifiers = event.modifierFlags.intersection([.control, .option, .command, .shift])
        if allowedModifiers.isEmpty {
            if event.keyCode == 126 { _ = perform(.increaseSpectrogramHeight); return }
            if event.keyCode == 125 { _ = perform(.decreaseSpectrogramHeight); return }
        }
        if let command = ShortcutStore.shared.command(for: event), !event.isARepeat || command.allowsRepeat {
            _ = perform(command, inputEvent: event)
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if session?.pausedWinding.release(event) != true { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        heldShortcutKeys.cancel()
        drag = nil
        session?.pausedWinding.lostFocus()
        session?.speech.cancelSeek()
        return true
    }

    override func accessibilityPerformIncrement() -> Bool { perform(.increaseSpectrogramHeight) }
    override func accessibilityPerformDecrement() -> Bool { perform(.decreaseSpectrogramHeight) }

    private func perform(_ command: EditorCommand, inputEvent: NSEvent? = nil) -> Bool {
        // The divider's adjustment commands follow the editor's availability checks,
        // including when invoked by keyboard or VoiceOver.
        guard let session, session.canPerform(command) else { return false }
        session.perform(command, inputEvent: inputEvent)
        return true
    }
}
