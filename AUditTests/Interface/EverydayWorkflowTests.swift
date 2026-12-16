import AppKit
import Observation
import SwiftUI
import Testing
@testable import AUdit

/// Exercise everyday edits with a new preference domain, a real PCM file
/// and a local responder. The first-take test uses QuickCaptureFixture in
/// QuickRecordingTests so these checks never need a microphone or speakers.
@MainActor struct EverydayWorkflowTests {
    @MainActor struct Sound {
        let suite = UUID().uuidString
        let defaults: UserDefaults
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let document: SoundDocument
        let editor: EditorSession
        let playback = SilentPlayback()
        let window: NSWindow
        let input: WaveformInput
        let store: ShortcutStore
        let router = InterfaceShortcuts()
        let manager: UndoManager
        let left: [Float] = [0.125, 0.25, 0.5, -0.25, -0.125, 0]
        let right: [Float] = [-0.125, 0, -0.5, 0.25, 0, 0.125]
        var file: URL { folder.appending(path: "audit-demo.wav") }

        init(audio: AudioClip? = nil) throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            self.defaults = defaults
            store = ShortcutStore(defaults: defaults)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let url = folder.appending(path: "audit-demo.wav")
            let source = try audio ?? AudioClip(samples: [left, right], sampleRate: 48_000)
            try AudioFiles.write(source, to: url, encoding: .wave)
            document = try SoundDocument(contentsOf: url, ofType: "com.microsoft.waveform-audio")
            document.encoderDefaults = defaults
            document.warningDefaults = defaults
            document.makeProjectPreferences = { [suite] in ProjectPreferences(application: defaults, suite: suite) }
            let player = playback
            document.makeWaveformEditor = { clip, name in
                let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
                return EditorSession(clip: clip, displayName: name, speech: speech, defaults: defaults, audio: player)
            }
            document.makeWindowControllers()
            editor = try #require(document.session)
            manager = try #require(document.undoManager)
            window = try #require(document.windowControllers.first?.window)
            input = try Self.waveform(in: window)
            #expect(input.session === editor)
            input.shortcuts = store
            try #require(window.makeFirstResponder(input))
            #expect(!window.isVisible)
        }

        /// Undoing the first track rebuilds the content view. Resolve the
        /// live editor again before sending an event after that transition.
        static func waveform(in window: NSWindow) throws -> WaveformInput {
            func find(in view: NSView) -> WaveformInput? {
                if let field = view as? WaveformInput, !field.overview { return field }
                return view.subviews.lazy.compactMap(find(in:)).first
            }
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let field = try #require(find(in: content))
            try #require(field.window === window)
            return field
        }

        func close() {
            if playback.isRunning { editor.perform(.stop) }
            document.close()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        func press(_ character: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
            if !router.handle(event, store: store, keyWindow: window) { input.keyDown(with: event) }
        }

        func contextAction(_ command: EditorCommand) throws {
            let point = input.convert(NSPoint(x: input.bounds.midX, y: input.bounds.midY), to: nil)
            let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
            let menu = try #require(input.menu(for: click))
            let item = try #require(menu.items.first { EditorCommand.menuCommand(for: $0) == command })
            try #require(input.validateMenuItem(item))
            menu.performActionForItem(at: menu.index(of: item))
        }

        func accessibilityAction(_ command: EditorCommand) throws {
            let action = try #require(input.accessibilityCustomActions()?.first { $0.name == command.title })
            try #require(action.handler?() == true)
        }
    }

    @Test func openPlayAndMarkAtTheAudibleFrame() throws {
        let sound = try Sound()
        defer { sound.close() }
        try sound.press(" ", code: 49)
        try #require(sound.playback.isRunning)
        #expect(sound.playback.start == 0 && sound.playback.finish == sound.left.count)
        sound.playback.eventFrame = 1
        try sound.press("[", code: 33)
        sound.playback.eventFrame = 4
        try sound.press("]", code: 30)
        #expect(sound.editor.selection == 1..<4)
        #expect(sound.playback.isRunning)
        #expect(sound.window.firstResponder === sound.input)
        #expect(!sound.document.isDocumentEdited)
    }

    @Test func accessibilitySelectionAuditionUsesTheSameBoundaries() throws {
        let sound = try Sound()
        defer { sound.close() }
        sound.editor.select(1..<4)
        try sound.accessibilityAction(.playSelection)
        #expect(sound.playback.start == 1 && sound.playback.finish == 4)
        #expect(sound.editor.selection == 1..<4)
        #expect(!sound.document.isDocumentEdited)
    }

    @Test(arguments: [false, true])
    func removeAMistakeAndUndoWithTheDefaultLayout(contextMenu: Bool) throws {
        let sound = try Sound()
        defer { sound.close() }
        sound.editor.select(1..<4)
        sound.manager.groupsByEvent = false
        sound.manager.beginUndoGrouping()
        if contextMenu { try sound.contextAction(.deleteSelection) }
        else { try sound.press("\u{7f}", code: 51) }
        sound.manager.endUndoGrouping()
        let edited = sound.editor.clip
        #expect(edited.frameCount == 3)
        #expect(edited.samples(channel: 0, in: 0..<3) == [0.125, -0.125, 0])
        #expect(edited.samples(channel: 1, in: 0..<3) == [-0.125, 0, 0.125])
        #expect(sound.editor.selection == 1..<1)
        try sound.press("z", code: 6, flags: .command)
        let restored = sound.editor.clip
        try #require(restored.frameCount == sound.left.count)
        #expect(restored.samples(channel: 0, in: 0..<6) == sound.left)
        #expect(restored.samples(channel: 1, in: 0..<6) == sound.right)
        #expect(sound.editor.selection == 1..<4)
        #expect(sound.window.firstResponder === sound.input)
    }

    @Test func savingAnEditedWaveReplacesOnlyTheIntendedAudio() async throws {
        let sound = try Sound()
        defer { sound.close() }
        sound.editor.select(2..<4)
        try sound.contextAction(.deleteSelection)
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            sound.document.save(to: sound.file, ofType: "com.microsoft.waveform-audio", for: .saveOperation) { error in
                if let error { completion.resume(throwing: error) }
                else { completion.resume() }
            }
        }
        let reopened = try AudioFiles.read(sound.file)
        try #require(reopened.frameCount == 4)
        #expect(reopened.sampleRate == 48_000)
        #expect(reopened.samples(channel: 0, in: 0..<4) == [0.125, 0.25, -0.125, 0])
        #expect(reopened.samples(channel: 1, in: 0..<4) == [-0.125, 0, 0, 0.125])
        #expect(!sound.document.isDocumentEdited)
        #expect(sound.window.attachedSheet == nil)
    }

    /// Enter through the same effect editor as the named preset command.
    /// Await the observable completion, independent of render speed.
    @Test func applyASavedGainToJustTheSelection() async throws {
        let sound = try Sound()
        defer { sound.close() }
        sound.editor.select(1..<4)
        let effect = EffectDefinition.basic(.gain)
        var closed = false
        let form = EffectEditor(effect: effect, editor: sound.editor, named: "Half amplitude") { closed = true }
        let panel = NSPanel(contentViewController: ShortcutSurface.hosting(form.defaultAppStorage(sound.defaults)))
        panel.isReleasedWhenClosed = false
        panel.title = effect.title
        defer { panel.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        let button = try #require(sound.router.controls(in: panel).first { $0.target.controlName == "Apply" })
        try #require(button.enabled)
        _ = button.perform()
        #expect(closed)
        if sound.editor.processing {
            await withCheckedContinuation { completion in
                withObservationTracking { _ = sound.editor.processing } onChange: { completion.resume() }
            }
        }
        let actual = sound.editor.clip
        try #require(actual.frameCount == sound.left.count)
        #expect(actual.samples(channel: 0, in: 0..<6) == [0.125, 0.125, 0.25, -0.125, -0.125, 0])
        #expect(actual.samples(channel: 1, in: 0..<6) == [-0.125, 0, -0.25, 0.125, 0, 0.125])
        #expect(sound.editor.selection == 1..<4)
    }
}

extension EverydayWorkflowTests {
    @Test func exportingAnEstablishedFormatKeepsTheCurrentFolderAndSource() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let audio = sound.editor.clip
        let options = MultipleExportOptions(source: .waveform(audio, 0..<0, [0, 1]), name: "Delivery", initial: .sound,
                                            folder: sound.folder, defaults: sound.defaults)
        defer { options.close() }
        options.selected = [.aiff]
        let saved = try ExportSetup(name: "Stereo master", options: options, verification: .automatic)
        sound.defaults.set(try ExportSetup.encoded([saved]), forKey: ExportSetup.key)
        options.selected = [.mp3]
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) {}))
        panel.isReleasedWhenClosed = false
        panel.title = "Export Audio"
        defer { panel.close() }
        panel.setContentSize(.init(width: 520, height: 400))
        panel.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        func press(_ label: String) throws {
            panel.contentView?.layoutSubtreeIfNeeded()
            let button = try #require(sound.router.controls(in: panel).first { $0.target.title.hasSuffix(" › " + label + " — Activate") }, "\(label)")
            try #require(button.enabled)
            _ = button.perform()
        }
        try press("Export Setups…")
        try press("Use Setup")
        await options.waitForReview()
        #expect(options.selected == [.aiff])
        #expect(options.folder == sound.folder)
        try press("Export")
        await options.job.operation?.value
        let output = try #require(options.job.outputs.first?.file)
        #expect(output.pathExtension == "aiff")
        let master = try AudioFiles.read(output)
        try #require(master.frameCount == sound.left.count)
        for (channel, expected) in [sound.left, sound.right].enumerated() {
            let rendered = master.samples(channel: channel, in: 0..<master.frameCount)
            #expect(zip(rendered, expected).allSatisfy { abs($0 - $1) < 0.0001 })
        }
        #expect(!sound.document.isDocumentEdited)
    }

    @Test func commonCommandsUseFreeKeysAndRespectAnExplicitRemovalOnReload() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        #expect(store.presets.map(\.name) == ["Default"])
        let commands: [(EditorCommand, ShortcutChord)] = [
            (.quickRecord, .init("r", [.command, .shift])),
            (.changeVolume, .init("g", [.command, .option])),
            (.exportSound, .init("e", [.command, .shift]))
        ]
        for (command, chord) in commands {
            #expect(store.command(for: chord) == command)
            store.remove(chord, from: command)
        }
        let reloaded = ShortcutStore(defaults: defaults)
        for (_, chord) in commands { #expect(reloaded.command(for: chord) == nil) }
    }
}
