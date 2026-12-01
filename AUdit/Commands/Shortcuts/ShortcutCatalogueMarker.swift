import SwiftUI

/// SwiftUI can clear the native outline's accessibility identifier after selection changes.
struct ShortcutCatalogueMarker: NSViewRepresentable {
    @MainActor private static let markers = NSHashTable<NSView>.weakObjects()

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // This marker records where SwiftUI's native outline lives. It should never appear
        // as a separate stop in the accessibility tree.
        view.setAccessibilityElement(false)
        Self.markers.add(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func frames(in window: NSWindow) -> [NSRect] {
        markers.allObjects.filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
            .map { $0.convert($0.bounds, to: nil) }
    }
}
