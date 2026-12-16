import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SpeechGeneratorSheetTests {
    @Test func accessibleInsertReadsTheTypedTextIntoAnEmptySound() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var options = SpeechGeneratorOptions()
        options.punctuation = .some
        options.usesPunctuationForPhrasing = true
        options.save(defaults: defaults)
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        // Use an empty sound with an explicit stereo format. This distinguishes insertion from selection-
        // based editing and gives the speech tool an existing format to work within.
        let clip = try AudioClip.silence(frames: 0, sampleRate: 48_000, channels: 2)
        let session = EditorSession(clip: clip, displayName: "Speech", speech: silent, defaults: defaults)
        defer { session.close() }
        session.perform(.generateTextToSpeech)
        #expect(session.navigation.dialog == .textToSpeech)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpeechGeneratorSheet(session: session)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 460, height: 468))
        let content = try #require(window.contentView)
        if let folder = ProcessInfo.processInfo.environment["AUDIT_GENERATOR_PREVIEWS"] {
            for (name, size, appearance) in [
                ("compact", NSSize(width: 360, height: 300), NSAppearance.Name.darkAqua),
                ("short", NSSize(width: 460, height: 468), .aqua),
                ("normal", NSSize(width: 460, height: 540), .aqua),
                ("large", NSSize(width: 800, height: 660), .darkAqua)
            ] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(size)
                content.layoutSubtreeIfNeeded()
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "speech-" + name + ".png"))
            }
        }
        window.setContentSize(.init(width: 460, height: 468))
        content.layoutSubtreeIfNeeded()
        _ = try action("Use punctuation for phrasing", "Activate", in: window)
        #expect(try !action("Insert", "Activate", in: window).perform())
        try #require(action("Text to speak", "Focus", in: window).perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("Check, one two.", replacementRange: field.selectedRange())
        await Task.yield()
        if let folder = ProcessInfo.processInfo.environment["AUDIT_GENERATOR_PREVIEWS"] {
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "speech-typing.png"))
        }
        if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            window.setContentSize(.init(width: 500, height: 672))
            try #require(action("Additional Options", "Activate", in: window).perform())
            await Task.yield()
            try captureQualityWindow(window, name: "speech-generator", appearance: .aqua)
            window.setContentSize(.init(width: 360, height: 300))
            try captureQualityWindow(window, name: "speech-generator-compact", appearance: .darkAqua)
            window.setContentSize(.init(width: 460, height: 468))
            content.layoutSubtreeIfNeeded()
        }
        let store = ShortcutStore(defaults: defaults)
        let insert = try action("Insert", "Activate", in: window)
        let chord = ShortcutChord("i", [.command, .shift])
        try store.assign(chord, to: insert.target)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: "I", charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34))
        try #require(InterfaceShortcuts().handle(key, store: store, keyWindow: window))
        let deadline = ContinuousClock.now + .seconds(20)
        while session.isBusy && ContinuousClock.now < deadline { await Task.yield() }
        try #require(session.clip.frameCount > 0)
        #expect(session.clip.sampleRate == 48_000 && session.clip.channelCount == 2)
        #expect(session.selection == 0..<session.clip.frameCount)
        let left = session.clip.samples(channel: 0, in: session.selection)
        #expect(left.contains { abs($0) > 0.001 })
        #expect(left == session.clip.samples(channel: 1, in: session.selection))
    }

    @Test func previewUsesTheCurrentLengthAndInsertUsesTheWholeScript() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let player = SilentPlayback()
        let session = EditorSession(clip: .empty, displayName: "Speech", speech: silent, defaults: defaults)
        defer { session.close() }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpeechGeneratorSheet(session: session, previewPlayer: player)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 460, height: 468))
        try #require(action("Text to speak", "Focus", in: window).perform())
        let field = try #require(window.firstResponder as? NSTextView)
        let script = "One. Two. Three. Read the rest of this sentence when inserting the whole script."
        field.insertText(script, replacementRange: field.selectedRange())
        defaults.set(3, forKey: SpeechPreviewLength.key)
        try #require(action("Preview", "Activate", in: window).perform())
        let deadline = ContinuousClock.now + .seconds(20)
        while !player.isRunning && ContinuousClock.now < deadline { await Task.yield() }
        try #require(player.isRunning && player.clip.frameCount > 0)
        let previewSeconds = Double(player.clip.frameCount) / player.clip.sampleRate
        #expect(try !action("Insert", "Activate", in: window).perform())
        try #require(action("Stop Preview", "Activate", in: window).perform())
        #expect(!player.isRunning && session.waveformRevision == 0)
        #expect(field.string == script)
        try #require(action("Insert", "Activate", in: window).perform())
        let insertionDeadline = ContinuousClock.now + .seconds(20)
        while session.isBusy && ContinuousClock.now < insertionDeadline { await Task.yield() }
        #expect(Double(session.clip.frameCount) / session.clip.sampleRate > 2 * previewSeconds)
    }

    @Test func unavailableSavedVoiceKeepsPreviewAndInsertDisabled() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("missing.fixture.voice", forKey: "generator.speech.voice")
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: .empty, displayName: "Speech", speech: silent, defaults: defaults)
        defer { session.close() }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpeechGeneratorSheet(session: session)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 460, height: 468))
        try #require(action("Text to speak", "Focus", in: window).perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("Check the voice.", replacementRange: field.selectedRange())
        await Task.yield()
        #expect(try !action("Preview", "Activate", in: window).perform())
        #expect(try !action("Insert", "Activate", in: window).perform())
        #expect(!session.isBusy && session.waveformRevision == 0)
    }

    @Test func speechConverterAuditionsWithoutCreatingADocumentAndStopsWhenEdited() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: .empty, displayName: "Demo", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        let player = SilentPlayback()
        let contents = SpeechToolView(editor: editor, transcribe: false, job: ToolWork(), previewPlayer: player)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(contents))
        window.title = "Speech Converter"
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 550))
        try #require(action("Text to speak", "Focus", in: window).perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("Check one, two.", replacementRange: field.selectedRange())
        await Task.yield()
        try captureQualityWindow(window, name: "speech-converter", appearance: .aqua)
        try #require(action("Preview", "Activate", in: window).perform())
        let deadline = ContinuousClock.now + .seconds(10)
        while !player.isRunning && ContinuousClock.now < deadline { await Task.yield() }
        try #require(player.isRunning)
        #expect(player.clip.frameCount > 0)
        #expect(editor.waveformRevision == 0)
        field.insertText(" Three.", replacementRange: field.selectedRange())
        await Task.yield()
        window.setContentSize(.init(width: 360, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(!player.isRunning)
        try captureQualityWindow(window, name: "speech-converter-compact", appearance: .darkAqua)
    }

    private func action(_ label: String, _ verb: String, in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        return try #require(actions.first { $0.target.title.hasSuffix("\(label) — \(verb)") },
                            "Available controls: \(actions.map(\.target.title))")
    }
}
