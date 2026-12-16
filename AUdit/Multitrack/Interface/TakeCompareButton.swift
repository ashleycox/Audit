import SwiftUI

/// A held pointer or Space on the focused button switches to the take.
/// Accessibility activation and a shortcut use a latch so editors do not
/// have to keep a key down while listening.
struct TakeCompareButton: NSViewRepresentable {
    let held: Bool
    let change: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    final class Control: NSButton {
        var change: ((Bool) -> Void)?
        var held = false
        private var pressed = false

        @objc func toggle() { if isEnabled { change?(!held) } }
        override func accessibilityPerformPress() -> Bool {
            guard isEnabled else { return false }
            toggle()
            return true
        }

        private func begin() {
            guard isEnabled, !pressed else { return }
            pressed = true
            highlight(true)
            change?(true)
        }

        private func end() {
            guard pressed else { return }
            pressed = false
            highlight(false)
            change?(false)
        }

        override func mouseDown(with event: NSEvent) { begin() }
        override func mouseUp(with event: NSEvent) { end() }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 49 { if !event.isARepeat { begin() } }
            else { super.keyDown(with: event) }
        }
        override func keyUp(with event: NSEvent) {
            if event.keyCode == 49 { end() }
            else { super.keyUp(with: event) }
        }
        override func resignFirstResponder() -> Bool {
            end()
            return super.resignFirstResponder()
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window != newWindow {
                if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window) }
                if let newWindow {
                    NotificationCenter.default.addObserver(self, selector: #selector(resigned), name: NSWindow.didResignKeyNotification, object: newWindow)
                }
                pressed = false
            }
            super.viewWillMove(toWindow: newWindow)
        }
        @objc private func resigned() { end() }
    }

    func makeNSView(context: Context) -> Control {
        let control = Control(title: "Hold to Compare", target: nil, action: #selector(Control.toggle))
        control.target = control
        control.bezelStyle = .rounded
        control.setAccessibilityIdentifier("takes.compare")
        return control
    }
    func updateNSView(_ control: Control, context: Context) {
        control.held = held
        control.isEnabled = isEnabled
        control.title = held ? "Hear Current" : "Hold to Compare"
        control.setAccessibilityLabel(held ? "Hear current comp" : "Compare selected take")
        control.toolTip = "Hold the button or Space to hear the take. Release to hear the current comp."
        control.change = change
    }
}
