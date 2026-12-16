import SwiftUI

@MainActor enum ShortcutSurface {
    /// Keyboard shortcuts also use SwiftUI's accessibility actions when no assistive technology is running.
    static func hosting<Content: View>(_ content: Content, sizing: NSHostingSizingOptions? = nil) -> NSViewController {
        let controller = NSHostingController(rootView: content.environment(\.accessibilityEnabled, true))
        if let sizing { controller.sizingOptions = sizing }
        SurfaceFocusObserver.shared.register(controller)
        return controller
    }
}

extension View {
    /// A sheet's visible title can be empty, localised or derived from the current document.
    func shortcutScope(_ name: String) -> some View {
        background { ShortcutScopeMarker(name: name).frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

private struct ShortcutScopeMarker: NSViewRepresentable {
    let name: String

    final class Marker: NSView {
        var scope = ""
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        func apply() {
            // The document window has its own shortcut context. Hosted auxiliary windows and
            // sheets use this marker to supply a scope independent of their title.
            guard let window, !(window is DocumentWindow), !scope.isEmpty else { return }
            window.identifier = NSUserInterfaceItemIdentifier("AUdit.Surface." + scope)
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.scope = name; view.apply() }
}

extension View {
    /// Some hosted text editors and lists expose only the underlying AppKit
    /// cell, without the SwiftUI identifier. Keep the identifier next to the
    /// control so keyboard routing also works with that representation.
    func shortcutField(_ id: String) -> some View {
        accessibilityIdentifier(id)
            .background(ShortcutFieldMarker(id: id).accessibilityHidden(true))
    }
}

struct ShortcutFieldMarker: NSViewRepresentable {
    let id: String
    @MainActor private static let markers = NSHashTable<Marker>.weakObjects()

    final class Marker: NSView {
        var name = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.setAccessibilityElement(false)
        Self.markers.add(marker)
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) { marker.name = id }

    /// Use the enclosing scroll viewport for a text area or outline. Its
    /// document view may be much larger or shorter than the visible control.
    static func identifier(for element: AnyObject, in window: NSWindow) -> String? {
        guard let owner = (element as? NSCell)?.controlView ?? element as? NSView,
              owner.window === window else { return nil }
        let view = owner is NSTextView || owner is NSTableView ? owner.enclosingScrollView ?? owner : owner
        let rect = view.convert(view.bounds, to: nil)
        let centre = NSPoint(x: rect.midX, y: rect.midY)
        return markers.allObjects.first { marker in
            marker.window === window && !marker.isHiddenOrHasHiddenAncestor &&
                marker.convert(marker.bounds, to: nil).contains(centre)
        }?.name
    }
}

/// A SwiftUI canvas has no native text editor to focus, and a segmented
/// picker exposes its choices separately. Route focus to the same binding
/// used for keyboard navigation without making a second focusable element.
struct ShortcutFocus: NSViewRepresentable {
    let name: String
    let label: String?
    let focused: FocusState<Bool>.Binding
    var adjust: ((Double) -> Void)?
    @Environment(\.isEnabled) private var enabled
    @MainActor private static let markers = NSHashTable<Marker>.weakObjects()

    final class Marker: NSView {
        var control: ShortcutFocus?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    init(name: String, label: String? = nil, focused: FocusState<Bool>.Binding, adjust: ((Double) -> Void)? = nil) {
        self.name = name
        self.label = label
        self.focused = focused
        self.adjust = adjust
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.setAccessibilityElement(false)
        Self.markers.add(marker)
        return marker
    }

    func updateNSView(_ view: Marker, context: Context) { view.control = self }

    static func actions(in window: NSWindow, scope: String) -> [InterfaceShortcuts.Action] {
        var actions = [InterfaceShortcuts.Action]()
        for marker in markers.allObjects where marker.window === window && !marker.isHiddenOrHasHiddenAncestor {
            guard let control = marker.control else { continue }
            for verb in control.adjust == nil ? ["Focus"] : ["Focus", "Increase", "Decrease"] {
                let target = ShortcutTarget(kind: "control", context: scope, name: control.name, action: verb, label: control.label)
                let previous = scope == "Export Timeline" && control.name == "Format"
                    ? ShortcutTarget(kind: "control", context: scope, name: control.name, action: "Activate") : nil
                actions.append(.init(target: target, previousTarget: previous, enabled: control.enabled,
                                     focused: control.focused.wrappedValue && verb == "Focus") { [weak marker, weak window] in
                    guard let marker, let window, marker.window === window, !marker.isHiddenOrHasHiddenAncestor,
                          let current = marker.control, current.enabled,
                          current.name == target.controlName else { return false }
                    // A reused SwiftUI row may now represent a different
                    // strip, parameter or step. Never apply a stale target.
                    if verb == "Focus" { current.focused.wrappedValue = true }
                    else {
                        guard let adjust = current.adjust else { return false }
                        adjust(verb == "Increase" ? 1 : -1)
                    }
                    return true
                })
            }
        }
        return actions
    }
}
