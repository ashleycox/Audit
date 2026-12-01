import AppKit
import SwiftUI

/// The hosted lists and text fields can expose a native accessibility element without the SwiftUI label or identifier.
struct BatchSplitControlAccess: NSViewRepresentable {
    enum Control { case list, textField }

    let id: String
    let label: String
    let control: Control

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) {
        view.configuration = self
        view.applyAccessibility()
    }

    final class Marker: NSView {
        var configuration: BatchSplitControlAccess?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAccessibility()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            applyAccessibility()
        }

        func applyAccessibility() {
            // The SwiftUI host may create its AppKit controls after the marker. Wait until the
            // marker has a window and layout before looking for them.
            guard let configuration, let root = window?.contentView, !bounds.isEmpty else { return }
            let frame = convert(bounds, to: nil)
            func findControl(in view: NSView) -> NSView? {
                guard !view.isHiddenOrHasHiddenAncestor else { return nil }
                if frame.intersects(view.convert(view.bounds, to: nil)) {
                    switch configuration.control {
                    case .list:
                        if let scroll = view as? NSScrollView, let table = scroll.documentView as? NSTableView { return table }
                    case .textField:
                        if view is NSTextField { return view }
                    }
                }
                return view.subviews.lazy.compactMap { findControl(in: $0) }.first
            }
            guard let control = findControl(in: root) else { return }
            control.setAccessibilityIdentifier(configuration.id)
            control.setAccessibilityLabel(configuration.label)
            (control as? NSControl)?.cell?.setAccessibilityLabel(configuration.label)
        }
    }
}
