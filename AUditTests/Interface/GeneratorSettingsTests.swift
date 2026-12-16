import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor
struct GeneratorSettingsTests {
    private func action(_ fragment: String, verb: String = "Activate", in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        return try #require(actions.first { $0.target.title.contains(fragment) && $0.target.title.hasSuffix("— " + verb) },
                            "Missing control: \(fragment)")
    }

    @Test(arguments: GeneratorSettings.Tab.allCases, [false, true])
    func aTabShortcutSelectsItsGeneratorInSettings(tab: GeneratorSettings.Tab, project: Bool) async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set(SettingsPane.generators.rawValue, forKey: "lastSettingsPane")
        let preferences = project ? ProjectPreferences(application: defaults, suite: key) : nil
        let storage = preferences?.defaults ?? defaults
        let initial: GeneratorSettings.Tab = tab == .tone ? .noise : .tone
        storage.set(initial.rawValue, forKey: GeneratorSettings.Tab.preference)
        let settings = SettingsWindowController(defaults: storage, project: preferences)
        let window = try #require(settings.window)
        defer { window.close() }
        // Assign the chord to the discovered tab control and route a local AppKit event. Updating the saved
        // tab through this path checks the same activation as keyboard navigation in Settings.
        let segment = try action(tab.title + " —", in: window)
        #expect(segment.target.controlName == tab.shortcutID)
        // Project Settings uses the shared shortcut layout. Keep the test
        // assignment in its own domain for both types of window.
        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("k", [.command, .option])
        try store.assign(chord, to: segment.target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
                                                 timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                 characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40))
        #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: window))
        await Task.yield()
        #expect(storage.string(forKey: GeneratorSettings.Tab.preference) == tab.rawValue)
        // Check a visible field in each pane. Punctuation is inside
        // the collapsed speech details when opened through the tab.
        let expected = switch tab {
        case .tone: "defaults.tone.wave"
        case .noise: "defaults.noise.color"
        case .textToSpeech: "generator.speech.language"
        case .silence: "defaults.silence.duration"
        }
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        #expect(actions.contains { $0.target.controlName?.hasSuffix(expected) == true })
    }

    @Test func changingToneDurationInSettingsChangesTheNextInsertion() async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        defer { window.close() }
        try #require(action("Generators —", in: window).perform())
        await settings.navigation.revealTask?.value
        try #require(action("Duration (seconds)", verb: "Focus", in: window).perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("0.25", replacementRange: field.selectedRange())
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(SignalGeneratorValues(.tone, defaults: defaults).duration == 0.25)
        #expect(SignalGeneratorValues(.noise, defaults: defaults).duration == 1)

        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 0, sampleRate: 8_000, channels: 1),
                                   displayName: "Tone", speech: speech, defaults: defaults)
        defer { editor.close() }
        editor.perform(.generateTone)
        let host = ShortcutSurface.hosting(GeneratorSheet(session: editor, action: .insertTone))
        let sheet = NSWindow(contentViewController: host)
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        sheet.setContentSize(host.view.fittingSize)
        try #require(action("Insert —", in: sheet).perform())
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.processing && ContinuousClock.now < deadline { await Task.yield() }
        #expect(editor.clip.frameCount == 2_000)
        #expect(editor.selection == 0..<2_000)
    }

    @Test func insertSilenceUsesItsOwnDefaultDuration() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        var silence = SignalGeneratorValues(.silence, defaults: defaults)
        silence[.duration] = "0.002"
        silence.save(in: defaults)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 0, sampleRate: 8_000, channels: 1),
                                   displayName: "Silence", speech: speech, defaults: defaults)
        defer { editor.close() }
        editor.perform(.insertSilence)
        #expect(editor.navigation.dialog == .silence)
        let host = ShortcutSurface.hosting(SoundSearchSheet(session: editor, mode: .silence))
        let sheet = NSWindow(contentViewController: host)
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        sheet.setContentSize(host.view.fittingSize)
        try #require(action("Insert —", in: sheet).perform())
        #expect(editor.clip.frameCount == 16 && editor.clip.interleaved(0..<16).allSatisfy { $0 == 0 })
    }

    @Test func noiseDefaultsRestoreAllParametersAndRespectTheDocumentSampleRate() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        var noise = SignalGeneratorValues(.noise, defaults: defaults)
        noise[.color] = NoiseGenerator.Color.spectrum.rawValue
        noise[.spectrum] = "20@0 2000@-10"
        noise[.distribution] = NoiseGenerator.Distribution.gaussian.rawValue
        noise[.lowCut] = "22"
        noise[.highCut] = "6000"
        noise[.seed] = "18446744073709551615"
        noise[.independentChannels] = "Identical"
        noise[.level] = "-9"
        noise.save(in: defaults)
        let values = SignalGeneratorValues(.noise, defaults: defaults, sampleRate: 96_000)
        #expect(values.validationError(sampleRate: 96_000) == nil)
        #expect(values.validationError(sampleRate: 8_000) != nil)
        let restored = values.noise
        #expect(restored.color == .spectrum && restored.distribution == .gaussian)
        #expect(restored.spectrum.map(\.x) == [20, 2000] && restored.spectrum.map(\.y) == [0, -10])
        #expect(restored.lowCut == 22 && restored.highCut == 6000 && restored.peakDB == -9)
        #expect(restored.seed == UInt64.max && !restored.independentChannels)
    }

    @Test func conditionalDefaultsSurviveSwitchingWaveformsAndLocaleChanges() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        var tone = SignalGeneratorValues(.tone, defaults: defaults, locale: Locale(identifier: "fr_FR"))
        tone[.wave] = ToneGenerator.Wave.pulse.rawValue
        tone[.pulseWidth] = "12,5"
        tone.save(in: defaults)
        tone[.pulseWidth] = "101"
        tone.save(in: defaults)
        tone[.wave] = ToneGenerator.Wave.sine.rawValue
        tone.save(in: defaults)
        let loaded = SignalGeneratorValues(.tone, defaults: defaults, locale: Locale(identifier: "en_GB"))
        #expect(loaded.tone.wave == .sine && loaded.tone.dutyPercent == 12.5)
        #expect(SignalGeneratorValues(.tone, defaults: defaults, sampleRate: 8).tone.frequency == 2)
    }

    @Test func savedIntonationCanBeFoundAndResetInGeneratorSettings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = SpeechGeneratorOptions.load(defaults: defaults)
        #expect(options.intonation == .natural)
        // Save a nondefault contour before searching for the entry. Reset must restore Natural through
        // Settings and update the stored speech options as well.
        options.intonation = .falling
        options.save(defaults: defaults)
        #expect(SpeechGeneratorOptions.load(defaults: defaults).intonation == .falling)

        let navigation = SettingsNavigation(defaults: defaults)
        let entry = try #require(SettingEntry.catalogue(in: defaults).first {
            $0.pane == .generators && $0.matches("intonation") && $0.changed(in: defaults, shortcuts: navigation.shortcuts)
        })
        #expect(entry.summary(in: defaults, shortcuts: navigation.shortcuts)?.contains(SpeechIntonation.falling.title) == true)
        navigation.reset([entry])
        #expect(SpeechGeneratorOptions.load(defaults: defaults).intonation == .natural)
    }

    @Test func voiceManagementSearchRevealsItsShortcutAction() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        defer { window.close() }
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.matches("download voices") })
        #expect(entry.key == "generator.speech.manageVoices")
        settings.navigation.show(entry.pane, setting: entry)
        await settings.navigation.revealTask?.value
        let target = try action("Manage System Voices…", in: window).target
        #expect(ShortcutTarget(id: target.id)?.title.contains(entry.key) == true)
        #expect(!entry.changed(in: defaults, shortcuts: settings.navigation.shortcuts))
    }

    @Test(arguments: SpeechPunctuationMode.allCases)
    func phrasingShortcutPersistsWhenPunctuationIsSpoken(mode: SpeechPunctuationMode) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(mode.rawValue, forKey: "generator.speech.punctuation")
        let settings = SettingsWindowController(defaults: defaults)
        let window = try #require(settings.window)
        defer { window.close() }
        window.setContentSize(.init(width: 760, height: 400))
        let navigation = settings.navigation
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.matches("punctuation phrasing") })
        navigation.show(entry.pane, setting: entry)
        await navigation.revealTask?.value
        try checkVisible(mode == .none ? "generator.speech.punctuation" : entry.key, in: window)
        let actions = InterfaceShortcuts().controls(in: window)
        let toggle = actions.first { $0.target.title.hasSuffix("Use punctuation for phrasing — Activate") }
        #expect(!SpeechGeneratorOptions.load(defaults: defaults).usesPunctuationForPhrasing)
        if mode == .none {
            #expect(toggle == nil)
            #expect(entry.summary(in: defaults, shortcuts: navigation.shortcuts)?.contains("Speak some or Speak all") == true)
            return
        }

        let chord = ShortcutChord("u", [.command, .option, .shift])
        try navigation.shortcuts.assign(chord, to: #require(toggle).target)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: "U", charactersIgnoringModifiers: "u", isARepeat: false, keyCode: 32))
        #expect(InterfaceShortcuts().handle(key, store: navigation.shortcuts, keyWindow: window))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(SpeechGeneratorOptions.load(defaults: defaults).usesPunctuationForPhrasing)
        #expect(entry.changed(in: defaults, shortcuts: navigation.shortcuts))
        if mode == .some, ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"] != nil {
            let reopened = SettingsWindowController(defaults: defaults)
            let reopenedWindow = try #require(reopened.window)
            defer { reopenedWindow.close() }
            try await capture(reopenedWindow, name: "punctuation-phrasing") {
                reopened.navigation.show(entry.pane, setting: entry)
                await reopened.navigation.revealTask?.value
            }
        }
        navigation.reset([entry])
        #expect(!SpeechGeneratorOptions.load(defaults: defaults).usesPunctuationForPhrasing)
    }

    @Test func resettingGeneratorDefaultsPreservesNamedPunctuationLists() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set("7", forKey: "defaults.noise.seed")
        let presets = Data([1, 2, 3])
        defaults.set(presets, forKey: "generator.speech.presets")
        let navigation = SettingsNavigation(defaults: defaults)
        let changed = SettingEntry.catalogue(in: defaults).filter {
            $0.pane == .generators && $0.changed(in: defaults, shortcuts: navigation.shortcuts)
        }
        #expect(changed.map(\.key) == ["defaults.noise.seed"])
        navigation.reset(changed)
        #expect(SignalGeneratorValues(.noise, defaults: defaults).noise.seed == nil)
        #expect(defaults.data(forKey: "generator.speech.presets") == presets)
    }

    @Test(arguments: GeneratorSettings.Tab.allCases)
    func settingsSearchRevealsEachGenerator(tab: GeneratorSettings.Tab) async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let settingKey = switch tab {
        case .tone: "defaults.tone.wave"
        case .noise: "defaults.noise.color"
        case .textToSpeech: "generator.speech.punctuation"
        case .silence: "defaults.silence.duration"
        }
        let navigation = SettingsWindowController(defaults: defaults)
        let window = try #require(navigation.window)
        defer { window.close() }
        let view = try #require(window.contentView)
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == settingKey })
        navigation.navigation.show(entry.pane, setting: entry)
        await navigation.navigation.revealTask?.value
        view.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        #expect(actions.contains { ShortcutTarget(id: $0.target.id)?.title.contains(settingKey) == true })
        #expect(!window.isVisible)
        try await capture(window, name: "generators-" + tab.rawValue)
        try captureQualityWindow(window, name: "settings-generator-" + tab.rawValue, appearance: .aqua)
    }

    private func checkVisible(_ identifier: String, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        func find(_ item: AnyObject) -> AnyObject? {
            if AUditControlString(item, "AXIdentifier") == identifier { return item }
            return AUditControlChildren(item).lazy.compactMap { find($0 as AnyObject) }.first
        }
        let element = try #require(find(content))
        let frame = AUditControlFrame(element)
        func visible(in view: NSView) -> Bool {
            if let clip = view as? NSClipView, window.convertToScreen(clip.convert(clip.bounds, to: nil)).contains(frame) {
                return true
            }
            return view.subviews.contains(where: visible(in:))
        }
        #expect(!frame.isEmpty && visible(in: content), "The revealed setting should fit inside its scroll area.")
    }

    private func capture(_ window: NSWindow, name: String, reveal: () async -> Void = {}) async throws {
        guard let path = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"] else { return }
        let view = try #require(window.contentView)
        for (label, size, appearance) in [("compact", NSSize(width: 760, height: 400), NSAppearance.Name.aqua),
                                          ("large", NSSize(width: 1180, height: 760), .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            await reveal()
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(filePath: path).appending(path: name + "-" + label + ".png"))
        }
    }
}

extension GeneratorSettingsTests {
    @Test(arguments: [44_100.0, 96_000.0])
    func insertingSelectionLengthPreservesTheMarkedAudioAndUsesExactFrames(rate: Double) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        for kind: SignalGeneratorKind in [.tone, .silence, .noise] {
            var values = SignalGeneratorValues(kind, defaults: defaults)
            values[.length] = "Selection when marked"
            if kind == .tone { values[.toneChannels] = "Phase offset"; values[.relativePhase] = "90" }
            if kind == .noise { values[.seed] = "182" }
            values.save(in: defaults)
            let audio = try AudioClip(samples: Array(repeating: [Float](repeating: 0.5, count: 1100), count: 2), sampleRate: rate)
            let editor = EditorSession(clip: audio, displayName: "Demo", speech: speech, defaults: defaults)
            defer { editor.close() }
            editor.select(3..<1000)
            let view: AnyView = switch kind {
            case .tone: AnyView(GeneratorSheet(session: editor, action: .insertTone))
            case .silence: AnyView(SoundSearchSheet(session: editor, mode: .silence))
            case .noise: AnyView(GeneratorSheet(session: editor, action: .insertNoise))
            }
            let host = ShortcutSurface.hosting(view)
            let window = NSWindow(contentViewController: host)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(host.view.fittingSize)
            try captureQualityWindow(window, name: "generator-" + kind.rawValue + (rate == 44_100 ? "" : "-dark"),
                                     appearance: rate == 44_100 ? .aqua : .darkAqua)
            if kind != .silence {
                let toggle = try action("Additional Options —", in: window)
                try #require(toggle.perform())
                await Task.yield()
                window.setContentSize(NSSize(width: rate == 44_100 ? 520 : 620, height: 515))
                window.contentView?.layoutSubtreeIfNeeded()
                let field = kind == .tone ? "generator.relativePhase" : "generator.seed"
                let controls = InterfaceShortcuts.shared.visibleControls(in: window)
                #expect(controls.contains { $0.target.controlName == field && $0.enabled }, "\(controls.map(\.target.title))")
                try captureQualityWindow(window, name: "generator-open-" + kind.rawValue + (rate == 44_100 ? "" : "-dark"),
                                         appearance: rate == 44_100 ? .aqua : .darkAqua)
            }
            try #require(action("Insert —", in: window).perform())
            let deadline = ContinuousClock.now + .seconds(4)
            while editor.isBusy && ContinuousClock.now < deadline { await Task.yield() }
            #expect(editor.clip.frameCount == 2097)
            #expect(editor.selection.count == 997)
            let end = editor.clip.frameCount
            #expect(editor.clip.interleaved((end - 100)..<end) == Array(repeating: 0.5, count: 200))
        }
    }

    @Test func aSeedReproducesBothIndependentNoiseChannelsAndTheToneOffsetCrossesBlocks() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bed = try AudioClip.silence(frames: 65_537, sampleRate: 48_000, channels: 2)
        var values = SignalGeneratorValues(.noise, defaults: defaults)
        values[.seed] = "18446744073709551615"
        values.save(in: defaults)
        let first = try values.noise.render(into: bed)
        let second = try SignalGeneratorValues(.noise, defaults: defaults).noise.render(into: bed)
        let range = 0..<bed.frameCount
        #expect(first.interleaved(range) == second.interleaved(range))
        #expect(first.samples(channel: 0, in: range) != first.samples(channel: 1, in: range))
        let tone = try ToneGenerator(frequency: 12_000, phaseStep: 90, amplitudeDB: 0).render(into: bed)
        for frame in [0, 4, 32_768, 65_536] {
            let pair = tone.interleaved(frame..<(frame + 1))
            #expect(abs(pair[0]) < 1e-9 && abs(pair[1] - 1) < 1e-9)
        }
    }

    @Test func missingNarratorNeedsAnExplicitLocalReplacementAndReturnsWhenReinstalled() throws {
        let project = UUID().uuidString, machine = UUID().uuidString
        let saved = try #require(UserDefaults(suiteName: project))
        let local = try #require(UserDefaults(suiteName: machine))
        defer { saved.removePersistentDomain(forName: project); local.removePersistentDomain(forName: machine) }
        let intended = SpeechVoiceChoice(id: "original", name: "Original", label: "Original · English", language: "en-GB")
        let other = SpeechVoiceChoice(id: "local", name: "Local", label: "Local · English", language: "en-GB")
        let options = SpeechGeneratorOptions(voiceIdentifier: intended.id, language: intended.language, intendedName: intended.name)
        options.save(defaults: saved)
        let plan = SpeechVoicePlan(SpeechGeneratorOptions.load(defaults: saved), voices: [other])
        #expect(!plan.matches && plan.resolved(in: local) == nil)
        plan.replace(with: other.id, in: local)
        #expect(plan.resolved(in: local) == other.id && plan.resolved(in: saved) == nil)
        #expect(SpeechGeneratorOptions.load(defaults: saved) == options)
        #expect(SpeechVoicePlan(options, voices: [intended, other]).resolved(in: local) == intended.id)
        #expect(SpeechVoicePlan(options, voices: []).resolved(in: local) == nil)
        let fields = SpeechGeneratorFields(options: .constant(options), defaults: local, inventory: [other], drafts: ProcessingDrafts())
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(Form { fields }.padding(20)))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        for (width, appearance) in [(540, NSAppearance.Name.aqua), (425, .darkAqua)] {
            panel.setContentSize(.init(width: width, height: 410))
            try captureQualityWindow(panel, name: "speech-replacement-" + appearance.rawValue, appearance: appearance)
        }
        plan.replace(with: "", in: local)
        #expect(plan.resolved(in: local) == nil)
    }
}

extension GeneratorSettingsTests {
    @Test func projectCopiesOnlyTheChosenGeneratorPresetAndKeepsItWhenTheApplicationChanges() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let prefs = ProjectPreferences(application: app, suite: suite)
        var payload: Data?
        prefs.changed = { payload = $0 }
        for kind in SignalGeneratorKind.allCases {
            let application = GeneratorPresetLibrary(kind: .signal(kind), defaults: app)
            let project = GeneratorPresetLibrary(kind: .signal(kind), defaults: prefs.defaults)
            var sound = SignalGeneratorValues(kind, defaults: app, locale: Locale(identifier: "fr_FR"))
            sound[.duration] = "0,125"
            if kind == .noise { sound[.seed] = "18446744073709551615" }
            if kind == .tone { sound[.frequency] = "16000" }
            let chosen = GeneratorPreset(name: "Demo", values: .signal(sound.presetFields))
            let unused = GeneratorPreset(name: "Unused", values: chosen.values)
            try application.save(chosen, replacing: nil)
            try application.save(unused, replacing: nil)
            #expect(try project.snapshot().saved.isEmpty)
            #expect(try project.recall(chosen) == chosen.values)
            #expect(try project.snapshot().inherited == [unused])
            let restored = try #require(SignalGeneratorValues(kind, preset: sound.presetFields, locale: Locale(identifier: "en_US")))
            #expect(restored.duration == 0.125)
            if kind == .tone { #expect(restored.issue(sampleRate: 8_000)?.field == .frequency) }
            if kind == .noise { #expect(restored.noise.seed == UInt64.max) }
            sound[.duration] = "2"
            let edited = GeneratorPreset(name: "DEMO", values: .signal(sound.presetFields))
            try application.save(edited, replacing: chosen)
            let next = ProjectPreferences(application: app, suite: suite)
            next.load(payload)
            let reopened = GeneratorPresetLibrary(kind: .signal(kind), defaults: next.defaults)
            #expect(try reopened.snapshot().saved == [chosen])
            #expect(try reopened.snapshot().inherited == [unused])
            try reopened.remove(chosen)
            #expect(try reopened.snapshot().inherited.contains(edited))
            #expect(try application.snapshot().named("demo") == edited)
            #expect(SignalGeneratorValues(kind, defaults: app).duration == 1)
        }
        let transfer = try ProjectSettingTransfer.capture(prefs, panes: [.generators], includeInherited: true)
        let imported = ProjectPreferences(application: app, suite: suite)
        try ProjectSettingTransfer.apply(transfer, to: imported, panes: [.generators], replacing: true)
        #expect(GeneratorPreset.Kind.all.allSatisfy { !imported.overrides(key: $0.key) })
    }

    @Test func generatorLibraryRejectsMalformedValuesAndConflictingWritesWithoutLosingSavedSounds() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = GeneratorPresetLibrary(kind: .signal(.tone), defaults: defaults)
        var sound = SignalGeneratorValues(.tone, defaults: defaults)
        let saved = GeneratorPreset(name: "Sweep", values: .signal(sound.presetFields))
        try library.save(saved, replacing: nil)
        let conflict = GeneratorPreset(name: "SWEEP", values: saved.values)
        #expect(throws: ToolFailure.self) { try library.save(conflict, replacing: nil) }
        sound[.sweep] = "Invalid"
        #expect(throws: ToolFailure.self) {
            try library.save(.init(name: "Invalid", values: .signal(sound.presetFields)), replacing: nil)
        }
        #expect(throws: ToolFailure.self) { try library.save(.init(name: " ", values: saved.values), replacing: nil) }
        #expect(throws: ToolFailure.self) { try library.save(.init(name: "Starting Values", values: saved.values), replacing: nil) }
        #expect(try library.snapshot().saved == [saved])
        try library.save(conflict, replacing: saved)
        #expect(throws: ToolFailure.self) { try library.remove(saved) }
        let corrupt = try JSONEncoder().encode([saved, conflict])
        defaults.set(corrupt, forKey: library.kind.key)
        #expect(throws: ToolFailure.self) { try library.save(saved, replacing: nil) }
        #expect(defaults.data(forKey: library.kind.key) == corrupt)
        let project = ProjectPreferences(application: defaults, suite: suite)
        project.replaceValues([library.kind.key: corrupt])
        #expect(project.explicitValues[library.kind.key] == nil)
    }

    @Test func speechPresetCarriesPunctuationAndIntendedVoiceWithoutSharingLocalLibraryOrReplacement() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = GeneratorPresetLibrary(kind: .speech, defaults: defaults)
        let rules = [SpeechPunctuationRule(punctuation: "!", speakAs: "bang")]
        let list = try SpeechPunctuationPreset.save(name: "Symbols", rules: rules, replacing: nil, defaults: defaults)
        var speech = SpeechGeneratorOptions()
        speech.voiceIdentifier = "demo.unavailable"
        speech.intendedName = "Studio"
        speech.punctuation = .some
        speech.list = .init(rules: rules, presetID: list.id)
        let preset = GeneratorPreset(name: "Announcer", values: .speech(speech))
        try library.save(preset, replacing: nil)
        #expect(try library.recall(preset).speechOptions(in: defaults) == speech)
        let changed = try SpeechPunctuationPreset.save(name: "Symbols", rules: [], replacing: list, defaults: defaults)
        let restored = try #require(library.recall(preset).speechOptions(in: defaults))
        #expect(restored.list.presetID == nil && restored.rules == rules)
        #expect(SpeechPunctuationPreset.load(defaults: defaults) == [changed])
        #expect(restored.voiceIdentifier == "demo.unavailable")
        #expect(SpeechVoicePlan(restored, voices: []).resolved(in: defaults) == nil)
        speech.rules = rules + rules
        #expect(throws: ToolFailure.self) { try library.save(.init(name: "Duplicate", values: .speech(speech)), replacing: nil) }
        speech.rules = rules
        speech.rate = -1
        #expect(throws: ToolFailure.self) { try library.save(.init(name: "Bad rate", values: .speech(speech)), replacing: nil) }
        #expect(try library.snapshot().saved == [preset])
        #expect(SpeechGeneratorOptions.load(defaults: defaults) == SpeechGeneratorOptions())
    }

    @Test func presetShortcutsSaveTheCurrentDurationAndRejectAnUnfinishedValue() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 0, sampleRate: 8_000, channels: 1),
                                   displayName: "Demo", speech: speech, defaults: defaults)
        defer { editor.close() }
        let host = ShortcutSurface.hosting(SoundSearchSheet(session: editor, mode: .silence))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(host.view.fittingSize)
        func type(_ text: String, in label: String) throws {
            try #require(action(label, verb: "Focus", in: window).perform())
            let field = try #require(window.firstResponder as? NSTextView)
            field.selectAll(nil)
            field.insertText(text, replacementRange: field.selectedRange())
            window.contentView?.layoutSubtreeIfNeeded()
        }
        await Task.yield()
        let library = GeneratorPresetLibrary(kind: .signal(.silence), defaults: defaults)
        try type("Short pause", in: "Preset name")
        try type("-", in: "Duration (seconds)")
        let save = try action("Save Preset", in: window)
        let chord = ShortcutChord("j", [.command, .shift])
        let shortcuts = ShortcutStore(defaults: defaults)
        try shortcuts.assign(chord, to: save.target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "J",
            charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38))
        let router = InterfaceShortcuts()
        #expect(ProcessingShortcuts.targets.contains(save.target))
        #expect(!save.enabled)
        _ = router.handle(event, store: shortcuts, keyWindow: window)
        #expect(try library.snapshot().saved.isEmpty)
        try type("0.25", in: "Duration (seconds)")
        try #require(router.handle(event, store: shortcuts, keyWindow: window))
        await Task.yield()
        let saved = try #require(library.snapshot().named("Short pause"))
        #expect(saved.values == .signal(["length": "Duration", "duration": "0.25"]))
        #expect(SignalGeneratorValues(.silence, defaults: defaults).duration == 1)
        #expect(try action("Remove Preset", in: window).enabled)
        try captureQualityWindow(window, name: "generator-presets", appearance: .aqua)
        let menu = router.controls(in: window)
        let recall = try #require(menu.first { $0.target.title.contains("Short pause") }, "\(menu.map(\.target.title))")
        try type("0.5", in: "Duration (seconds)")
        try #require(recall.perform())
        await Task.yield()
        try #require(action("Insert —", in: window).perform())
        #expect(editor.clip.frameCount == 2_000)
    }
}
