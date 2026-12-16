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
        try #require(action("Default file and folder pattern, Files", window: window).perform())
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
        #expect(bitrate.location == "Files → Default encoder options")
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
        model.show(.transport)
        await model.revealTask?.value
        model.show(.display)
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
        for menu in ["Edit", "Transport", "Tracks", "View", "Window", "Recording", "Effects", "Tools", "Analysis", "File"] {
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

extension SettingsWorkflowTests {
    @Test func recordingSectionResetsVisibleTakePreferencesAndRetainsOtherStorageChoices() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: app)
        model.show(.recording)
        let folder = Data([1, 2, 3])
        app.set(folder, forKey: "takesFolder")
        app.set(false, forKey: "keepRecordingHistory")
        app.set(30, forKey: "archivedTakeRetention")
        app.set(90, forKey: "sessionRetention")
        model.requestReset(model.entries)
        #expect(Set(model.pendingReset.map(\.key)) == ["takesFolder", "keepRecordingHistory", "archivedTakeRetention"])
        model.confirmReset()
        #expect(app.data(forKey: "takesFolder") == nil)
        #expect(app.integer(forKey: "sessionRetention") == 90)
        model.restoreReset()
        #expect(app.data(forKey: "takesFolder") == folder)
        #expect(app.integer(forKey: "archivedTakeRetention") == 30)
        #expect(app.object(forKey: "keepRecordingHistory") as? Bool == false)
    }

    @Test func resettingASectionPreservesNamedCollectionsAndWarnings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: defaults)
        // These blobs may be from a future version. No decoder or reset
        // should be able to discard the original bytes incidentally.
        let saved = Data("Saved collection".utf8)
        for key in [ExportSetup.key, EquipmentRole.libraryKey, SavedAnalysisRecipe.key] {
            defaults.set(saved, forKey: key)
            let entry = try #require(model.entries.first { $0.key == key })
            model.show(entry.pane)
            #expect(!model.resettable(model.entries).contains { $0.key == key })
            model.requestReset([entry])
            #expect(model.sheet == nil)
            #expect(defaults.data(forKey: key) == saved)
        }
        model.show(.general)
        WarningPreference.layeredAudioSave.setEnabled(false, in: defaults)
        #expect(model.resettable(model.entries).isEmpty)
    }

    @Test func resetFineNudgeUnitsDoesNotReactivateLegacyPercentUntilUndo() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: defaults)
        let distance = NavigationDistance.fineEdge
        defaults.set(7.5, forKey: distance.key(.percent))
        let unit = try #require(model.entries.first { $0.key == distance.unitKey })
        #expect(model.changed(unit))
        #expect(unit.value(in: defaults, shortcuts: model.shortcuts) == "Percent of view")
        model.requestReset([unit])
        model.confirmReset()
        #expect(!model.changed(unit))
        #expect(distance.configuredUnit(in: defaults) == .interval)
        #expect(defaults.double(forKey: distance.key(.percent)) == 7.5)
        model.restoreReset()
        #expect(distance.configuredUnit(in: defaults) == .percent)
    }

    @Test func hiddenSettingsExplainTheNextChoiceAndFollowTheCurrentDomain() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: defaults)
        let entries = Dictionary(uniqueKeysWithValues: model.entries.map { ($0.key, $0) })
        func check(_ key: String, parent: String, option: Any) throws {
            let entry = try #require(entries[key])
            let requirement = try #require(entry.prerequisite(in: defaults), "Missing prerequisite for \(key)")
            #expect(requirement.id == parent)
            #expect(entry.summary(in: defaults, shortcuts: model.shortcuts)?.contains(requirement.message) == true)
            defaults.set(option, forKey: parent)
            #expect(entry.prerequisite(in: defaults) == nil, "Still blocked for \(key)")
            defaults.removeObject(forKey: parent)
        }
        for tool in AuditionContext.Tool.allCases {
            try check(tool.key("in"), parent: tool.key("source"), option: AuditionContext.Source.custom.rawValue)
            try check(tool.key("out"), parent: tool.key("source"), option: AuditionContext.Source.custom.rawValue)
        }
        for tool in DetectionTool.allCases {
            try check(tool.key("channel"), parent: tool.key("channels"), option: DetectionOptions.Channels.one.rawValue)
        }
        for use in RecordingWarningOptions.Use.allCases where use != .waveform {
            try check(use.key(RecordingWarningOptions.thresholdKey), parent: use.key("separate"), option: true)
        }
        try check("recordTempo", parent: "recordCountIn", option: 1)
        try check("takeSplitSeconds", parent: "takeSplitRule", option: TakeFilePolicy.Rule.seconds.rawValue)
        try check("meterAverageMS", parent: "meterStyle", option: MeterProfile.Style.rms.rawValue)
        try check("ruler.secondOrigin", parent: "ruler.secondary", option: "seconds")
        try check("cutPreviewAfter", parent: "cutPreviewLinked", option: false)
    }

    @Test func searchingAHiddenChannelNumberFocusesTheRuleWithoutEnablingIt() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let model = controller.navigation
        let window = try #require(controller.window)
        let tool = DetectionTool.pauses
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(window.contentMinSize)
        let entry = try #require(model.entries.first { $0.key == tool.key("channel") })
        model.query = "pauses number"
        model.show(.analysis, setting: entry)
        await model.revealTask?.value
        let responder = try #require(window.firstResponder as? NSView)
        let rect = window.convertToScreen(responder.convert(responder.bounds, to: nil))
        func find(_ root: AnyObject) -> AnyObject? {
            if AUditControlString(root, "AXIdentifier") == tool.key("channels") { return root }
            return AUditControlChildren(root).lazy.compactMap { find($0 as AnyObject) }.first
        }
        let detail = try #require(model.detailView)
        let role = try #require(find(detail))
        let frame = AUditControlFrame(role)
        #expect(abs(frame.minX - rect.minX) <= 1 && abs(frame.midY - rect.midY) <= 1)
        #expect(!responder.visibleRect.isEmpty)
        #expect(tool.options(defaults).channels == .combined)
        let scroll = try #require(model.paneScrollView)
        let form = try #require(scroll.documentView)
        let picker = form.convert(responder.bounds, from: responder)
        let below = form.isFlipped ? form.visibleRect.maxY - picker.maxY : picker.minY - form.visibleRect.minY
        #expect(below >= 32)
        try captureQualityWindow(window, name: "settings-prerequisite-small", appearance: .aqua)
        window.setContentSize(.init(width: 940, height: 700))
        model.show(.analysis, setting: entry)
        await model.revealTask?.value
        // Frame the illustration from the header so both the prerequisite
        // and the currently unavailable field are shown in context.
        if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            let group = try #require(entry.group)
            let rect = try #require(model.headerBounds(of: group, in: form))
            let y = form.isFlipped ? rect.minY : form.bounds.maxY - rect.maxY
            model.offsets[model.pane] = max(0, y - 22)
            model.restorePosition()
            try captureQualityWindow(window, name: "settings-prerequisite", appearance: .aqua)
            window.appearance = NSAppearance(named: .darkAqua)
            window.setContentSize(.init(width: 1512, height: 930))
            await Task.yield()
            try captureQualityWindow(window, name: "settings-prerequisite-dark", appearance: .darkAqua)
        }
    }

    @Test func onlyProjectInputSettingsAcceptAndDescribeWideChannelSpans() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entries = SettingEntry.catalogue(in: defaults)
        let schema = ProjectPreferenceSchema(entries)
        let route = RecordingRoute(source: .system, firstChannel: 2, channels: 6)
        let data = try JSONEncoder().encode(route)
        for key in ["recordingInput", "dictationInput", "projectRecordingInput"] {
            let entry = try #require(entries.first { $0.key == key })
            let accepts = key == "projectRecordingInput"
            #expect(schema.accepts(key, value: data) == accepts)
            #expect(entry.display(data) == (accepts ? "Mac audio, channels 3 to 8" : "Invalid input"))
        }
    }

    @Test(arguments: [SettingsPane.recording, .devices])
    func categoryChangesKeepTheProfileInThisWindowOnly(_ pane: SettingsPane) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: defaults, suite: suite)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let key = pane == .recording ? RecordingWarningOptions.Use.dictation.key("separate") : MeterProfile.Signal.track.key("meterStyle")
        let entry = try #require(model.entries.first { $0.key == key })
        model.show(pane, setting: entry)
        await model.revealTask?.value
        model.show(.general)
        await model.revealTask?.value
        model.show(pane)
        await model.revealTask?.value
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(InterfaceShortcuts().visibleControls(in: window).contains { $0.target.controlName == key })
        #expect(!project.overrides(entry))
        #expect(defaults.object(forKey: key) == nil)
        let other = SettingsNavigation(defaults: project.defaults, project: project)
        #expect(other.warningProfile == .waveform)
        #expect(other.meterSignal == .source)
    }

    @Test func meterComparisonAndResetUseTheResultingScale() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: defaults)
        model.show(.devices)
        let entries = Dictionary(uniqueKeysWithValues: model.entries.map { ($0.key, $0) })
        for signal in MeterProfile.Signal.allCases {
            let floor = try #require(entries[signal.key("meterFloor")])
            let relative = try #require(entries[signal.key("meterRelative")])
            let style = try #require(entries[signal.key("meterStyle")])
            let hold = try #require(entries[signal.key("meterHoldSeconds")])
            let average = try #require(entries[signal.key("meterAverageMS")])
            defaults.set(MeterProfile.Style.momentary.rawValue, forKey: style.key)
            defaults.set(-48, forKey: floor.key)
            defaults.set(true, forKey: relative.key)
            #expect(floor.value(in: defaults, shortcuts: model.shortcuts) == "-48 LUFS")
            #expect(relative.value(in: defaults, shortcuts: model.shortcuts) == "LU relative to reference")
            #expect(hold.value(in: defaults, shortcuts: model.shortcuts) == "Until reset")
            #expect(average.value(in: defaults, shortcuts: model.shortcuts) == "50 ms")
            model.requestReset([floor])
            #expect(model.resetValue(for: floor) == "-60 LUFS")
            model.confirmReset()
            #expect(floor.value(in: defaults, shortcuts: model.shortcuts) == "-60 LUFS")
            model.restoreReset()
            model.requestReset([style, floor])
            #expect(model.resetValue(for: floor) == "-60 dBFS")
            model.confirmReset()
            #expect(floor.value(in: defaults, shortcuts: model.shortcuts) == "-60 dBFS")
        }
    }

    @Test func resettingWarningsCanBeUndoneWithoutChangingOtherSettings() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsNavigation(defaults: defaults)
        model.show(.general)
        WarningPreference.layeredAudioSave.setEnabled(false, in: defaults)
        model.shortcuts.warnAboutVoiceOverShortcuts = false
        defaults.set(30, forKey: "recoveryDelay")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let form = GeneralSettings(defaults: defaults, shortcuts: model.shortcuts, speech: speech)
            .environment(model)
            .defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(form))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 640, height: 620))
        func resetButton() throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            return try #require(InterfaceShortcuts().controls(in: window).first { $0.target.controlName == "settings.resetWarnings" })
        }
        let reset = try resetButton()
        #expect(reset.perform())
        await Task.yield()
        #expect(WarningPreference.layeredAudioSave.enabled(in: defaults))
        #expect(model.shortcuts.warnAboutVoiceOverShortcuts)
        #expect(try !resetButton().enabled)
        model.restoreReset()
        await Task.yield()
        #expect(!WarningPreference.layeredAudioSave.enabled(in: defaults))
        #expect(!model.shortcuts.warnAboutVoiceOverShortcuts)
        #expect(try resetButton().enabled)
        #expect(defaults.integer(forKey: "recoveryDelay") == 30)
        #expect(model.undoReset == nil)
    }

    @Test func searchingForADictationThresholdRevealsTheSeparateWarningsSwitch() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let use = RecordingWarningOptions.Use.dictation
        let key = use.key(RecordingWarningOptions.thresholdKey)
        let entry = try #require(model.entries.first { $0.key == key })
        model.show(.recording, setting: entry)
        await model.revealTask?.value
        #expect(model.expandedGroups == [.inputWarnings])
        #expect(defaults.object(forKey: key) == nil)
        #expect(defaults.object(forKey: use.key("separate")) == nil)
        let toggle = try #require(InterfaceShortcuts().visibleControls(in: window).first {
            $0.target.controlName == use.key("separate") && $0.target.controlAction == "Activate"
        })
        // AXPress can report false even after the native switch changed.
        // Check the value that must actually reach this warning profile.
        _ = toggle.perform()
        await Task.yield()
        #expect(defaults.bool(forKey: use.key("separate")))
        model.show(.recording, setting: entry)
        await model.revealTask?.value
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("-45", replacementRange: field.selectedRange())
        field.insertNewline(nil)
        #expect(defaults.double(forKey: key) == -45)
        #expect(defaults.object(forKey: RecordingWarningOptions.thresholdKey) == nil)
    }

    @Test func legacyPlaybackTransfersStillRestoreTheRecordButtonPreference() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: defaults, suite: suite)
        let key = "recordButtonDictation"
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "version": 1, "sections": ["transport"], "values": [key: true]
        ], format: .binary, options: 0)
        try ProjectSettingTransfer.apply(data, to: project, panes: [.transport], replacing: false)
        #expect(project.defaults.bool(forKey: key))
        let current = try ProjectSettingTransfer.capture(project, panes: [.recording])
        let recipient = ProjectPreferences(application: defaults, suite: suite)
        try ProjectSettingTransfer.apply(current, to: recipient, panes: [.recording], replacing: false)
        #expect(recipient.defaults.bool(forKey: key))
        let playbackOnly = try ProjectSettingTransfer.capture(project, panes: [.transport])
        try ProjectSettingTransfer.apply(playbackOnly, to: recipient, panes: [.transport], replacing: true)
        #expect(recipient.defaults.bool(forKey: key))
    }
}
