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
        #expect(window.title == "Transport")
        #expect(window.identifier?.rawValue == "AUdit.Surface.AUdit Settings")
        #expect(SettingsWindowController(defaults: defaults).selectedPane == .transport)
    }
}
