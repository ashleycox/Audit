import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor private final class PresetChoiceReceiver: NSObject {
    var selected: String?
    @objc func choose(_ item: NSMenuItem) { selected = item.title }
}

@MainActor struct ShortcutCatalogueTests {
    @Test func discoverySkipsShortcutRowsWhileVoiceOverCanReadEveryBinding() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("d"), to: .deleteSelection)
        let controller = ShortcutSurface.hosting(ShortcutPreferences(store: store))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 620, height: 440))
        controller.view.layoutSubtreeIfNeeded()

        // Find the host's native outline to inspect its accessibility children. Row text still needs to be
        // readable even when the action catalogue omits individual binding rows.
        func outline(in view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            return view.subviews.lazy.compactMap(outline(in:)).first
        }
        let table = try #require(outline(in: controller.view))
        // The background host has no updater, so its shortcuts do not take up rows.
        let commands = Set(EditorCommand.allCases.filter { !$0.isUpdateCommand }.map(ShortcutTarget.init))
            .union(InterfaceShortcuts.shared.known)
            .union(store.active.bindings.keys.compactMap(ShortcutTarget.init(id:)))
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let row = try #require(commands.firstIndex(of: ShortcutTarget(.deleteSelection)))
        table.scrollRowToVisible(row)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        controller.view.layoutSubtreeIfNeeded()
        #expect(table.selectedRow == row)
        // SwiftUI can clear these AX attributes after a selection or appearance update.
        table.setAccessibilityIdentifier("")
        table.setAccessibilityLabel(nil)
        let accessRows = AUditControlChildren(table).filter { AUditControlString($0, "AXRole") == "AXRow" }
        try #require(accessRows.indices.contains(row))
        let spoken = "Delete Selection, Backspace, Forward Delete, D"
        func exposesBindingSummary(_ element: AnyObject) -> Bool {
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            if AUditControlString(element, "AXRole") == "AXStaticText", let object = element as? NSObject,
               object.responds(to: selector), object.perform(selector)?.takeUnretainedValue() as? String == spoken { return true }
            return AUditControlChildren(element).contains { exposesBindingSummary($0 as AnyObject) }
        }
        #expect(exposesBindingSummary(accessRows[row] as AnyObject))
        #expect(AUditControlString(table, "AXIdentifier").isEmpty)
        let collector = InterfaceShortcuts()
        for _ in 0..<2 {
            let actions = collector.controls(in: window)
            #expect(!actions.contains { $0.target.title.contains("OutlineRow") || $0.target.title.contains("Cell — Focus") })
            #expect(actions.contains { $0.target.title.contains("Refresh Controls") })
            let remove = try #require(actions.first { $0.target.title.contains("Remove Shortcut › Forward Delete — Choose") })
            let original = ShortcutTarget(kind: "control", context: window.title.isEmpty ? "Panel" : window.title,
                                          name: "MenuButton (2) › ⌦", action: "Choose")
            #expect(remove.target.id == original.id)
            collector.register(Set(actions.map(\.target)))
        }
        #expect(!window.isVisible)
    }
    @Test func contextualBindingChoicesResolveTheirExistingSymbolBasedIdentifiers() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let menu = NSMenu(title: "Remove Shortcut")
        menu.autoenablesItems = false
        let original = ShortcutChord("delete")
        let item = menu.addItem(withTitle: original.displayLabel, action: #selector(NSResponder.deleteForward(_:)), keyEquivalent: "")
        item.representedObject = original
        let path = ["AUdit Settings", menu.title]
        let expected = ShortcutTarget(kind: ShortcutTarget.contextMenuKind(rootPath: path), context: path.joined(separator: " › "),
                                      name: original.label, action: "Choose")
        let chord = ShortcutChord("v")
        try store.assign(chord, to: expected)
        let collector = InterfaceShortcuts()
        collector.beginTracking(menu, owner: path[0], store: store)
        let choice = try #require(collector.menuActions(in: menu, path: path).first)
        #expect(choice.target.id == expected.id)
        #expect(choice.target.title.hasSuffix("Remove Shortcut › Forward Delete — Choose"))
        #expect(item.keyEquivalent == chord.menuKey && item.keyEquivalentModifierMask == chord.modifierFlags)
    }

    @Test func sharedSettingsShortcutChoosesTheOriginalPresetInEachOpenPicker() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // Archived version 1 choice identifier from an untitled Settings popup.
        let archived = try #require(ShortcutTarget(id: "menu/QVVkaXQgU2V0dGluZ3Mg4oC6IENvbnRleHQgTWVudQ==/R29sZFdhdmUgUG9kY2FzdA==/Q2hvb3Nl"))
        let oldName = try #require(archived.title.components(separatedBy: " › ").last?.components(separatedBy: " — ").first)
        let existingName = "Default Podcast", keyboardName = "Default Podcast (Custom)", effectName = "Default Podcast (Custom) 2"
        let owner = "AUdit Settings", path = [owner, "Context Menu"]
        func oldChoice(_ name: String) -> String {
            ShortcutTarget(kind: ShortcutTarget.contextMenuKind(rootPath: path), context: path.joined(separator: " › "), name: name, action: "Choose").id
        }
        let u = ShortcutChord("u"), i = ShortcutChord("i")
        let old = ShortcutPreset(version: 1, name: oldName, bindings: [oldChoice(oldName): [u], oldChoice(existingName): [i]])
        let other = ShortcutPreset(version: 1, name: existingName, bindings: [:])
        struct Library: Encodable { let selected: String; let presets: [ShortcutPreset] }
        defaults.set(try JSONEncoder().encode(Library(selected: oldName, presets: [old, other])), forKey: "shortcutLibrary.v1")
        defaults.set([oldName: ["value": -9.0], existingName: ["value": 3.0], keyboardName: ["value": -5.0]], forKey: "effect.presets.Change Volume")
        let store = ShortcutStore(defaults: defaults)
        #expect(store.activeName == keyboardName)
        let router = InterfaceShortcuts(), receiver = PresetChoiceReceiver()
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 80, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func press(_ key: String, code: UInt16) -> Bool {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) else { return false }
            return router.handle(event, store: store, keyWindow: window)
        }
        for (scope, renamed) in [(PresetNameMigration.shortcuts, keyboardName), ("Change Volume", effectName), ("Echo", nil)] as [(String, String?)] {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for name in [renamed, existingName].compactMap({ $0 }) {
                let item = menu.addItem(withTitle: name, action: #selector(PresetChoiceReceiver.choose(_:)), keyEquivalent: "")
                item.setAccessibilityIdentifier(ShortcutTarget.presetChoice(name, in: scope).presetChoiceIdentifier)
                item.target = receiver
            }
            router.beginTracking(menu, owner: owner, store: store)
            receiver.selected = nil
            #expect(press("u", code: 32) == (renamed != nil))
            #expect(receiver.selected == renamed)
            if let renamed { #expect(menu.item(withTitle: renamed)?.keyEquivalent == "u") }
            if scope == "Change Volume" {
                #expect(EffectPreferences.initial(.basic(.gain), channels: 1, named: receiver.selected, defaults: defaults)["value"] == -9)
            }
            #expect(press("i", code: 34))
            #expect(receiver.selected == existingName)
            #expect(menu.item(withTitle: existingName)?.keyEquivalent == "i")
        }
        let reopened = ShortcutStore(defaults: defaults)
        #expect(try reopened.imported(JSONEncoder().encode(old)) == reopened.active)
    }
}

extension ShortcutCatalogueTests {
    @Test func factoryShortcutsShowScopedReviewControlsAndBindings() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        #expect(store.active == .factory)
        InterfaceShortcuts.shared.register(StagedEditsView.shortcutTargets)
        let content = ShortcutPreferences(store: store).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 620, height: 460))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        func search(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(search(in:)).first
        }
        let host = try #require(window.contentView)
        let field = try #require(search(in: host))
        try #require(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText(StagedEditsView.scope, replacementRange: .init(location: 0, length: 0))
        await Task.yield()
        try captureQualityWindow(window, name: "review-keys", appearance: .aqua)
        window.setContentSize(.init(width: 830, height: 640))
        try captureQualityWindow(window, name: "review-keys-dark", appearance: .darkAqua)
    }
}

extension ShortcutCatalogueTests {
    /// Use the live field editor and the same actions as a user binding.
    /// Choosing a conflicting name must leave the text available to correct.
    @Test func correctingAPresetNameKeepsTheDraftAndCopiesTheBindings() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let original = store.active
        let host = ShortcutSurface.hosting(ShortcutPresetCopy(store: store).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let router = InterfaceShortcuts()
        func control(_ name: String, action: String = "Activate") throws -> InterfaceShortcuts.Action {
            host.view.layoutSubtreeIfNeeded()
            // Text fields also expose a native context menu. Request Focus
            // explicitly to keep this check within the offscreen responder.
            let item = try #require(router.controls(in: window).first {
                $0.target.controlName == name && $0.target.controlAction == action
            }, "\(name)")
            #expect(SettingsControlShortcuts.targets.contains(item.target))
            return item
        }
        await Task.yield()
        #expect(try control("shortcuts.cancelCopy").enabled)
        #expect(try !control("shortcuts.copy").enabled)
        let input = try control("shortcuts.copyName", action: "Focus")
        _ = input.perform()
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("Default", replacementRange: .init(location: 0, length: 0))
        await Task.yield()
        #expect(try !control("shortcuts.copy").enabled)
        #expect(store.active == original)
        #expect(editor.string == "Default")
        window.setContentSize(host.view.fittingSize)
        try captureQualityWindow(window, name: "shortcut-copy-error", appearance: .darkAqua)
        editor.insertText("Interview", replacementRange: .init(location: 0, length: 7))
        await Task.yield()
        let copy = try control("shortcuts.copy")
        #expect(copy.enabled)
        window.setContentSize(host.view.fittingSize)
        try captureQualityWindow(window, name: "shortcut-copy", appearance: .aqua)
        _ = copy.perform()
        #expect(store.activeName == "Interview")
        #expect(store.active.bindings == original.bindings)
        #expect(!window.isVisible)
    }
}
