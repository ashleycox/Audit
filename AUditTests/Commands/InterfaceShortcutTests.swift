import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct InterfaceShortcutTests {
    @Test func nativeMenuEquivalentsFollowPresetRemovalReplacementAndReset() throws {
        let domain = "NativeMenuShortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        // Installing the test menu replaces process-wide AppKit and application references. Restore them
        // afterward so other tests retain their own menu state.
        let originalBar = NSApp.mainMenu, originalWindows = NSApp.windowsMenu, originalHelp = NSApp.helpMenu, originalServices = NSApp.servicesMenu
        let originalActions = ApplicationActions.auxiliaryMenus
        defer {
            ApplicationActions.auxiliaryMenus = originalActions
            NSApp.mainMenu = originalBar
            NSApp.windowsMenu = originalWindows
            NSApp.helpMenu = originalHelp
            NSApp.servicesMenu = originalServices
        }
        let menus = ApplicationMenus(shortcuts: store)
        menus.install()
        let bar = try #require(NSApp.mainMenu)
        let actions = InterfaceShortcuts.shared.menuActions(in: bar, path: [])
        let alternate = try #require((13...20).map { ShortcutChord("f" + String($0)) }.first { !ShortcutStore.isReserved($0) })
        for native in NativeMenuShortcut.allCases {
            let item = try #require(bar.items.compactMap(\.submenu).flatMap(\.items).first { $0.action == native.selector })
            #expect(actions.contains { $0.target == native.target })
            #expect(item.keyEquivalent == native.factoryChord.menuKey)
            #expect(item.keyEquivalentModifierMask == native.factoryChord.modifierFlags)
            store.remove(native.factoryChord, from: native.target)
            #expect(item.keyEquivalent.isEmpty)
            #expect(item.action == native.selector)
            try store.assign(alternate, to: native.target)
            #expect(item.keyEquivalent == alternate.menuKey)
            try store.assign(native.factoryChord, to: native.target)
            #expect(item.keyEquivalent == native.factoryChord.menuKey)
            store.remove(native.factoryChord, from: native.target)
            store.remove(alternate, from: native.target)
            try store.assign(.init("v"), to: native.target)
            #expect(item.keyEquivalent.isEmpty)
            store.select("Default")
            #expect(item.keyEquivalent == native.factoryChord.menuKey)
            #expect(item.action == native.selector)
        }
        let minimise = NativeMenuShortcut.minimise
        store.remove(minimise.factoryChord, from: minimise.target)
        let reopened = ApplicationMenus(shortcuts: ShortcutStore(defaults: defaults))
        reopened.install()
        let restoredItem = try #require(NSApp.windowsMenu?.items.first { $0.action == minimise.selector })
        #expect(restoredItem.keyEquivalent.isEmpty)
    }

    @Test func functionKeysReachGlobalCommandsFromAFieldAndPrintableKeysStayInTheField() throws {
        let domain = "ShortcutRouting." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 160, height: 28))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        _ = window.makeFirstResponder(field)
        #expect(window.firstResponder is NSTextView)
        let function = try #require((13...20).map { ShortcutChord("f" + String($0)) }.first { !ShortcutStore.isReserved($0) })
        try store.assign(function, to: .showShortcuts)
        try store.assign(.init("v"), to: .showShortcuts)
        var calls: [EditorCommand] = []
        func send(_ chord: ShortcutChord, code: UInt16) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey,
                isARepeat: false, keyCode: code))
            return router.handle(event, store: store, keyWindow: window) { command in calls.append(command); return true }
        }
        let code = try #require(ShortcutChord.specialKeys.first { $0.name == function.key }?.code)
        #expect(try send(function, code: code))
        #expect(try !send(.init("v"), code: 9))
        #expect(try !send(.init("a", .command), code: 0))
        #expect(try !send(.init("f5"), code: 96))
        _ = window.makeFirstResponder(nil)
        #expect(try send(.init("v"), code: 9))
        #expect(calls == [.showShortcuts, .showShortcuts])
    }

    @Test func contextualMenuChordsFollowTheirRootAcrossSubmenusAndMigrateEarlierPresets() throws {
        let domain = "ShortcutMenu." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        let first = NSMenu(title: "Actions")
        let second = NSMenu(title: "Actions")
        let title = "Select"
        let old = ShortcutTarget(kind: "menu", context: "Waveform › Actions", name: title, action: "Choose")
        let chord = try #require((13...20).map { ShortcutChord("f" + String($0)) }.first { !ShortcutStore.isReserved($0) })
        try store.assign(chord, to: old)
        let legacy = try store.exportData()
        let firstReceiver = PickerReceiver(), secondReceiver = PickerReceiver()
        for (menu, receiver) in [(first, firstReceiver), (second, secondReceiver)] {
            _ = menu.addItem(withTitle: title, action: #selector(PickerReceiver.changed(_:)), keyEquivalent: "")
            menu.items[0].target = receiver
        }
        let nested = NSMenu(title: "Choices")
        let heading = first.addItem(withTitle: nested.title, action: nil, keyEquivalent: "")
        heading.submenu = nested
        _ = nested.addItem(withTitle: "Toggle", action: #selector(PickerReceiver.changed(_:)), keyEquivalent: "")
        router.beginTracking(first, owner: "Waveform", store: store)
        router.beginTracking(second, owner: "Track", store: store)
        let waveform = try #require(router.known.first { $0.title == old.title })
        let track = try #require(router.known.first { $0.title == "Track › Actions › Select — Choose" })
        let toggle = try #require(router.known.first { $0.title.hasSuffix("Toggle — Choose") })
        #expect(waveform.previousMenuID == old.id)
        #expect(store.shortcuts(for: waveform) == [chord])
        #expect(first.items[0].keyEquivalent == chord.menuKey)
        #expect(store.active.bindings[old.id] == nil)
        #expect(try store.imported(legacy).bindings[waveform.id] == [chord])
        #expect(throws: ShortcutIssue.self) { try store.assign(chord, to: toggle) }
        try store.assign(chord, to: track)
        let restored = try store.imported(store.exportData())
        #expect(restored == store.active)
        #expect(ShortcutStore(defaults: defaults).targets(for: chord).count == 2)
        #expect(store.conflicts(chord, with: .init(.showSettings)).count == 2)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let code = try #require(ShortcutChord.specialKeys.first { $0.name == chord.key }?.code)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: code))
        #expect(router.handle(event, store: store, keyWindow: window))
        #expect(secondReceiver.selections == 1 && firstReceiver.selections == 0)
        router.beginTracking(first, owner: "Waveform", store: store)
        #expect(router.handle(event, store: store, keyWindow: window))
        #expect(firstReceiver.selections == 1 && secondReceiver.selections == 1)
    }

    @Test func globalCommandsAndMenuItemsWorkAfterTheLastWindowCloses() throws {
        let domain = "WindowlessShortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        let bar = NSMenu()
        let heading = bar.addItem(withTitle: "Utility", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: heading.title)
        heading.submenu = menu
        let receiver = PickerReceiver()
        let item = menu.addItem(withTitle: "Check", action: #selector(PickerReceiver.changed(_:)), keyEquivalent: "")
        item.target = receiver
        let previous = NSApp.mainMenu
        NSApp.mainMenu = bar
        defer { NSApp.mainMenu = previous }
        let target = try #require(router.menuActions(in: bar, path: []).first { $0.target.title.hasSuffix("Check — Choose") }?.target)
        try store.assign(.init("v"), to: .newSound)
        try store.assign(.init("d"), to: target)
        var calls: [EditorCommand] = []
        func send(_ key: String, code: UInt16) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            return router.handle(event, store: store, keyWindow: nil) { command in calls.append(command); return true }
        }
        #expect(try send("v", code: 9))
        #expect(try send("d", code: 2))
        #expect(try !send("j", code: 38))
        #expect(calls == [.newSound])
        #expect(receiver.selections == 1)
    }

    @Test func appKitAndSwiftUIControlsCanRunThroughTheSamePreset() async throws {
        var pressed = 0
        let view = VStack {
            Button("Preview Signal") { pressed += 1 }
            // Use a distinct hit count for the disabled control. A shortcut that calls its action without
            // honoring the hosted view's enabled state will be visible in the count.
            Button("Unavailable") { pressed += 10 }.disabled(true)
            TextField("Cue name", text: .constant(""))
        }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.setContentSize(NSSize(width: 440, height: 240))
        window.title = "Test Effect"
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        func previewAction(in actions: [InterfaceShortcuts.Action]) -> InterfaceShortcuts.Action? {
            actions.first { $0.target.title.contains("Preview Signal") && $0.target.title.contains("Activate") }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        var actions = InterfaceShortcuts.shared.controls(in: window)
        while previewAction(in: actions) == nil && ContinuousClock.now < deadline {
            // SwiftUI publishes its accessibility children after presenting the hosted window.
            try await Task.sleep(for: .milliseconds(20))
            actions = InterfaceShortcuts.shared.controls(in: window)
        }
        let preview = try #require(previewAction(in: actions), "Discovered \(actions.map(\.target.title))")
        #expect(preview.perform())
        #expect(pressed == 1)
        let disabled = try #require(actions.first { $0.target.title.contains("Unavailable") })
        #expect(!disabled.perform())
        let field = try #require(actions.first { $0.target.title.contains("Focus") && $0.target.title.contains("Cue name") })
        #expect(field.perform())
        #expect(window.firstResponder is NSTextView || window.firstResponder is NSTextField)
        let suite = "InterfaceShortcutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = ShortcutStore(defaults: defaults)
        let binding = try #require(["g","b","8","7"].map { ShortcutChord($0, [.option, .command, .shift]) }.first { !ShortcutStore.isReserved($0) })
        try library.assign(binding, to: preview.target)
        _ = window.makeFirstResponder(nil)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: binding.modifierFlags,
                                                  timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                  characters: binding.key, charactersIgnoringModifiers: binding.key,
                                                  isARepeat: false, keyCode: 5))
        #expect(InterfaceShortcuts.shared.handle(event, store: library))
        #expect(pressed == 2)
        #expect(throws: ShortcutIssue.self) { try library.assign(binding, to: field.target) }
        let other = ShortcutTarget(kind: "control", context: "Another Sheet", name: "Start", action: "Activate")
        try library.assign(binding, to: other)
        #expect(library.targets(for: binding).count == 2)
        #expect(library.conflicts(binding, with: .init(.newSound)).count == 2)
        #expect(library.conflicts(binding, with: .init(.readPosition)).isEmpty)
        try library.assign(ShortcutChord("space"), to: preview.target)
        #expect(library.command(for: ShortcutChord("space")) == .playPause)
        let restored = try library.imported(library.exportData())
        #expect(restored == library.active)
        let reloaded = ShortcutStore(defaults: defaults)
        #expect(reloaded.targets(for: binding).contains(preview.target))
    }

    @Test func pickerChoiceWorksWithItsMenuClosedAndHonoursDisabledState() throws {
        let picker = NSPopUpButton(frame: NSRect(x: 8, y: 8, width: 140, height: 30), pullsDown: false)
        picker.addItems(withTitles: ["Peak", "Root mean square"])
        picker.setAccessibilityLabel("Meter style")
        let receiver = PickerReceiver()
        picker.target = receiver
        picker.action = #selector(PickerReceiver.changed(_:))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 180, height: 70), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(picker)
        defer { window.close() }
        let action = try #require(InterfaceShortcuts.shared.controls(in: window).first { $0.target.title.contains("Root mean square") && $0.target.title.hasSuffix("Choose") })
        #expect(action.perform())
        #expect(picker.indexOfSelectedItem == 1 && receiver.selections == 1)
        picker.isEnabled = false
        #expect(!action.perform())
    }

    private final class PickerReceiver: NSObject {
        var selections = 0
        @objc func changed(_ sender: Any?) { selections += 1 }
    }

    @Test func menuHeadingsArePortableShortcutTargetsAndRespectValidation() throws {
        let bar = NSMenu()
        bar.autoenablesItems = false
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        bar.addItem(file)
        let menu = NSMenu(title: "File")
        file.submenu = menu
        menu.autoenablesItems = false
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        menu.addItem(recent)
        recent.submenu = NSMenu(title: recent.title)
        // Include nested menus in the miniature menu bar so their heading targets can be discovered and
        // resolved through the same portable identifiers as top-level headings.
        let headings = InterfaceShortcuts.shared.menuActions(in: bar, path: [])
        let topLevel = try #require(headings.first { $0.target.title == "Menu Bar › File — Open Menu" })
        let nested = try #require(headings.first { $0.target.title == "File › Open Recent — Open Menu" })
        #expect(ShortcutTarget(id: topLevel.target.id) == topLevel.target)
        #expect(ShortcutTarget(id: nested.target.id) == nested.target)
        recent.isEnabled = false
        #expect(!nested.perform())
        file.isHidden = true
        #expect(!topLevel.perform())
    }

    @Test func effectsMenuSeparatesTrackSetupFromProcessingSelectedSamples() throws {
        let previous = NSApp.mainMenu
        let doc = SoundDocument()
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        window.makeKeyAndOrderFront(nil)
        defer { doc.close(); NSApp.mainMenu = previous }
        let menus = ApplicationMenus(keyWindow: { window })
        menus.install()
        window.makeMain()
        window.makeKey()
        let effects = try #require(NSApp.mainMenu?.item(withTitle: "Effects")?.submenu)
        func entries(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.filter { !$0.isSeparatorItem }.flatMap { item in [item] + (item.submenu.map(entries) ?? []) }
        }
        menus.menuNeedsUpdate(effects)
        // A new sound can be set up with track inserts before recording.
        // Compare every item, including submenu headings, to catch any
        // enabled processor hidden behind a disabled category.
        let empty = entries(effects).filter(\.isEnabled).map(\.title)
        #expect(empty == [EditorCommand.trackEffects.title, EditorCommand.effectSettings.title])
        let editor = try #require(doc.session)
        #expect(editor.canPerform(.record))
        #expect(editor.canPerform(.insertSilence))
        editor.insertSilence(seconds: 0.01)
        menus.menuNeedsUpdate(effects)
        #expect(editor.canPerform(.changeVolume))
        #expect(effects.item(withTitle: EditorCommand.changeVolume.title)?.isEnabled == true)
        editor.select(1..<1)
        menus.menuNeedsUpdate(effects)
        // The rack can be set up on the whole sound at a collapsed cursor.
        let collapsed = entries(effects).filter(\.isEnabled).map(\.title)
        #expect(collapsed == [
            EditorCommand.effectsRack.title, EditorCommand.trackEffects.title, EditorCommand.effectSettings.title
        ])
    }
}
