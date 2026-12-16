import AppKit

/// AppKit normally restores the key view. SwiftUI can replace it during a
/// sheet or while another window is key. Keep only a weak reference to the
/// real control, never to the field editor shared by all fields in a window.
@MainActor final class WindowFocus {
    private weak var window: NSWindow?
    private weak var control: NSView?
    private let selection: NSRange?

    init(_ owner: NSWindow?) {
        window = owner
        let text = owner?.firstResponder as? NSTextView
        if let text, text.isFieldEditor {
            control = text.delegate as? NSView
            selection = text.hasMarkedText() ? nil : text.selectedRange()
        } else {
            control = owner?.firstResponder as? NSView
            selection = nil
        }
    }

    /// Ignore hidden, removed and disabled controls. Restore a field's
    /// selection only when it fits the text and composition has ended.
    @discardableResult func restore(in owner: NSWindow) -> Bool {
        guard owner === window, owner.attachedSheet == nil, let control,
              control.window === owner, !control.isHiddenOrHasHiddenAncestor,
              (control as? NSControl)?.isEnabled != false, control.acceptsFirstResponder,
              (owner.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if owner.firstResponder !== control && (owner.firstResponder as? NSTextView)?.delegate !== control {
            guard owner.makeFirstResponder(control) else { return false }
        }
        if let selection, let editor = owner.firstResponder as? NSTextView, editor.isFieldEditor,
           editor.delegate === control, NSMaxRange(selection) <= editor.string.utf16.count {
            editor.setSelectedRange(selection)
        }
        return true
    }

    /// Give an unclaimed window a native tab stop. Explicit SwiftUI focus,
    /// the current field editor and the document's own focus route win.
    @discardableResult static func focusFirstControl(in window: NSWindow) -> Bool {
        guard window.attachedSheet == nil, let root = window.contentView,
              window.firstResponder == nil || window.firstResponder === window || window.firstResponder === root else { return false }
        root.layoutSubtreeIfNeeded()
        window.recalculateKeyViewLoop()
        var visited = Set<ObjectIdentifier>()
        var candidate = window.initialFirstResponder ?? root.nextKeyView
        while let view = candidate, visited.insert(ObjectIdentifier(view)).inserted {
            candidate = view.nextKeyView
            guard view !== root, view.isDescendant(of: root), view.canBecomeKeyView,
                  !view.isHiddenOrHasHiddenAncestor, (view as? NSControl)?.isEnabled != false,
                  !(view is NSScrollView), !(view is NSClipView) else { continue }
            if window.makeFirstResponder(view) { return true }
        }
        return false
    }
}
