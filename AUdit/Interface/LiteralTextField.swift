import AppKit
import SwiftUI

/// Keep numbers, time expressions and search queries as entered. A dedicated
/// field editor avoids synchronous spelling and data detection when focus
/// leaves the field. Other fields still use the window's normal text checks.
struct LiteralTextField: NSViewRepresentable {
    let label: String
    let identifier: String
    @Binding var text: String
    var submit: (() -> Void)?

    final class Cell: NSTextFieldCell {
        private lazy var editor: NSTextView = {
            let view = NSTextView()
            view.isFieldEditor = true
            return view
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }

        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let result = super.setUpFieldEditorAttributes(textObj)
            (result as? NSTextView)?.enabledTextCheckingTypes = 0
            return result
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: LiteralTextField
        init(_ owner: LiteralTextField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            owner.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let submit = owner.submit else { return false }
            owner.text = textView.string
            submit()
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.cell = Cell(textCell: "")
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = label
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier(identifier)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        field.isEnabled = context.environment.isEnabled
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }
}
