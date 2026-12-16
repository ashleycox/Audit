import SwiftUI

/// A plain-text script editor whose focus and availability are exposed to VoiceOver and shortcut dispatch.
struct SpeechScriptEditor: NSViewRepresentable {
    @Binding var text: String
    var focusRequest: Int
    var label = "Text to speak"
    var identifier = "generator.speech.text"
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, focusRequest: focusRequest) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollablePlainDocumentContentTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.string = text
        editor.delegate = context.coordinator
        if let storage = editor.textStorage {
            NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scriptChanged(_:)),
                                                   name: NSTextStorage.didProcessEditingNotification, object: storage)
        }
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.textContainerInset = NSSize(width: 4, height: 4)
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.setAccessibilityLabel(label)
        editor.setAccessibilityIdentifier(identifier)
        return scroll
    }

    // Synchronize external script changes with the native text editor while preserving local
    // editing behavior. A new focus request is distinct from an ordinary SwiftUI update.
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        // Speech Converter keeps the same text and insertion point while
        // switching between a script and the transcript it produces.
        editor.setAccessibilityLabel(label)
        editor.setAccessibilityIdentifier(identifier)
        editor.isEditable = isEnabled
        editor.isSelectable = isEnabled
        editor.setAccessibilityEnabled(isEnabled)
        // Keep the imported script and earlier typing in the same text undo history.
        if editor.string != text {
            editor.breakUndoCoalescing()
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            editor.breakUndoCoalescing()
            let start = NSRange(location: 0, length: 0)
            editor.setSelectedRange(start)
            editor.scrollRangeToVisible(start)
        }
        if let window = scroll.window, context.coordinator.focusRequest != focusRequest, isEnabled {
            context.coordinator.focusRequest = focusRequest
            window.makeFirstResponder(editor)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var focusRequest: Int
        private let scriptUndo = UndoManager()

        init(text: Binding<String>, focusRequest: Int) {
            self.text = text
            self.focusRequest = focusRequest
        }

        // Text storage reports typing, undo and redo, including undo invoked by the responder chain.
        @objc func scriptChanged(_ notification: Notification) {
            guard let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters),
                  storage.string != text.wrappedValue else { return }
            text.wrappedValue = storage.string
        }

        func undoManager(for view: NSTextView) -> UndoManager? { scriptUndo }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)): textView.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)): textView.window?.selectPreviousKeyView(nil)
            default: return false
            }
            return true
        }
    }
}
