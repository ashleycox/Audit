import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SettingsWorkflowTests {
    @Test func settingsRefreshOnTheMainThreadAfterABackgroundPreferenceChange() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let model = controller.navigation
        let revision = model.revision
        // Observe the settings model before changing preferences off the main actor. This captures where the
        // invalidation is delivered as well as whether a refresh takes place.
        withObservationTracking { _ = model.revision } onChange: {
            #expect(Thread.isMainThread)
        }
        await Self.changeEditingPreference(in: domain)
        #expect(model.revision > revision)
    }

    @concurrent private static func changeEditingPreference(in domain: String) async {
        UserDefaults(suiteName: domain)?.set(true, forKey: "timelineEditAllTracks")
    }

    private func action(_ title: String, verb: String = "Activate", window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let all = InterfaceShortcuts().controls(in: window)
        return try #require(all.first {
            $0.target.title.contains(title) && $0.target.title.hasSuffix("— " + verb)
        }, "Missing \(title) (\(verb)).")
    }

    @Test func changingAnEditingControlMakesItResettableInTheOpenWindow() async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set("editing", forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        #expect(try !action("Reset Section", window: window).perform())
        let change = try action("Select all tracks when opening a project", window: window)
        #expect(change.perform())
        #expect(defaults.bool(forKey: "timelineEditAllTracks"))
        await Task.yield()
        #expect(try action("Show changed settings", window: window).perform())
        let changed = try action("Select all tracks when opening a project, Editing", window: window)
        #expect(changed.perform())
        #expect(try action("Reset Section", window: window).perform())
        try #require(controller.navigation.sheet == .reset)
        controller.navigation.confirmReset()
        #expect(!defaults.bool(forKey: "timelineEditAllTracks"))
        #expect(try !action("Reset Section", window: window).perform())
    }

    @Test(arguments: [EncoderSettings.MP3Mode.variable, .constant])
    func searchOpensTheRequestedEncoderFieldOrItsPrerequisite(_ mode: EncoderSettings.MP3Mode) async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        var initial = EncoderSettings(encoding: .mp3)
        initial.mp3Mode = mode
        initial.save(in: defaults)
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        try #require(action("Search settings", verb: "Focus", window: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("MP3 bitrate", replacementRange: editor.selectedRange())
        let target = try action("MP3 · Target bitrate", window: window)
        #expect(target.perform())
        await controller.navigation.revealTask?.value
        #expect(controller.selectedPane == .files)
        let expected = mode == .variable ? "encoder.mp3.mode" : "encoder.bitrate"
        _ = try action(expected, window: window)
        let view = try #require(window.firstResponder as? NSView)
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        let content = try #require(window.contentView)
        func find(_ root: AnyObject) -> AnyObject? {
            if AUditControlString(root, "AXIdentifier") == expected { return root }
            return AUditControlChildren(root).lazy.compactMap { find($0 as AnyObject) }.first
        }
        let item = try #require(find(content))
        let fieldFrame = AUditControlFrame(item)
        #expect(view !== content && abs(fieldFrame.minX - rect.minX) <= 1 && abs(fieldFrame.midY - rect.midY) <= 1)
        #expect(EncoderSettings.defaults(for: .mp3, in: defaults) == initial)
        if let folder = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"], mode == .variable {
            let content = try #require(window.contentView)
            for (name, size, appearance) in [("compact", NSSize(width: 760, height: 400), NSAppearance.Name.aqua),
                                             ("large", NSSize(width: 1360, height: 820), .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(size)
                content.layoutSubtreeIfNeeded()
                let result = try action("MP3 · Target bitrate", window: window)
                try #require(result.perform())
                await controller.navigation.revealTask?.value
                content.layoutSubtreeIfNeeded()
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(filePath: folder).appending(path: "encoder-search-" + name + ".png"))
            }
        }
    }

    @Test func savingAProjectFromSettingsCreatesAnEmptyEditableProjectWithItsRouting() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let doc = TimelineDocument()
        doc.newProjectDefaults = defaults
        doc.makeWindowControllers()
        defer { doc.close() }
        let originalWindow = ApplicationActions.lastEditorWindow
        defer { ApplicationActions.lastEditorWindow = originalWindow }
        ApplicationActions.lastEditorWindow = doc.windowControllers.first?.window
        let asset = UUID(), group = TrackFolder(name: "Interviews")
        let route = RecordingRoute(source: .device("fixture"), firstChannel: 2, channels: 1)
        let track = TimelineTrack(name: "Guest", regions: [.init(asset: asset, name: "Audio", start: 0, source: 0..<1)],
                                  gainDB: -2, armed: true, input: route, folderID: group.id, format: .mono)
        let project = TimelineProject(sampleRate: 96_000, tracks: [track], assets: [asset: try AudioClip(samples: [[0.5]], sampleRate: 96_000)],
                                      masterGainDB: -1, folders: [group])
        try #require(doc.session).load(project)
        defaults.set("templates", forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        #expect(try action("Template name", verb: "Focus", window: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("Interview", replacementRange: editor.selectedRange())
        #expect(try action("Save Current Project as Template", window: window).perform())
        #expect(defaults.string(forKey: "newProjectTemplate") == "Interview")
        let newDoc = TimelineDocument()
        newDoc.newProjectDefaults = defaults
        newDoc.makeWindowControllers()
        defer { newDoc.close() }
        let instance = try #require(newDoc.session?.project)
        let saved = try #require(instance.tracks.first)
        #expect(instance.sampleRate == 96_000 && instance.assets.isEmpty && instance.duration == 0 && instance.masterGainDB == -1)
        #expect(saved.name == "Guest" && saved.regions.isEmpty && saved.input == route && saved.folderID == group.id && !saved.armed)
        let package = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        defer { try? FileManager.default.removeItem(at: package) }
        try newDoc.write(to: package, ofType: SoundDocument.projectType)
        let reopened = TimelineDocument()
        reopened.newProjectDefaults = defaults
        try reopened.read(from: package, ofType: SoundDocument.projectType)
        reopened.makeWindowControllers()
        defer { reopened.close() }
        #expect(reopened.session?.project.tracks.first?.input == route)
        #expect(reopened.session?.project.folders.first?.name == "Interviews")
        #expect(try action("Reset Section", window: window).perform())
        try #require(controller.navigation.sheet == .reset)
        controller.navigation.confirmReset()
        #expect(try DocumentDefaults.templates(in: defaults).map(\.name) == ["Interview"])
        #expect(DocumentDefaults.newProject(in: defaults).tracks.isEmpty)
    }

    @Test func typingAfterChoosingASearchResultEditsTheSettingAndMakesItResettable() async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        try #require(action("Search settings", verb: "Focus", window: window).perform())
        let search = try #require(window.firstResponder as? NSTextView)
        search.insertText("file and folder pattern", replacementRange: search.selectedRange())
        // Select a search result through its exposed action and wait for the reveal task. The next
        // keystrokes should go to the revealed field.
        try #require(action("Default file and folder pattern, Files & Export", window: window).perform())
        await controller.navigation.revealTask?.value
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("{track_number}/{track_name}", replacementRange: field.selectedRange())
        #expect(defaults.string(forKey: "exportPathPattern") == "{track_number}/{track_name}")
        #expect(controller.navigation.query == "file and folder pattern")
        try #require(action("Reset Section", window: window).perform())
        try #require(controller.navigation.sheet == .reset)
        controller.navigation.confirmReset()
        #expect(defaults.object(forKey: "exportPathPattern") == nil)
    }

    @Test func unreadableTemplateDataSurvivesEnteringAnotherTemplateName() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let bytes = Data("unrecognised library".utf8)
        defaults.set(bytes, forKey: "projectTemplates")
        defaults.set("templates", forKey: "lastSettingsPane")
        let doc = TimelineDocument()
        doc.newProjectDefaults = defaults
        doc.makeWindowControllers()
        defer { doc.close() }
        let previous = ApplicationActions.lastEditorWindow
        defer { ApplicationActions.lastEditorWindow = previous }
        ApplicationActions.lastEditorWindow = doc.windowControllers.first?.window
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        try #require(action("Template name", verb: "Focus", window: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("New project", replacementRange: editor.selectedRange())
        #expect(try !action("Save Current Project as Template", window: window).perform())
        #expect(defaults.data(forKey: "projectTemplates") == bytes)
        if let folder = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"] {
            let view = try #require(window.contentView)
            for (name, size, appearance) in [
                ("compact", NSSize(width: 760, height: 400), NSAppearance.Name.aqua),
                ("large", NSSize(width: 1050, height: 720), NSAppearance.Name.darkAqua)
            ] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(size)
                view.layoutSubtreeIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(filePath: folder).appending(path: "templates-unreadable-" + name + ".png"))
            }
        }
    }

    @Test func individualEncoderOptionsHaveAccurateSearchValuesAndIndependentResets() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let navigation = SettingsNavigation(defaults: defaults)
        let entries = SettingEntry.catalogue(in: defaults)
        #expect(Set(entries.filter { $0.matches("dither") }.compactMap(\.encoder)) == Set([.wave, .aiff, .flac, .alac]))
        #expect(entries.filter { $0.matches("Opus dither") }.isEmpty)
        let entry = try #require(entries.first { $0.matches("mp3 target bitrate") })
        var settings = EncoderSettings(encoding: .mp3)
        settings.mp3Mode = .constant
        settings.bitrate = 128_000
        settings.save(in: defaults)
        #expect(entry.summary(in: defaults, shortcuts: navigation.shortcuts)?.contains("128 kbps") == true)
        #expect(entry.summary(in: defaults, shortcuts: navigation.shortcuts)?.contains("Automatic") == true)
        #expect(entry.changed(in: defaults, shortcuts: navigation.shortcuts))
        navigation.reset([entry])
        let restored = EncoderSettings.defaults(for: .mp3, in: defaults)
        #expect(restored.bitrate == 0 && restored.mp3Mode == .constant)
        #expect(!entry.changed(in: defaults, shortcuts: navigation.shortcuts))
    }

    @Test func resettingUpgradedVoiceOverChoicesRestoresTheActualFactoryBehaviour() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set(false, forKey: "announceMarkers")
        defaults.set(true, forKey: SpeechEvent.finish.key(.playing))
        let navigation = SettingsNavigation(defaults: defaults)
        let changed = SettingEntry.catalogue(in: defaults).filter {
            $0.pane == .accessibility && $0.changed(in: defaults, shortcuts: navigation.shortcuts)
        }
        #expect(changed.count == 9 && SpeechEvent.finish.enabled(in: .playing, defaults: defaults))
        #expect(!SpeechEvent.start.enabled(in: .paused, defaults: defaults))
        navigation.reset(changed)
        #expect(SpeechEvent.start.enabled(in: .paused, defaults: defaults))
        #expect(SpeechEvent.finish.enabled(in: .stopped, defaults: defaults))
        #expect(!SpeechEvent.clipping.enabled(in: .recording, defaults: defaults))
    }
}

extension SettingsWorkflowTests {
    @Test func searchIndexesSubsectionsUnitsEffectsAndPrerequisites() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entries = SettingEntry.catalogue(in: defaults)
        for (query, key) in [("ripple", "closeGapAfterDelete"), ("count in", "recordCountIn"), ("countin", "recordCountIn"),
                             ("true peak", "meterStyle"), ("scratch disk", "scratchFolder"), ("silence", "detection.find.quiet"),
                             ("unavailable device", "playbackDevice"), ("seconds Match interval", "timing.interval")] {
            #expect(entries.contains { $0.key == key && $0.matches(query) }, "Missing \(key) for \(query)")
        }
        let bitrate = try #require(entries.first { $0.encoder == .mp3 && $0.matches("bitrate") })
        #expect(bitrate.location == "Files & Export → Default encoder options")
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    }

    @Test func leavingAndReturningToAPaneRestoresItsOffsetOnlyInThatWindow() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("display", forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        let model = controller.navigation
        window.setContentSize(.init(width: 760, height: 400))
        window.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(model.paneScrollView)
        scroll.contentView.scroll(to: .init(x: 0, y: 192))
        scroll.reflectScrolledClipView(scroll.contentView)
        model.retainPosition()
        let saved = try #require(model.offsets[.display])
        #expect(saved > 0)
        #expect(model.move(from: .display, by: -1) == .transport)
        await model.revealTask?.value
        #expect(model.move(from: .transport, by: 1) == .display)
        await model.revealTask?.value
        model.retainPosition()
        #expect(abs((model.offsets[.display] ?? 0) - saved) < 2)
        #expect(SettingsNavigation(defaults: defaults).offsets.isEmpty)
        model.query = "scratch"
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == "scratchFolder" })
        model.show(.storage, setting: entry)
        await model.revealTask?.value
        try captureQualityWindow(window, name: "settings-search-small", appearance: .aqua)
        window.setContentSize(.init(width: 900, height: 752))
        model.show(.storage, setting: entry)
        await model.revealTask?.value
        model.offsets[.storage] = 0
        model.restorePosition()
        try captureQualityWindow(window, name: "settings-search", appearance: .aqua)
        window.setContentSize(.init(width: 1080, height: 680))
        try captureQualityWindow(window, name: "settings-search-dark", appearance: .darkAqua)
    }
}

extension SettingsWorkflowTests {
    @Test func contextHelpResolvesTheManualsNamedDestinations() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entries = SettingEntry.catalogue(in: defaults)
        for key in ["recordCountIn", "scratchFolder", "closeGapAfterDelete", WorkPrivacy.analysis] {
            let entry = try #require(entries.first { $0.key == key })
            let anchor = await HelpDestination.resolve(entry.helpKeys)
            #expect(anchor?.hasPrefix("setting-") == true, "No paragraph for \(key)")
        }
        for menu in ["Edit", "Controls", "View", "Window", "Recording", "Effects", "Tools", "Analysis", "File"] {
            for topic in Set(EditorCommand.allCases.map { $0.helpTopic(menu: menu) }) {
                #expect(await HelpDestination.resolve([topic]) == topic)
            }
        }
    }
}

extension SettingsWorkflowTests {
    @Test(arguments: [false, true])
    func undoRestoresOnlyReviewedEncoderFields(_ project: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = project ? ProjectPreferences(application: defaults, suite: suite) : nil
        let model = SettingsNavigation(defaults: owner?.defaults ?? defaults, project: owner)
        model.show(.files)
        var mp3 = EncoderSettings(encoding: .mp3)
        mp3.mp3Mode = .constant
        mp3.bitrate = 128_000
        mp3.save(in: model.defaults)
        let options = model.encoderEntries(for: .mp3)
        let bitrate = try #require(options.first { $0.option?.id == "encoder.bitrate" })
        model.requestReset([bitrate])
        model.confirmReset()
        var settings = EncoderSettings.defaults(for: .mp3, in: model.defaults)
        #expect(settings.bitrate == 0)
        settings.includeTags = false
        settings.save(in: model.defaults)
        model.restoreReset()
        let restored = EncoderSettings.defaults(for: .mp3, in: model.defaults)
        #expect(restored.bitrate == 128_000)
        #expect(!restored.includeTags)
        #expect(restored.mp3Mode == .constant)
    }

    @Test func resetFormatShowsDependenciesAndPreservesOtherFormats() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let prefs = ProjectPreferences(application: app, suite: suite)
        let model = SettingsNavigation(defaults: prefs.defaults, project: prefs)
        model.show(.files)
        var other = EncoderSettings(encoding: .wave)
        other.includeTags = false
        other.save(in: prefs.defaults)
        var mp3 = EncoderSettings(encoding: .mp3)
        mp3.mp3Mode = .constant
        mp3.bitrate = 128_000
        mp3.save(in: prefs.defaults)
        let controls = EncoderResetControls(model: model, format: .mp3).padding(10)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(controls.shortcutScope("Project Settings")))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: "Project Settings", name: "encoder.defaults.resetFormat", action: "Activate")
        #expect(SettingsReviewShortcuts.targets.contains(target))
        let reset = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        #expect(reset.perform())
        #expect(model.pendingReset.count == 2)
        #expect(model.encoderConsequences.count == 2)
        #expect(EncoderSettings.defaults(for: .mp3, in: prefs.defaults).bitrate == 128_000)
        try inspectEditSheet(SettingsResetView(model: model), "encoder-review", 580, 390)
        model.confirmReset()
        #expect(EncoderSettings.defaults(for: .mp3, in: prefs.defaults).mp3Mode == .variable)
        #expect(ProjectEncoderOverrides.read(.mp3, in: prefs.defaults) == nil)
        #expect(!EncoderSettings.defaults(for: .wave, in: prefs.defaults).includeTags)
    }
}
