import AppKit
import SwiftUI

struct WindingButton: NSViewRepresentable {
    let command: EditorCommand
    let paused: Bool
    let winding: PausedWinding
    let showsTitle: Bool
    let perform: (NSEvent?) -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @AppStorage(HelpTags.preference) private var helpTagsEnabled = true

    init(_ command: EditorCommand, paused: Bool, winding: PausedWinding, showsTitle: Bool = false, perform: @escaping (NSEvent?) -> Void) {
        self.command = command
        self.paused = paused
        self.winding = winding
        self.showsTitle = showsTitle
        self.perform = perform
    }

    final class Control: NSButton {
        weak var winding: PausedWinding?
        var perform: ((NSEvent?) -> Void)?
        var paused = false
        private var trackingHold = false

        @objc func activate() { perform?(nil) }

        override func accessibilityPerformPress() -> Bool {
            guard isEnabled, let perform else { return false }
            perform(nil)
            return true
        }

        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            // Track press and release only for paused hold behavior. In other modes defer to
            // the button's ordinary click semantics.
            guard PausedWindMode.selected == .hold, paused || winding?.isHolding == true else {
                super.mouseDown(with: event)
                return
            }
            trackingHold = true
            highlight(true)
            perform?(event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard trackingHold else { super.mouseDragged(with: event); return }
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { endHold(event) }
        }

        override func mouseUp(with event: NSEvent) {
            guard trackingHold else { super.mouseUp(with: event); return }
            endHold(event)
        }

        private func endHold(_ event: NSEvent) {
            trackingHold = false
            highlight(false)
            winding?.release(event)
        }

        // Dismantling a hosted transport can remove the button before it receives mouse-up.
        // End its hold when the native view moves away.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if trackingHold && newWindow !== window {
                trackingHold = false
                highlight(false)
                winding?.lostFocus()
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    func makeNSView(context: Context) -> Control {
        let button = Control(title: command.title, target: nil, action: #selector(Control.activate))
        button.target = button
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: command == .rewind ? "backward.fill" : "forward.fill",
                               accessibilityDescription: command.title)
        button.imagePosition = .imageOnly
        // Existing control shortcuts use the original system image descriptions.
        button.setAccessibilityIdentifier(command == .rewind ? "Back" : "Forward")
        button.setAccessibilityLabel(command.title)
        button.setAccessibilityUserInputLabels([command.title])
        return button
    }

    func updateNSView(_ button: Control, context: Context) {
        button.perform = perform
        button.paused = paused
        button.winding = winding
        button.isEnabled = isEnabled
        button.controlSize = switch controlSize {
        case .mini, .small: .small
        case .large, .extraLarge: .large
        default: .regular
        }
        button.imagePosition = showsTitle ? .imageLeading : .imageOnly
        button.toolTip = helpTagsEnabled ? command.helpTagText : nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}
