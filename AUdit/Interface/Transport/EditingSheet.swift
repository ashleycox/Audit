import SwiftUI

/// Restore the invoking responder when the sheet finishes. The host supplies
/// the same control tree to keyboard shortcuts and assistive technologies.
@MainActor enum EditingSheet {
    static func present<Content: View>(_ title: String, in parent: NSWindow?,
                                       @ViewBuilder content: (@escaping @MainActor () -> Void) -> Content) {
        guard let parent, parent.attachedSheet == nil else { return }
        let panel = NSPanel()
        panel.title = title
        let view = content { [weak panel] in
            guard let panel else { return }
            panel.sheetParent?.endSheet(panel)
        }
        panel.contentViewController = ShortcutSurface.hosting(view.shortcutScope(title))
        let invoker = parent.firstResponder
        parent.beginSheet(panel) { [weak parent, weak invoker] _ in
            guard let parent, let invoker, (invoker as? NSView)?.window === parent else { return }
            parent.makeFirstResponder(invoker)
        }
    }
}
