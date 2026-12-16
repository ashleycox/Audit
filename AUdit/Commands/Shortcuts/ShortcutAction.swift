import SwiftUI

extension View {
    /// Keep a keyboard command available when the equivalent operation lives
    /// in a menu, a meter's actions, or a list's native navigation. Attach this
    /// to the visible owner instead of making a hidden button for VoiceOver.
    func shortcutAction(_ target: ShortcutTarget, previousTarget: ShortcutTarget? = nil, enabled: Bool = true,
                        perform: @escaping @MainActor () -> Void) -> some View {
        background {
            ShortcutAction(target: target, previousTarget: previousTarget, available: enabled, perform: perform)
                .frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

struct ShortcutAction: NSViewRepresentable {
    let target: ShortcutTarget
    let previousTarget: ShortcutTarget?
    let available: Bool
    let perform: @MainActor () -> Void
    @Environment(\.isEnabled) private var enabled
    @MainActor private static let markers = NSHashTable<Marker>.weakObjects()

    final class Marker: NSView {
        var action: ShortcutAction?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.setAccessibilityElement(false)
        Self.markers.add(marker)
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) { marker.action = self }

    static func actions(in window: NSWindow, scope: String) -> [InterfaceShortcuts.Action] {
        markers.allObjects.compactMap { marker in
            guard marker.window === window, !marker.isHiddenOrHasHiddenAncestor,
                  let command = marker.action, command.target.applies(toScope: scope) else { return nil }
            // SwiftUI can reuse the owner after a list changes or the user
            // changes targets. Re-read its current closure and enabled state.
            let target = command.target
            return .init(target: target, previousTarget: command.previousTarget,
                         enabled: command.available && command.enabled) { [weak marker, weak window] in
                guard let marker, let window, marker.window === window, !marker.isHiddenOrHasHiddenAncestor,
                      let current = marker.action, current.target == target,
                      current.available && current.enabled else { return false }
                current.perform()
                return true
            }
        }
    }
}
