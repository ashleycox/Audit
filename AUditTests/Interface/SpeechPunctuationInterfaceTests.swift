import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SpeechPunctuationInterfaceTests {
    @Test func entryEditorRequiresDistinctPunctuationAndASpokenName() throws {
        var saved: SpeechPunctuationRule?
        let view = SpeechPunctuationEntryEditor(original: nil, existing: ["."]) { saved = $0 }
        let window = host(view)
        defer { window.close() }
        #expect(try !action("Add", verb: "Activate", in: window).perform())
        // Give the duplicate punctuation a valid spoken name first. Add should stay disabled until the
        // punctuation itself changes, proving duplicate detection independently of the name requirement.
        try enter(".", in: "Punctuation", window: window)
        try enter("full stop", in: "Speak as", window: window)
        #expect(try !action("Add", verb: "Activate", in: window).perform())
        try enter("!", in: "Punctuation", window: window)
        #expect(try action("Add", verb: "Activate", in: window).perform())
        #expect(saved == SpeechPunctuationRule(punctuation: "!", speakAs: "full stop"))
    }

    @Test func listEditorSavesAndRenamesThroughAccessibleControls() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var list = SpeechGeneratorOptions.PunctuationList()
        let view = SpeechPunctuationEditor(list: Binding(get: { list }, set: { list = $0 }), defaults: defaults)
        let window = host(view)
        defer { window.close() }

        #expect(try !action("Update Preset", verb: "Activate", in: window).perform())
        #expect(try !action("Edit Entry…", verb: "Activate", in: window).perform())
        try enter("Narration", in: "Preset name", window: window)
        #expect(try action("Save New Preset", verb: "Activate", in: window).perform())
        let saved = try #require(SpeechPunctuationPreset.load(defaults: defaults).first)
        #expect(list.presetID == saved.id)
        try enter("Read aloud", in: "Preset name", window: window)
        #expect(try action("Update Preset", verb: "Activate", in: window).perform())
        let updated = try #require(SpeechPunctuationPreset.load(defaults: defaults).first)
        #expect(updated.id == saved.id && updated.name == "Read aloud")
        if let folder = ProcessInfo.processInfo.environment["AUDIT_SPEECH_PREVIEWS"] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                let content = try #require(window.contentView)
                content.layoutSubtreeIfNeeded()
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let image = NSImage(size: content.bounds.size, flipped: false) { rect in
                    window.effectiveAppearance.performAsCurrentDrawingAppearance {
                        NSColor.windowBackgroundColor.setFill()
                        rect.fill()
                        bitmap.draw(in: rect)
                    }
                    return true
                }
                let data = try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
                try data.write(to: URL(filePath: folder).appending(path: "punctuation-lists-" + suffix + ".png"))
            }
        }
    }

    @Test func selectingAPunctuationRowEnablesRemovingThatEntry() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var list = SpeechGeneratorOptions.PunctuationList()
        let window = host(SpeechPunctuationEditor(list: Binding(get: { list }, set: { list = $0 }), defaults: defaults))
        defer { window.close() }
        let content = try #require(window.contentView)
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap(table(in:)).first
        }

        let entries = try #require(table(in: content))
        #expect(try !action("Remove Entry", verb: "Activate", in: window).perform())
        entries.selectRowIndexes(.init(integer: 1), byExtendingSelection: false)
        #expect(try action("Remove Entry", verb: "Activate", in: window).perform())
        #expect(list.rules.map(\.punctuation) == [",", "["])
    }

    @Test func renamingAPunctuationPresetKeepsItsMenuShortcut() throws {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "First name", action: NSSelectorFromString("copy:"), keyEquivalent: "")
        item.setAccessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + UUID().uuidString)
        let router = InterfaceShortcuts()
        let original = try #require(router.menuActions(in: menu, path: ["Punctuation list"]).first)
        item.title = "New name"
        let renamed = try #require(router.menuActions(in: menu, path: ["Punctuation list"]).first)
        #expect(original.target.id == renamed.target.id)
        #expect(renamed.target.title.contains("New name"))
    }

    private func host<V: View>(_ view: V) -> NSWindow {
        let controller = ShortcutSurface.hosting(view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(controller.view.fittingSize)
        controller.view.layoutSubtreeIfNeeded()
        return window
    }

    private func action(_ label: String, verb: String, in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        return try #require(controls.first {
            $0.target.title.hasSuffix(label + " — " + verb)
        }, "Missing \(label), \(verb) among \(controls.map(\.target.title)).")
    }

    private func enter(_ value: String, in field: String, window: NSWindow) throws {
        try #require(action(field, verb: "Focus", in: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        window.contentView?.layoutSubtreeIfNeeded()
    }
}
