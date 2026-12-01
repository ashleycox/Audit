import SwiftUI

@MainActor enum ShortcutSurface {
    /// Keyboard shortcuts also use SwiftUI's accessibility actions when no assistive technology is running.
    static func hosting<Content: View>(_ content: Content, sizing: NSHostingSizingOptions? = nil) -> NSViewController {
        let controller = NSHostingController(rootView: content.environment(\.accessibilityEnabled, true))
        if let sizing { controller.sizingOptions = sizing }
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
