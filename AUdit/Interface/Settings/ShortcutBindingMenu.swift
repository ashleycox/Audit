import SwiftUI

/// A native pull-down exposes each binding by name to VoiceOver and the control shortcut catalogue.
struct ShortcutBindingMenu: NSViewRepresentable {
    let title: String
    let identifier: String
    let bindings: [ShortcutChord]
    let choose: (ShortcutChord) -> Void

    final class Coordinator: NSObject {
        var choose: ((ShortcutChord) -> Void)?
        var bindings: [ShortcutChord]?

        @objc func chooseBinding(_ item: NSMenuItem) {
            if let chord = item.representedObject as? ShortcutChord { choose?(chord) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .rounded
        button.addItem(withTitle: title)
        button.setAccessibilityLabel(title)
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.choose = choose
        button.isEnabled = !bindings.isEmpty
        // Rebuild the native menu only when its actions change. Redundant rebuilds can
        // disturb a tracked menu and its accessibility items.
        guard coordinator.bindings != bindings, let menu = button.menu else { return }
        coordinator.bindings = bindings
        for item in menu.items.dropFirst() { menu.removeItem(item) }
        for chord in bindings {
            let item = menu.addItem(withTitle: chord.displayLabel, action: #selector(Coordinator.chooseBinding(_:)), keyEquivalent: "")
            item.target = coordinator
            item.representedObject = chord
            item.setAccessibilityLabel(chord.spokenLabel)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}
