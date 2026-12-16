import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor
struct SettingsWindowTests {
    @Test func openingTrackSelectionPreferenceHasANamedActionThatChangesItsValue() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(SettingsPane.editing.rawValue, forKey: "lastSettingsPane")
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        // Look up the toggle by its stable control ID, then check the visible title separately. A label edit
        // should not invalidate existing shortcut assignments.
        let id = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "editing.selectAllTracksOnOpen", action: "Activate")
        let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == id })
        #expect(action.target.title.contains("Select all tracks when opening a project"))
        #expect(!defaults.bool(forKey: "timelineEditAllTracks"))
        #expect(action.perform())
        #expect(defaults.bool(forKey: "timelineEditAllTracks"))
    }

    @Test func removingOneShortcutFromTheCatalogueKeepsItsOtherKeys() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("d"), to: .playPause)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(ShortcutPreferences(store: store)))
        window.title = "Keyboard Shortcuts"
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 500, height: 380))
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.displayIfNeeded()
        try captureQualityWindow(window, name: "keyboard-shortcuts", appearance: .aqua)
        try captureQualityWindow(window, name: "keyboard-shortcuts-dark", appearance: .darkAqua)
        let commands = InterfaceShortcuts().controls(in: window)
        let target = ShortcutTarget(kind: "control", context: "Keyboard Shortcuts", name: "MenuButton (2) › D", action: "Choose")
        let removeD = try #require(commands.first { $0.target == target })
        #expect(removeD.perform())
        #expect(store.shortcuts(for: .playPause) == [.init("space")])
        #expect(!window.isVisible)
    }

    @Test func editingABindingInTheAssignmentSheetPreservesItsSiblings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let target = ShortcutTarget(.deleteSelection)
        let original = ShortcutChord("backspace")
        let host = ShortcutSurface.hosting(ShortcutAssignment(command: target, original: original, store: store))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        host.view.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts()
        let recorder = try #require(controls.controls(in: window).first { $0.target.title.contains("Record Shortcut") && $0.target.title.hasSuffix("Activate") })
        _ = recorder.perform()
        try #require((window.firstResponder as? ShortcutCapture.CaptureButton)?.recording == true)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2))
        #expect(controls.handle(event, store: store, keyWindow: window))
        host.view.layoutSubtreeIfNeeded()
        let save = try #require(controls.controls(in: window).first { $0.target.title.contains("Save Change") })
        #expect(save.perform())
        #expect(store.shortcuts(for: target) == [.init("d"), .init("delete")])
        #expect(!window.isVisible)
    }

    @Test func recordingANewSlowPlaybackTriggerKeepsItsHeldKey() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let target = ShortcutTarget(.playSlowForward)
        let original = ShortcutChord("l", heldKey: "k")
        let content = ShortcutAssignment(command: target, original: original, store: store)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = ShortcutSurface.hosting(content, sizing: [])
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 240))
        host.view.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts()
        let recorder = try #require(controls.controls(in: window).first { $0.target.title.contains("Record Shortcut") && $0.target.title.hasSuffix("Activate") })
        _ = recorder.perform()
        try #require((window.firstResponder as? ShortcutCapture.CaptureButton)?.recording == true)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2))
        try #require(controls.handle(event, store: store, keyWindow: window))
        host.view.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            for (width, appearance, name) in [(520.0, NSAppearance.Name.aqua, "light"), (720.0, .darkAqua, "wide-dark")] {
                window.setContentSize(.init(width: width, height: 240))
                window.appearance = NSAppearance(named: appearance)
                await Task.yield()
                try captureQualityWindow(window, name: "slow-playback-binding-" + name, appearance: appearance)
            }
        }
        let save = try #require(controls.controls(in: window).first { $0.target.title.contains("Save Change") })
        try #require(save.perform())
        #expect(store.shortcuts(for: target) == [.init("d", heldKey: "k")])
        #expect(!window.isVisible)
    }

    @Test func existingPaneShortcutActivatesItsSidebarItem() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        let id = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "rectangle.split.3x1", action: "Activate")
        let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == id })
        #expect(action.perform())
        #expect(settings.selectedPane == .display)
    }

    @Test func selectingAPaneFromTheSidebarRestoresItInTheNextWindow() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        #expect(window.title == "Editing")
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        let transport = try #require(controls.first { $0.target == ShortcutTarget(kind: "control", context: "AUdit Settings",
                                                                                  name: "settings.transport", action: "Activate") })
        #expect(transport.perform())
        #expect(window.title == "Playback")
        #expect(window.identifier?.rawValue == "AUdit.Surface.AUdit Settings")
        #expect(SettingsWindowController(defaults: defaults).selectedPane == .transport)
    }
}

extension SettingsWindowTests {
    @Test(arguments: [false, true])
    func playbackChannelPickerIsAssignableBeforeEitherSettingsWindowOpens(_ forProject: Bool) throws {
        let scope = forProject ? "Project Settings" : "AUdit Settings"
        let target = ShortcutTarget(kind: "control", context: scope, name: PlaybackChannelMode.key, action: "Activate")
        let router = InterfaceShortcuts()
        router.register(SettingsReviewShortcuts.targets)
        #expect(router.known.contains(target))

        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(SettingsPane.devices.rawValue, forKey: "lastSettingsPane")
        let project = forProject ? ProjectPreferences(application: defaults, suite: suite) : nil
        let settings = SettingsWindowController(defaults: project?.defaults ?? defaults, project: project)
        let window = try #require(settings.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(settings.selectedPane == .devices)
        #expect(router.controls(in: window).contains { $0.target == target && $0.enabled })
    }

    @Test func sharedGroupUsesItsProjectButtonAndKeepsOldPickerBindingsDistinct() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(SettingsPane.general.rawValue, forKey: "lastSettingsPane")
        let project = ProjectPreferences(application: defaults, suite: suite)
        let router = InterfaceShortcuts()
        router.register(SettingsReviewShortcuts.targets)
        func button(_ name: String) -> ShortcutTarget {
            ShortcutTarget(kind: "control", context: "Project Settings", name: name, action: "Activate")
        }
        let link = button("launchAction")
        #expect(router.known.contains(link))
        let settings = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(settings.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = router.controls(in: window)
        let open = try #require(InterfaceShortcuts.match([button("PopUpButton")], in: controls))
        #expect(open.target == link && open.enabled)
        let focus = try #require(InterfaceShortcuts.match([button("PopUpButton (2)")], in: controls))
        #expect(focus.target == button("initialEditorFocus"))
    }

    @Test func olderSettingsBindingStillChangesTheVisibleSwitch() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        defaults.set(SettingsPane.editing.rawValue, forKey: "lastSettingsPane")
        defaults.set(true, forKey: "closeGapAfterDelete")
        let original = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "Switch", action: "Activate")
        try store.assign(.init("q"), to: original, replacingConflict: true)
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts()
        let availability = ShortcutAvailability(windows: [window], editor: nil, menus: nil, router: router)
        #expect(availability.reason(original) == nil)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                                 isARepeat: false, keyCode: 12))
        #expect(router.handle(event, store: store, keyWindow: window))
        #expect(!defaults.bool(forKey: "closeGapAfterDelete"))
        #expect(!defaults.bool(forKey: "classicMouse"))
    }

    @Test func unavailableShortcutIncludesTheDisabledControlsHelp() throws {
        let button = NSButton(title: "Remove", target: nil, action: nil)
        button.setAccessibilityIdentifier("remove")
        button.isEnabled = false
        button.setAccessibilityHelp("Select a marker first.")
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Test Markers"
        window.contentView?.addSubview(button)
        button.sizeToFit()
        let router = InterfaceShortcuts()
        let target = ShortcutTarget(kind: "control", context: router.context(for: window), name: "remove", action: "Activate")
        let availability = ShortcutAvailability(windows: [window], editor: nil, menus: nil, router: router)
        #expect(availability.reason(target) == "Select a marker first.")
        let action = try #require(InterfaceShortcuts.match([target], in: router.controls(in: window)))
        #expect(!action.perform())
    }

    @Test(arguments: [false, true])
    func directShortcutRevealsAnUnopenedSettingWithoutChangingIt(_ custom: Bool) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        router.register(SettingsReviewShortcuts.targets)
        if custom { defaults.set(0.75, forKey: "sample.jump") }
        let name = "search.sample.jump"
        let target = ShortcutTarget(kind: "control", context: "AUdit Settings", name: name, action: "Activate")
        #expect(router.known.contains(target))
        #expect(!router.known.contains(ShortcutTarget(kind: "control", context: "Project Settings",
                                                      name: "search.shortcutLibrary.v1", action: "Activate")))
        try store.assign(.init("q"), to: target, replacingConflict: true)
        defaults.set(SettingsPane.general.rawValue, forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                               isARepeat: false, keyCode: 12))
        #expect(router.handle(event, store: store, keyWindow: window))
        await controller.navigation.revealTask?.value
        #expect(controller.selectedPane == .editing)
        #expect(controller.navigation.reveal?.key == "sample.jump")
        // AppStorage registers a fallback when SwiftUI builds the pane.
        // Only a value written to the persistent domain is an edit.
        let saved = defaults.persistentDomain(forName: suite)?["sample.jump"] as? Double
        #expect(saved == (custom ? 0.75 : nil))
        let controls = router.controls(in: window)
        let field = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "sample.jump", action: "Focus")
        #expect(controls.contains { $0.target == field } && router.known.contains(field))
    }
}

extension SettingsWindowTests {
    /// A layout pass alone does not reproduce AppKit's deferred window updates.
    /// Render the content, then release the owner just as a completed test does.
    @Test func renderedWindowsAreReleasedAfterTheirOwnerCloses() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let windows = NSHashTable<NSWindow>.weakObjects()
        for _ in 0..<3 {
            let controller = SettingsWindowController(defaults: defaults)
            let window = try #require(controller.window)
            defer { controller.close() }
            windows.add(window)
            let view = try #require(window.contentView)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }

        // The last display update can outlive close(). Wait for actual
        // release, without depending on how many event turns the host needs.
        let deadline = ContinuousClock.now + .seconds(5)
        while windows.anyObject != nil, ContinuousClock.now < deadline {
            try Task.checkCancellation()
            await withCheckedContinuation { continuation in
                RunLoop.main.perform { continuation.resume() }
            }
        }
        #expect(windows.allObjects.isEmpty)
    }
}
