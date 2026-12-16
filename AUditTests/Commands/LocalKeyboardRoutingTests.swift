import AppKit
import AVFAudio
import Testing
@testable import AUdit

@MainActor struct LocalKeyboardRoutingTests {
    @Test func singleKeysCanBeAssignedAndReloaded() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = ShortcutStore(defaults: defaults)
        let expected: [(String, EditorCommand)] = [("d", .deleteSelection), ("g", .markStart),
                                                   ("t", .markFinish), ("/", .seekForward)]
        for (key, command) in expected { try store.assign(ShortcutChord(key), to: command) }
        let reloaded = ShortcutStore(defaults: defaults)
        for (key, command) in expected { #expect(reloaded.command(for: ShortcutChord(key)) == command) }
    }

    @Test func modifiedSymbolsUseThePrintedCharacterOnlyWhenTheExactBindingIsFree() throws {
        func key(_ glyph: String, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: glyph, charactersIgnoringModifiers: "/",
                                         isARepeat: false, keyCode: 44))
        }
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = ShortcutStore(defaults: defaults)
        let printed = ShortcutChord("?")
        let event = try key("?", .shift)
        let exact = try #require(ShortcutChord(event: event))
        #expect(ShortcutChord.producedGlyph(in: event) == printed)
        #expect(try ShortcutChord.producedGlyph(in: key("/", [.shift, .option])) == ShortcutChord("/"))
        #expect(try ShortcutChord.producedGlyph(in: key("£", .option)) == ShortcutChord("£"))
        for protected: NSEvent.ModifierFlags in [[.shift, .control], [.option, .command], [.shift, .function], []] {
            #expect(try ShortcutChord.producedGlyph(in: key("?", protected)) == nil)
        }
        #expect(try ShortcutChord.producedGlyph(in: key("É", .shift)) == nil)
        #expect(try ShortcutChord.producedGlyph(in: key("??", .shift)) == nil)

        try store.applyImported(ShortcutPreset(name: "Symbols", bindings: [:]))
        try store.assign(printed, to: .readPosition)
        #expect(store.command(for: event) == .readPosition)
        let control = ShortcutTarget(kind: "control", context: "Waveform", name: "Gain", action: "Activate")
        // Reserve the physical chord with a control action before assigning it to a command. The printed
        // character fallback must stay suppressed even when the exact match is outside the command list.
        try store.assign(exact, to: control)
        #expect(store.matchingTargets(for: exact, event: event) == [control])
        #expect(store.command(for: event) == nil)
        try store.assign(exact, to: .markFinish, replacingConflict: true)
        #expect(store.command(for: event) == .markFinish)
    }

    @Test func recorderOffersTheExactChordAndLayoutSymbol() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 180, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let capture = ShortcutCapture.CaptureButton(frame: .zero)
        window.contentView?.addSubview(capture)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "£", charactersIgnoringModifiers: "3", isARepeat: false, keyCode: 20))
        var captured: ShortcutChord?
        var symbol: ShortcutChord?
        capture.received = { captured = $0; symbol = $1 }
        capture.start()
        #expect(InterfaceShortcuts.shared.handle(event, keyWindow: window))
        #expect(captured == ShortcutChord(event: event))
        #expect(symbol == ShortcutChord("£"))
        #expect(!capture.recording)
    }

    @Test func previewShortcutSurvivesAChangeInButtonTitle() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let button = NSButton(title: "Preview", target: nil, action: nil)
        button.frame = NSRect(x: 10, y: 10, width: 140, height: 30)
        button.setAccessibilityIdentifier("effect.preview")
        window.contentView?.addSubview(button)
        func target(named title: String) throws -> ShortcutTarget {
            try #require(InterfaceShortcuts.shared.controls(in: window).first {
                $0.target.title.contains(title) && $0.target.title.hasSuffix("Activate")
            }?.target)
        }
        let original = try target(named: "Preview")
        button.title = "Stop Preview"
        let updated = try target(named: "Stop Preview")
        #expect(updated.id == original.id)
    }

    @Test(arguments: [false, true])
    func waveformEditingAndTextEntryUseTheFocusedResponder(customKeys: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "closeGapAfterDelete")
        defaults.set(false, forKey: "snapMarkersToZero")
        let store = ShortcutStore(defaults: defaults)
        if customKeys {
            try store.assign(.init("d"), to: .deleteSelection)
            try store.assign(.init("g"), to: .markStart)
            try store.assign(.init("t"), to: .markFinish)
            try store.assign(.init("/"), to: .seekForward)
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "Keyboard \(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let samples = (0..<4_800).map { Float($0) / 8_192 }
        try AudioFiles.write(AudioClip(samples: [samples], sampleRate: 48_000), to: url, encoding: .wave)
        let source = try AudioFiles.read(url)
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: source, displayName: "Keyboard", speech: silent, defaults: defaults)
        defer { session.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let waveform = WaveformInput(frame: NSRect(x: 0, y: 0, width: 480, height: 146))
        waveform.session = session
        waveform.shortcuts = store
        window.contentView?.addSubview(waveform)
        let text = NSTextView(frame: NSRect(x: 10, y: 150, width: 220, height: 26))
        window.contentView?.addSubview(text)

        let router = InterfaceShortcuts()
        func press(_ key: (UInt16, String)) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: key.1, charactersIgnoringModifiers: key.1,
                isARepeat: false, keyCode: key.0))
            let handled = router.handle(event, store: store, keyWindow: window) { _ in
                Issue.record("A focused responder's key reached an application command.")
                return true
            }
            if !handled { try #require(window.firstResponder).keyDown(with: event) }
        }
        let seek: (UInt16, String) = customKeys ? (44, "/") : (124, "\u{F703}")
        let start: (UInt16, String) = customKeys ? (5, "g") : (34, "i")
        let finish: (UInt16, String) = customKeys ? (17, "t") : (31, "o")
        let delete: (UInt16, String) = customKeys ? (2, "d") : (117, "\u{F728}")

        try #require(window.makeFirstResponder(waveform))
        session.perform(.pause)
        try press(seek)
        #expect(session.position == 480)
        try press(start)
        try press(seek)
        #expect(session.position == 960)
        try press(finish)
        #expect(session.selection == 480..<960)
        undo.beginUndoGrouping()
        try press(delete)
        undo.endUndoGrouping()
        #expect(session.selection == 480..<480 && session.position == 480)
        #expect(session.transportLabel == "Paused")
        #expect(window.firstResponder === waveform)
        try AudioFiles.write(session.clip, to: url, encoding: .wave)
        let saved = try AudioFiles.read(url)
        #expect(saved.frameCount == 4_320)
        #expect(saved.samples(channel: 0, in: 0..<4_320) == Array(samples[..<480]) + samples[960...])

        try #require(window.makeFirstResponder(text))
        if customKeys {
            for key in [delete, start, finish, seek] { try press(key) }
            #expect(text.string == "dgt/")
        } else {
            try press(start)
            try press((38, "j"))
            #expect(text.string == "ij")
        }
        #expect(session.position == 480 && session.clip.frameCount == 4_320)
        session.perform(.undo)
        try AudioFiles.write(session.clip, to: url, encoding: .wave)
        let restored = try AudioFiles.read(url)
        #expect(restored.frameCount == source.frameCount)
        #expect(restored.samples(channel: 0, in: 0..<4_800) == samples)
        #expect(!window.isVisible)
    }

    @Test(arguments: [false, true], [false, true])
    func heldSlowPlaybackUsesTheDirectionAndPausesOnEitherRelease(forward: Bool, releasePrefix: Bool) throws {
        let fixture = try WaveformKeyboard()
        defer { fixture.close() }
        // Deliver the held prefix by physical key code before the direction. Neither a prefix alone nor a
        // key-up on either half should leave playback running.
        let prefix: (UInt16, String) = (40, "k")
        let direction: (UInt16, String) = forward ? (37, "l") : (38, "j")
        fixture.session.seek(to: 4_000)
        try fixture.deliver(.keyDown, prefix)
        #expect(!fixture.playback.isRunning)
        try fixture.deliver(.keyDown, direction)
        #expect(fixture.playback.isRunning && fixture.playback.start == 4_000)
        #expect(fixture.playback.rate == (forward ? 0.5 : -0.5))
        fixture.playback.eventFrame = 3_999
        try fixture.deliver(.keyDown, direction, repeated: true)
        #expect(fixture.playback.start == 4_000)
        try fixture.deliver(.keyUp, releasePrefix ? prefix : direction, modifiers: .shift)
        #expect(!fixture.playback.isRunning && fixture.session.transportLabel == "Paused")
        #expect(fixture.session.position == 3_999)
        try fixture.deliver(.keyUp, releasePrefix ? direction : prefix)
        #expect(!fixture.playback.isRunning)
    }

    @Test func tappingTheSharedKKeyStartsNormalPlaybackOnRelease() throws {
        let fixture = try WaveformKeyboard()
        defer { fixture.close() }
        try fixture.deliver(.keyDown, (40, "k"))
        #expect(!fixture.playback.isRunning)
        try fixture.deliver(.keyUp, (40, "k"))
        #expect(fixture.playback.isRunning && fixture.playback.rate == 1)
    }

    @Test func tappingKDuringPlaybackUsesTheFrameAtRelease() throws {
        let fixture = try WaveformKeyboard()
        defer { fixture.close() }
        fixture.session.perform(.play)
        let start = ProcessInfo.processInfo.systemUptime
        try fixture.deliver(.keyDown, (40, "k"), timestamp: start)
        #expect(fixture.playback.sampledHostTime == nil)
        fixture.playback.eventFrame = 4_000
        let release = start + 0.5
        try fixture.deliver(.keyUp, (40, "k"), timestamp: release)
        #expect(fixture.playback.sampledHostTime == AVAudioTime.hostTime(forSeconds: release))
        #expect(fixture.playback.start == 4_000 && fixture.playback.rate == 1)
    }

    @Test func slowPlaybackStopsWhenTheEditorLosesFocusAndTextReceivesBothLetters() throws {
        let fixture = try WaveformKeyboard()
        defer { fixture.close() }
        try fixture.deliver(.keyDown, (40, "k"))
        try fixture.deliver(.keyDown, (37, "l"))
        #expect(fixture.playback.isRunning)
        // Move first responder while the chord is held. Winding should stop on the focus change, and the next
        // pair of printable keys belongs to text entry.
        try #require(fixture.window.makeFirstResponder(fixture.text))
        #expect(!fixture.playback.isRunning)
        try fixture.deliver(.keyUp, (40, "k"))
        try fixture.deliver(.keyUp, (37, "l"))
        try fixture.deliver(.keyDown, (40, "k"))
        try fixture.deliver(.keyDown, (37, "l"))
        #expect(fixture.text.string == "kl")
        #expect(!fixture.playback.isRunning)
    }

    @Test func arrowsZoomTheFocusedWaveformAndMoveTheCaretInText() throws {
        let fixture = try WaveformKeyboard()
        defer { fixture.close() }
        let up: (UInt16, String) = (126, "\u{F700}")
        let down: (UInt16, String) = (125, "\u{F701}")
        let original = fixture.session.visibleRange
        try fixture.deliver(.keyDown, up)
        #expect(fixture.session.visibleRange.count == original.count / 2)
        try fixture.deliver(.keyDown, down)
        #expect(fixture.session.visibleRange == original)
        fixture.text.string = "a\nb"
        fixture.text.setSelectedRange(NSRange(location: 2, length: 0))
        try #require(fixture.window.makeFirstResponder(fixture.text))
        try fixture.deliver(.keyDown, up)
        #expect(fixture.text.selectedRange().location == 0)
        try fixture.deliver(.keyDown, down)
        #expect(fixture.text.selectedRange().location == 2)
        #expect(fixture.session.visibleRange == original)
    }

    @MainActor private struct WaveformKeyboard {
        let suite = UUID().uuidString
        let defaults: UserDefaults
        let store: ShortcutStore
        let playback = SilentPlayback()
        let session: EditorSession
        let router = InterfaceShortcuts()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                              styleMask: [], backing: .buffered, defer: true)
        let text = NSTextView(frame: NSRect(x: 10, y: 150, width: 220, height: 40))

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            store = ShortcutStore(defaults: defaults)
            let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
            let clip = try AudioClip.silence(frames: 8_000, sampleRate: 8_000, channels: 1)
            session = EditorSession(clip: clip, displayName: "Local keyboard", speech: speech, defaults: defaults, audio: playback)
            window.isReleasedWhenClosed = false
            let waveform = WaveformInput(frame: NSRect(x: 0, y: 0, width: 480, height: 146))
            waveform.session = session
            waveform.shortcuts = store
            window.contentView?.addSubview(waveform)
            window.contentView?.addSubview(text)
            try #require(window.makeFirstResponder(waveform))
        }

        func deliver(_ type: NSEvent.EventType, _ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [],
                     repeated: Bool = false, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: timestamp, windowNumber: window.windowNumber, context: nil,
                characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: repeated, keyCode: key.0))
            if !router.handle(event, store: store, keyWindow: window) {
                let responder = try #require(window.firstResponder)
                if type == .keyDown { responder.keyDown(with: event) }
                else { responder.keyUp(with: event) }
            }
        }

        func close() {
            #expect(!window.isVisible)
            window.close()
            session.close()
            defaults.removePersistentDomain(forName: suite)
        }
    }
}

extension LocalKeyboardRoutingTests {
    @Test func shortcutHelpExplainsHeldKeysWithoutDispatchingAnyCommand() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        var spoken = [String]()
        var dispatched = [EditorCommand]()
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 460, height: 126),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Waveform"
        defer { window.close() }
        router.explorer.begin { spoken.append($0) }
        func key(_ value: String, _ code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, characters: value,
                                                     charactersIgnoringModifiers: value, isARepeat: false, keyCode: code))
            return router.handle(event, store: store, keyWindow: window) { dispatched.append($0); return true }
        }
        #expect(try key("k", 40))
        let report = try #require(spoken.last)
        #expect(report.contains("Waveform") && report.contains("Hold K and press J"))
        window.contentViewController = ShortcutSurface.hosting(ShortcutHelpMessage(message: report))
        window.setContentSize(.init(width: 460, height: 126))
        try captureQualityWindow(window, name: "shortcut-help", appearance: .aqua)
        try captureQualityWindow(window, name: "shortcut-help-dark", appearance: .darkAqua)
        #expect(try key("j", 38))
        #expect(spoken.last?.contains(EditorCommand.playSlowBackward.title) == true)
        #expect(try !key("a", 0, flags: [.control, .option]))
        // Use a standalone text surface. AppKit does not allow adding
        // sibling responders inside a SwiftUI hosting controller's view.
        let text = NSTextView(frame: window.contentView?.bounds ?? .zero)
        window.contentViewController = nil
        window.contentView = text
        try #require(window.makeFirstResponder(text))
        #expect(try !key("z", 6))
        #expect(try key("\u{1b}", 53))
        #expect(!router.explorer.active && dispatched.isEmpty)
    }

    @Test func practiceSoundHasEightMarkedNotesAndTwoNamedRanges() async throws {
        let clip = try await KeyboardPractice.sound()
        #expect(clip.frameCount == 384_000 && clip.channelCount == 2)
        #expect(clip.namedRanges.map(\.frames) == [96_000..<144_000, 240_000..<288_000])
        #expect(clip.cuePoints.count == 8)
    }
}
