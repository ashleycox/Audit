import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SystemVoiceSettingsTests {
    @Test func managementShortcutOpensReadAndSpeakFromTheVoiceControls() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var opened: [URL] = []
        let fields = Form { SpeechGeneratorFields(options: .constant(.init()), defaults: defaults) }
            // Intercept the URL in the hosting view so the test checks the assigned control's destination without
            // bringing System Settings to the foreground.
            .environment(\.openURL, OpenURLAction { url in
                opened.append(url)
                return .handled
            })
            .shortcutScope("Generate Text to Speech")
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(fields))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 460, height: 390))
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts()
        let action = try #require(controls.controls(in: window).first {
            $0.target.title.hasSuffix("Manage System Voices… — Activate")
        })
        let chord = ShortcutChord("v", [.command, .option])
        let store = ShortcutStore(defaults: defaults)
        try store.assign(chord, to: action.target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        #expect(controls.handle(event, store: store, keyWindow: window))
        #expect(opened.map(\.absoluteString) == ["x-apple.systempreferences:com.apple.Accessibility-Settings.extension?TextToSpeech"])
    }

    @Test func macOSRoutesTheReadAndSpeakLinkToSystemSettings() throws {
        let handler = try #require(NSWorkspace.shared.urlForApplication(toOpen: SystemVoiceSettingsButton.readAndSpeak))
        let settings = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences"))
        #expect(handler.resolvingSymlinksInPath() == settings.resolvingSymlinksInPath())
    }

    @Test func returningToAUditNotifiesOpenVoicePickersToReload() async {
        _ = await SpeechVoiceCatalog.available()
        await confirmation("The voice catalogue requests a refresh") { refreshed in
            let center = NotificationCenter.default
            let token = center.addObserver(forName: SpeechVoiceCatalog.didChange, object: nil, queue: nil) { _ in
                refreshed()
            }
            defer { center.removeObserver(token) }
            center.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        }
    }
}
