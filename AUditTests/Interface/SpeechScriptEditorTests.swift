import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SpeechScriptEditorTests {
    @Observable fileprivate final class Draft {
        var words = ""
    }

    private struct EditorHost: View {
        @Bindable var draft: Draft

        var body: some View {
            SpeechScriptEditor(text: $draft.words, focusRequest: 0)
                .frame(width: 360, height: 100)
                .shortcutScope("Generate Text to Speech")
        }
    }

    @Test func undoingAShorterImportRestoresOnlyTheScriptDraft() async throws {
        let draft = Draft()
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(EditorHost(draft: draft)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let focus = try #require(InterfaceShortcuts().controls(in: window).first {
            $0.target.title.hasSuffix("Text to speak — Focus")
        })
        try #require(focus.perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        let undo = try #require(editor.undoManager)
        // The AppKit script field and enclosing document must have different undo managers. The later undo
        // should restore the imported draft through the field's own history.
        let documentUndo = try #require(window.undoManager)
        #expect(undo !== documentUndo)
        undo.groupsByEvent = false

        let typed = "A much longer draft with a second line.\nSentence two."
        undo.beginUndoGrouping()
        editor.insertText(typed, replacementRange: editor.selectedRange())
        undo.endUndoGrouping()
        #expect(draft.words == typed)

        // Replacing the bound text takes the same path as confirming Open Text File.
        undo.beginUndoGrouping()
        draft.words = "New"
        let deadline = ContinuousClock.now + .seconds(3)
        while editor.string != "New" && ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        undo.endUndoGrouping()
        try #require(editor.string == "New")
        #expect(editor.selectedRange() == NSRange(location: 0, length: 0))

        undo.undo()
        #expect(editor.string == typed && draft.words == typed)
        undo.undo()
        #expect(editor.string.isEmpty && draft.words.isEmpty)
        #expect(!documentUndo.canUndo)
    }
}
