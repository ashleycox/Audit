import AppKit
import Testing
@testable import AUdit

@MainActor struct ProjectPreferencesTests {
    @Test func inheritOverrideSaveReopenAndReset() throws {
        let domain = UUID().uuidString
        let application = try #require(UserDefaults(suiteName: domain))
        defer { application.removePersistentDomain(forName: domain) }
        application.set(2, forKey: "rewindSpeed")
        let prefs = ProjectPreferences(application: application, suite: domain)
        let session = TimelineSession(preferences: prefs)
        session.load(TimelineProject())
        #expect(session.defaults.integer(forKey: "rewindSpeed") == 2)
        #expect(session.canPerform(.projectSettings))
        session.defaults.set(5, forKey: "rewindSpeed")
        session.defaults.set("test", forKey: "shortcutLibrary.v1")
        #expect(application.integer(forKey: "rewindSpeed") == 2)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".audit")
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(session.project, to: url)
        let next = ProjectPreferences(application: application, suite: domain)
        next.load(try TimelineArchive.read(from: url).preferences)
        #expect(next.defaults.integer(forKey: "rewindSpeed") == 5)
        #expect(next.defaults.string(forKey: "shortcutLibrary.v1") != "test")
        let navigation = SettingsNavigation(defaults: next.defaults, project: next)
        #expect(!navigation.panes.contains(.shortcuts))
        navigation.reset(SettingEntry.catalogue(in: next.defaults).filter { $0.pane == .transport })
        #expect(next.defaults.integer(forKey: "rewindSpeed") == 2)
        #expect(session.defaults.integer(forKey: "rewindSpeed") == 5)
    }

    @Test func window() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let prefs = ProjectPreferences(application: app, suite: suite)
        let controller = SettingsWindowController(defaults: prefs.defaults, project: prefs)
        let window = try #require(controller.window)
        defer { controller.close() }
        window.appearance = NSAppearance(named: .aqua)
        controller.navigation.show(.editing)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "project-settings", appearance: .aqua)
        window.setContentSize(window.contentMinSize)
        try captureQualityWindow(window, name: "project-settings-small", appearance: .darkAqua)
    }
}

extension ProjectPreferencesTests {
    @Test func recordingActorReadsOnlyItsProject() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        app.set("Default take", forKey: "takeName")
        let first = ProjectPreferences(application: app, suite: suite)
        let second = ProjectPreferences(application: app, suite: suite)
        first.defaults.set("Interview", forKey: "takeName")
        let domain = first.domain
        let name = await Task.detached { RecordingPreferences.takeName(in: domain.open()) }.value
        #expect(name.hasPrefix("Interview-"))
        #expect(RecordingPreferences.takeName(in: second.defaults).hasPrefix("Default take-"))
        #expect(app.string(forKey: "takeName") == "Default take")
    }

    @Test func undoOfTrackEditKeepsLaterPreferences() throws {
        let prefs = ProjectPreferences()
        let session = TimelineSession(preferences: prefs)
        session.load(TimelineProject())
        let undo = UndoManager()
        session.undoManager = undo
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        var project = session.project
        project.tracks.append(.init(name: "Test"))
        #expect(session.commit(project, action: "Add Track"))
        undo.endUndoGrouping()
        prefs.defaults.set("Interview", forKey: "takeName")
        let stored = try #require(session.project.preferences)
        undo.undo()
        #expect(session.project.tracks.isEmpty)
        #expect(session.project.preferences == stored)
        undo.redo()
        #expect(session.project.preferences == stored)
    }

    @Test func folderCapabilitiesStayLocal() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let prefs = ProjectPreferences(application: app, suite: domain)
        let session = TimelineSession(preferences: prefs)
        session.load(TimelineProject())
        let bookmark = Data("private folder bookmark".utf8)
        prefs.defaults.set(bookmark, forKey: "takesFolder")
        let saved = try #require(session.project.preferences)
        #expect(saved.range(of: bookmark) == nil)
        let copy = ProjectPreferences(application: app, suite: domain)
        copy.load(saved)
        #expect(copy.defaults.data(forKey: "takesFolder") == bookmark)
        #expect(app.data(forKey: "takesFolder") == nil)
    }
}

extension ProjectPreferencesTests {
    @Test func recoveryDeadlinesBelongToTheirDocuments() throws {
        let a = TimelineDocument(), b = TimelineDocument()
        defer { a.close(); b.close() }
        let first = TimelineSession(preferences: ProjectPreferences())
        let second = TimelineSession(preferences: ProjectPreferences())
        a.attach(first)
        b.attach(second)
        let global = NSDocumentController.shared.autosavingDelay
        first.defaults.set(9, forKey: "recoveryDelay")
        second.defaults.set(120, forKey: "recoveryDelay")
        #expect(first.recoverySchedule.interval == 9)
        #expect(second.recoverySchedule.interval == 120)
        first.defaults.set(18, forKey: "recoveryDelay")
        #expect(first.recoverySchedule.interval == 18)
        #expect(NSDocumentController.shared.autosavingDelay == global)
        a.updateChangeCount(.changeCleared)
        #expect(first.recoverySchedule.interval == nil)
        #expect(second.recoverySchedule.interval == 120)
    }

    @Test func liveListeningFollowsOverridesAndResets() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let a = ProjectPreferences(application: app, suite: suite)
        let b = ProjectPreferences(application: app, suite: suite)
        let first = ListeningModePreferences(defaults: a.defaults)
        let second = ListeningModePreferences(defaults: b.defaults)
        a.defaults.set(PlaybackChannelMode.mono.rawValue, forKey: PlaybackChannelMode.key)
        app.set(PlaybackChannelMode.leftToBoth.rawValue, forKey: PlaybackChannelMode.key)
        #expect(first.routing.mode == .mono)
        #expect(second.routing.mode == .leftToBoth)
        a.defaults.removeObject(forKey: PlaybackChannelMode.key)
        #expect(first.routing.mode == .leftToBoth)
    }

    @Test func settingsAloneCanRequireSavingAProject() throws {
        let document = SoundDocument()
        defer { document.close() }
        let session = TimelineSession(preferences: ProjectPreferences())
        document.timelineSession = session
        document.originalTimelineRevision = session.revision
        #expect(!document.needsProjectDestination)
        session.defaults.set(9, forKey: "recoveryDelay")
        #expect(document.needsProjectDestination)
        #expect(document.originalTimelineRevision == session.revision)
        session.defaults.removeObject(forKey: "recoveryDelay")
        #expect(!document.needsProjectDestination)
    }
}

extension ProjectPreferencesTests {
    @Test func parallelRendersKeepSeparateScratchFolders() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = ProjectPreferences(), b = ProjectPreferences()
        let first = root.appending(path: "One", directoryHint: .isDirectory)
        let second = root.appending(path: "Two", directoryHint: .isDirectory)
        for (preferences, folder) in [(a, first), (b, second)] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            preferences.defaults.set(try WorkingFolders.bookmark(for: folder), forKey: "scratchFolder")
        }
        let one = WorkingFolders.task(in: a.defaults) { await Self.workerFolder() }
        let two = WorkingFolders.task(in: b.defaults) { await Self.workerFolder() }
        #expect(await one.value == first.resolvingSymlinksInPath())
        #expect(await two.value == second.resolvingSymlinksInPath())
    }

    @concurrent private static func workerFolder() async -> URL {
        WorkingFolders.scratch().resolvingSymlinksInPath()
    }
}

extension ProjectPreferencesTests {
    @Test func settingsCannotRetargetAnotherDocument() throws {
        let owner = TimelineDocument()
        let other = TimelineDocument()
        defer { owner.close(); other.close() }
        let prefs = ProjectPreferences()
        let session = TimelineSession(preferences: prefs)
        owner.attach(session)
        let documentWindow = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 500),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        documentWindow.isReleasedWhenClosed = false
        owner.addWindowController(NSWindowController(window: documentWindow))
        let settings = SettingsWindowController(defaults: prefs.defaults, project: prefs)
        defer { settings.close() }
        settings.attach(session)
        #expect(settings.navigation.ownerWindow === documentWindow)
        let second = TimelineSession(preferences: ProjectPreferences())
        other.attach(second)
        settings.attach(second)
        #expect(settings.navigation.owner == nil)
        #expect(settings.navigation.ownerWindow == nil)
        settings.attach(session)
        settings.attach(nil)
        #expect(settings.navigation.ownerWindow == nil)
    }

    @Test func revealingAnEncoderSettingOnlyChangesTheOriginatingPane() async throws {
        let first = ProjectPreferences(), second = ProjectPreferences()
        let a = SettingsWindowController(defaults: first.defaults, project: first)
        let b = SettingsWindowController(defaults: second.defaults, project: second)
        defer { a.close(); b.close() }
        let firstWindow = try #require(a.window), secondWindow = try #require(b.window)
        func hasMP3(_ window: NSWindow) -> Bool {
            window.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: window).contains { $0.target.title.contains("encoder.mp3.mode") }
        }
        b.navigation.show(.files)
        await b.navigation.revealTask?.value
        #expect(!hasMP3(secondWindow))
        let option = try #require(SettingEntry.catalogue(in: first.defaults).first { $0.matches("MP3 target bitrate") })
        a.navigation.show(.files, setting: option)
        await a.navigation.revealTask?.value
        #expect(hasMP3(firstWindow))
        #expect(!hasMP3(secondWindow))
        #expect(b.navigation.reveal == nil)
    }

    @Test func compactSettingsRevealsLowerPanes() async throws {
        let project = ProjectPreferences()
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        window.setContentSize(.init(width: 760, height: 400))
        controller.navigation.show(.storage)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "settings-bottom-pane", appearance: .darkAqua)
        window.setContentSize(.init(width: 1440, height: 900))
        try captureQualityWindow(window, name: "settings-bottom-large", appearance: .aqua)
    }
}

extension ProjectPreferencesTests {
    @Test func archivePreservesDeliveryLayoutAndEffectChoices() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let original = ProjectPreferences(application: app, suite: domain)
        let session = TimelineSession(preferences: original)
        session.load(TimelineProject())
        let target = DeliverySpecification(sampleRate: 44_100, maximumTruePeak: -2)
        target.save(for: .wave, in: session.defaults)
        let controls = ["trackHeader.mute", "trackHeader.solo", "trackHeader.arm", "trackHeader.settings",
                        "trackHeader.meter", "showEditorTransport", "showSelectionControls"]
        for key in controls { session.defaults.set(false, forKey: key) }
        let layouts = try JSONEncoder().encode(["Editing": WaveformWindowLayout(defaults: session.defaults)])
        session.defaults.set(layouts, forKey: "documentLayouts")
        session.defaults.set("cut", forKey: CommandHistory.projectKey)
        session.defaults.set("ignore", forKey: "shortcutLibrary.v1")
        let effect = EffectDefinition.basic(.gain)
        let presetKey = "effect.presets." + effect.title
        let values = ["gain": -3.0]
        app.set(["Dialogue": values], forKey: presetKey)
        session.defaults.set("preset.Dialogue", forKey: "effect.start." + effect.title)
        session.defaults.set(values, forKey: "effect.last." + effect.title)
        let chains = try JSONEncoder().encode(["Chain": [BuiltInStep(title: effect.title, values: values)]])
        session.defaults.set(chains, forKey: "builtInChains")
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".audit")
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(session.project, to: url)
        app.set(["Dialogue": ["gain": 1.0]], forKey: presetKey)
        let other = ProjectPreferences(application: app, suite: domain)
        other.load(try TimelineArchive.read(from: url).preferences)
        #expect(DeliverySpecification.saved(for: .wave, in: other.defaults) == target)
        #expect(DeliverySpecification.saved(for: .wave, in: app) == DeliverySpecification())
        #expect(other.defaults.data(forKey: "documentLayouts") == layouts)
        for key in controls { #expect(other.defaults.object(forKey: key) as? Bool == false) }
        #expect(other.defaults.string(forKey: CommandHistory.projectKey) == "cut")
        #expect(other.defaults.string(forKey: "shortcutLibrary.v1") != "ignore")
        #expect(EffectPreferences.initial(effect, channels: 1, defaults: other.defaults)["gain"] == -3)
        #expect(other.defaults.dictionary(forKey: "effect.last." + effect.title) as? [String: Double] == values)
        #expect(other.defaults.data(forKey: "builtInChains") == chains)
    }

    @Test func resettingOneEncoderFieldResumesLiveInheritanceOnlyForThatField() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let prefs = ProjectPreferences(application: app, suite: domain)
        let session = TimelineSession(preferences: prefs)
        session.load(TimelineProject())
        var mp3 = EncoderSettings(encoding: .mp3)
        mp3.mp3Mode = .constant
        mp3.bitrate = 128_000
        mp3.save(in: prefs.defaults)
        let options = SettingEntry.catalogue(in: prefs.defaults).filter { $0.encoder == .mp3 && $0.option != nil }
        let bitrate = try #require(options.first { $0.option?.id == "encoder.bitrate" })
        #expect(options.filter { prefs.overrides($0) }.count == 2)
        prefs.reset([bitrate])
        #expect(!prefs.overrides(bitrate))
        let loaded = ProjectPreferences(application: app, suite: domain)
        loaded.load(session.project.preferences)
        var parent = EncoderSettings(encoding: .mp3)
        parent.bitrate = 192_000
        parent.includeTags = false
        parent.save(in: app)
        let resolved = EncoderSettings.defaults(for: .mp3, in: loaded.defaults)
        #expect(resolved.mp3Mode == .constant)
        #expect(resolved.bitrate == 192_000)
        #expect(!resolved.includeTags)
        loaded.pin(bitrate)
        parent.bitrate = 256_000
        parent.save(in: app)
        #expect(EncoderSettings.defaults(for: .mp3, in: loaded.defaults).bitrate == 192_000)
    }

    @Test func olderEncoderProfilesRemainFrozenUntilReset() throws {
        var aac = EncoderSettings(encoding: .aac)
        aac.bitrate = 192_000
        let prefs = ProjectPreferences()
        let data = try PropertyListSerialization.data(fromPropertyList: [EncoderSettings.key(.aac): JSONEncoder().encode(aac)],
                                                       format: .binary, options: 0)
        prefs.load(data)
        #expect(EncoderSettings.defaults(for: .aac, in: prefs.defaults) == aac)
        let entries = SettingEntry.catalogue(in: prefs.defaults).filter { $0.encoder == .aac }
        #expect(entries.allSatisfy { prefs.overrides($0) })
        prefs.reset(entries)
        #expect(!entries.contains { prefs.overrides($0) })
    }
}

extension ProjectPreferencesTests {
    @Test func nativeApplicationDomainInheritance() throws {
        // Probe a disposable, unregistered key in the actual host domain. A
        // named test suite alone cannot exercise Foundation's own-bundle path.
        let key = "plugin.editor.vst3." + UUID().uuidString
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: key) }
        defaults.set("parameters", forKey: key)
        let project = ProjectPreferences()
        #expect(project.defaults.string(forKey: key) == "parameters")
        defaults.set("vendor", forKey: key)
        #expect(project.defaults.string(forKey: key) == "vendor")
        #expect(project.domain.open().string(forKey: key) == "vendor")
    }

    @Test func deliverySearchRevealsRequirementsForTheRequestedFormat() async throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let project = ProjectPreferences(application: app, suite: domain)
        let specification = DeliverySpecification(sampleRate: 44_100, maximumTruePeak: -2)
        specification.save(for: .flac, in: project.defaults)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { controller.close() }
        let entry = try #require(SettingEntry.catalogue(in: project.defaults).first { $0.matches("FLAC true peak") })
        window.appearance = NSAppearance(named: .aqua)
        controller.navigation.show(.files, setting: entry)
        await controller.navigation.revealTask?.value
        #expect(controller.navigation.changed(entry))
        #expect(InterfaceShortcuts().controls(in: window).contains { $0.target.title.contains("Edit FLAC Delivery Specification") })
        try captureQualityWindow(window, name: "settings-delivery", appearance: .aqua)
        window.setContentSize(.init(width: 760, height: 400))
        controller.navigation.show(.files, setting: entry)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "settings-delivery-compact", appearance: .darkAqua)
        controller.navigation.reset([entry])
        #expect(DeliverySpecification.saved(for: .flac, in: project.defaults) == DeliverySpecification())
    }
}

extension ProjectPreferencesTests {
    @Test func unresolvedFoldersNeverInheritAnotherDestination() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bookmark = try WorkingFolders.bookmark(for: folder)
        let ids = Dictionary(uniqueKeysWithValues: ProjectPreferenceSchema.folders.map { ($0, UUID().uuidString) })
        for key in ids.keys { app.set(bookmark, forKey: key) }
        let data = try PropertyListSerialization.data(fromPropertyList: ids, format: .binary, options: 0)
        let prefs = ProjectPreferences(application: app, suite: suite)
        var edits = 0
        prefs.changed = { _ in edits += 1 }
        prefs.load(data)
        for key in ids.keys { #expect(prefs.needsLocalFolder(key)) }
        let controller = SettingsWindowController(defaults: prefs.defaults, project: prefs)
        defer { controller.close() }
        controller.navigation.show(.storage)
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 900, height: 770))
        try captureQualityWindow(window, name: "project-folders", appearance: .aqua)
        window.setContentSize(window.contentMinSize)
        window.contentView?.layoutSubtreeIfNeeded()
        await controller.navigation.revealTask?.value
        await Task.yield()
        try captureQualityWindow(window, name: "project-folders-small", appearance: .darkAqua)
        #expect(throws: (any Error).self) { try WorkingFolders.takes(in: prefs.domain.open()) }
        #expect(WorkingFolders.scratch(in: prefs.defaults) == FileManager.default.temporaryDirectory)
        prefs.selectFolder(bookmark, for: "takesFolder")
        #expect(!prefs.needsLocalFolder("takesFolder"))
        #expect(edits == 0)
        prefs.load(data)
        #expect(!prefs.needsLocalFolder("takesFolder"))
        let actual = try WorkingFolders.takes(in: prefs.domain.open(), create: false)
        #expect(actual.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
        prefs.defaults.removeObject(forKey: "scratchFolder")
        #expect(!prefs.overrides(key: "scratchFolder"))
        #expect(prefs.defaults.data(forKey: "scratchFolder") == bookmark)
        #expect(edits == 1)
    }
}

extension ProjectPreferencesTests {
    @Test func portableSectionsMergeOrReplaceOnlyTheReviewedProjectKeys() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        app.set(12.0, forKey: "snapSearchMS")
        let first = ProjectPreferences(application: app, suite: suite)
        first.defaults.set(true, forKey: "snapMarkersToZero")
        first.defaults.set("Never transfer me", forKey: "playbackDevice")
        first.defaults.set(Data([9]), forKey: "scratchFolder")
        first.defaults.set(5, forKey: "rewindSpeed")
        let all = Set(SettingsPane.allCases)
        let data = try ProjectSettingTransfer.capture(first, panes: all)
        let payload = try #require(try ProjectSettingTransfer.projectPayload(data, panes: all))
        let dictionary = try #require(try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any])
        #expect(dictionary["scratchFolder"] == nil && dictionary["playbackDevice"] == nil)
        #expect(dictionary["snapSearchMS"] == nil)
        let other = ProjectPreferences(application: app, suite: suite)
        other.defaults.set(false, forKey: "snapMarkersToZero")
        other.defaults.set(10.0, forKey: "snapSearchMS")
        other.defaults.set(2, forKey: "rewindSpeed")
        let diff = try ProjectSettingTransfer.review(data, for: other, panes: [.editing], replacing: false)
        #expect(diff.changes.count == 1 && diff.conflicts == 1)
        #expect(!other.defaults.bool(forKey: "snapMarkersToZero"))
        try ProjectSettingTransfer.apply(data, to: other, panes: [.editing], replacing: false)
        #expect(other.defaults.bool(forKey: "snapMarkersToZero"))
        #expect(other.defaults.double(forKey: "snapSearchMS") == 10)
        #expect(other.defaults.integer(forKey: "rewindSpeed") == 2)
        try ProjectSettingTransfer.apply(data, to: other, panes: [.editing], replacing: true)
        #expect(!other.overrides(key: "snapSearchMS") && other.defaults.double(forKey: "snapSearchMS") == 12)
        let inherited = try ProjectSettingTransfer.capture(first, panes: [.editing], includeInherited: true)
        try ProjectSettingTransfer.apply(inherited, to: other, panes: [.editing], replacing: false)
        app.set(20.0, forKey: "snapSearchMS")
        #expect(other.overrides(key: "snapSearchMS") && other.defaults.double(forKey: "snapSearchMS") == 12)
    }

    @Test func invalidTransferIsRejectedBeforePublishingAnyValue() throws {
        let preferences = ProjectPreferences()
        preferences.defaults.set(7, forKey: "rewindSpeed")
        var writes = 0
        preferences.changed = { _ in writes += 1 }
        for (version, key, value) in [(2, "rewindSpeed", 2 as Any), (1, "scratchFolder", Data([3]) as Any),
                                     (1, "rewindSpeed", true as Any), (1, "rewindSpeed", "Fast" as Any), (1, "shortcutLibrary.v1", Data() as Any)] {
            let root: [String: Any] = ["version": version, "sections": ["transport", "storage"],
                                       "values": ["fastForwardSpeed": 6, key: value]]
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
            #expect(throws: (any Error).self) {
                try ProjectSettingTransfer.apply(data, to: preferences, panes: [.transport, .storage], replacing: true)
            }
            #expect(preferences.defaults.integer(forKey: "rewindSpeed") == 7)
            #expect(writes == 0)
        }
    }
}

extension ProjectPreferencesTests {
    @Test func reviewPinsEqualValuesAndUndoPreservesLaterChangesInOtherSections() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        app.set(5, forKey: "rewindSpeed")
        let prefs = ProjectPreferences(application: app, suite: suite)
        var saved: Data?
        prefs.changed = { saved = $0 }
        let model = SettingsNavigation(defaults: prefs.defaults, project: prefs)
        let entries = SettingEntry.catalogue(in: prefs.defaults)
        let speed = try #require(entries.first { $0.key == "rewindSpeed" })
        model.show(.transport)
        #expect(model.source(speed) == "Inherited from AUdit")
        prefs.pin(speed)
        app.set(7, forKey: speed.key)
        #expect(prefs.defaults.integer(forKey: speed.key) == 5)
        #expect(model.source(speed) == "Project override")
        prefs.defaults.set(4, forKey: "fastForwardSpeed")
        model.query = "rewind"
        model.requestReset(model.resettable(entries))
        #expect(model.pendingReset.count == 2)
        #expect(prefs.defaults.integer(forKey: speed.key) == 5)
        model.confirmReset()
        #expect(prefs.defaults.integer(forKey: speed.key) == 7)
        prefs.defaults.set(false, forKey: "showOverview")
        model.restoreReset()
        let other = ProjectPreferences(application: app, suite: suite)
        other.load(saved)
        #expect(other.defaults.integer(forKey: speed.key) == 5)
        #expect(other.defaults.integer(forKey: "fastForwardSpeed") == 4)
        #expect(other.overrides(key: "showOverview"))
    }

    @Test func undoRestoresAMissingFolderWithoutCreatingANewBookmark() throws {
        let project = ProjectPreferences()
        let reference = UUID().uuidString
        project.load(try PropertyListSerialization.data(fromPropertyList: ["takesFolder": reference], format: .binary, options: 0))
        var saved: Data?
        project.changed = { saved = $0 }
        let model = SettingsNavigation(defaults: project.defaults, project: project)
        let entry = try #require(SettingEntry.catalogue(in: project.defaults).first { $0.key == "takesFolder" })
        #expect(model.missingRequirement(entry) != nil)
        model.reset([entry])
        #expect(!project.needsLocalFolder(entry.key))
        model.restoreReset()
        let data = try #require(saved)
        let result = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(result[entry.key] as? String == reference)
        #expect(project.needsLocalFolder(entry.key))
    }

    @Test func everyReviewControlHasAStableShortcutAndRendersWithoutADocument() async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let model = SettingsNavigation(defaults: project.defaults, project: project)
        project.defaults.set(true, forKey: "snapMarkersToZero")
        project.defaults.set(15, forKey: "snapSearchMS")
        model.pane = .editing
        model.requestReset(model.resettable(SettingEntry.catalogue(in: project.defaults)))
        // Mount each detached table in the appearance being captured.
        // Changing it on an existing window leaves the native column
        // headers in the old appearance until the window becomes visible.
        for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")] {
            for (view, name, size) in [
                (ShortcutSurface.hosting(SettingsReviewView(model: model)), "settings-review", NSSize(width: 896, height: 650)),
                (ShortcutSurface.hosting(SettingsResetView(model: model)), "settings-reset", NSSize(width: 580, height: 360)),
                (ShortcutSurface.hosting(SettingsTransferView(model: model, project: project)), "settings-transfer", NSSize(width: 760, height: 570))
            ] {
                let window = NSWindow(contentViewController: view)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(size)
                window.contentView?.layoutSubtreeIfNeeded()
                await Task.yield()
                try captureQualityWindow(window, name: name + suffix, appearance: appearance)
                // Offscreen fixture windows add title-bar and scroll-bar
                // actions. Neither belongs to the sheet's controls.
                let chrome = ["CloseButton", "MinimizeButton", "ZoomButton", "IncrementArrow",
                              "DecrementArrow", "IncrementPage", "DecrementPage"]
                let scope = InterfaceShortcuts.shared.context(for: window)
                let systemTargets = Set(chrome.map { ShortcutTarget(kind: "control", context: scope, name: $0, action: "Activate") })
                let actions = InterfaceShortcuts().controls(in: window).filter {
                    $0.target.title.hasSuffix("— Activate") && !systemTargets.contains($0.target)
                }
                #expect(actions.count >= 2)
                let registered = SettingsReviewShortcuts.targets
                for action in actions { #expect(registered.contains(action.target)) }
            }
        }
    }
}

extension ProjectPreferencesTests {
    @Test func plugInEditorChoicesCanTravelWithoutTheLocalVSTBundlePath() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let legacy = "plugin.editor./Local/Effects/Example.vst3:ABC123"
        let portable = "plugin.editor.vst3.ABC123"
        app.set("vendor", forKey: legacy)
        app.set("parameters", forKey: portable)
        let schema = ProjectPreferenceSchema(SettingEntry.catalogue(in: app))
        #expect(!schema.accepts(legacy, value: "vendor"))
        #expect(schema.accepts(portable, value: "parameters"))
        let data = try ProjectSettingTransfer.capture(defaults: app, panes: [.effects])
        let file = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let entries = try #require(file["values"] as? [String: Any])
        #expect(entries[legacy] == nil)
        #expect(entries[portable] as? String == "parameters")
        let payload = try #require(try ProjectSettingTransfer.projectPayload(data, panes: [.effects]))
        let dictionary = try #require(try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any])
        #expect(dictionary[legacy] == nil)
        #expect(dictionary[portable] as? String == "parameters")
    }
}

extension ProjectPreferencesTests {
    @Test func privateCommandUseNeitherRevealsNorReplacesPersonalSearches() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        CommandHistory(application: app).remember(.trim, query: "personal search")
        let prefs = ProjectPreferences(application: app, suite: domain)
        prefs.defaults.set(false, forKey: WorkPrivacy.commands)
        let privateHistory = CommandHistory(application: app, project: prefs)
        privateHistory.remember(.cut, query: "discarded remark")
        #expect(privateHistory.searches.isEmpty && privateHistory.recent.isEmpty)
        let publicHistory = CommandHistory(application: app)
        #expect(publicHistory.searches == ["personal search"])
        #expect(publicHistory.recent == [EditorCommand.trim.rawValue])
        #expect(prefs.explicitValues[WorkPrivacy.commands] as? Bool == false)
    }

    @Test func recordingOptOutStripsTextWithoutLosingWarningLocations() throws {
        let rows = RecordingHistory.Entry.Kind.allCases.map {
            RecordingHistory.Entry(kind: $0, range: 12..<17, text: $0.rawValue, source: "Input", channelRange: 0..<1)
        }
        let original = RecordingHistory(sampleRate: 48000, entries: rows, language: "en")
        let data = try JSONEncoder().encode(original.retained(analysis: false))
        let result = try JSONDecoder().decode(RecordingHistory.self, from: data)
        #expect(result.language == nil)
        #expect(result.entries == rows.filter { ![.caption, .sound].contains($0.kind) })
        #expect(original.retained(analysis: true).entries == rows)
    }

    @Test func projectPrivacyDisplaysAndSavesIndependentChoices() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let prefs = ProjectPreferences(application: app, suite: domain)
        let session = TimelineSession(speech: EditorSpeech(post: { _, _ in }), preferences: prefs)
        let clip = try AudioClip(samples: [[0, 0.1, -0.1]], sampleRate: 48000)
        session.load(LayeredSound.project(from: clip, name: "audit-demo", defaults: prefs.defaults))
        prefs.defaults.set(true, forKey: ProjectListeningPreview.preferenceKey)
        prefs.defaults.set(false, forKey: WorkPrivacy.analysis)
        let navigation = SettingsNavigation(defaults: prefs.defaults, project: prefs)
        navigation.attach(session)
        #expect(PrivacyReview.inventory(session.project).contains("1 source file"))
        let reopened = ProjectPreferences(application: app, suite: domain)
        reopened.load(session.project.preferences)
        #expect(!WorkPrivacy.enabled(WorkPrivacy.analysis, in: reopened.defaults))
        #expect(WorkPrivacy.enabled(WorkPrivacy.commands, in: reopened.defaults))
        #expect(reopened.defaults.bool(forKey: ProjectListeningPreview.preferenceKey))
        #expect(WorkPrivacy.enabled(WorkPrivacy.analysis, in: app))
        #expect(!app.bool(forKey: ProjectListeningPreview.preferenceKey))
        try inspectEditSheet(PrivacyReview(navigation: navigation), "privacy", 620, 630)
        try inspectEditSheet(PrivacyReview(navigation: navigation), "privacy-compact", 530, 420)

        let window = NSWindow(contentViewController: ShortcutSurface.hosting(PrivacyReview(navigation: navigation)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = PrivacyReview.scope
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        let preview = try #require(actions.first { $0.target.title.contains("Include listening preview") })
        #expect(preview.perform())
        #expect(!prefs.defaults.bool(forKey: ProjectListeningPreview.preferenceKey))
        #expect(reopened.defaults.bool(forKey: ProjectListeningPreview.preferenceKey))
        #expect(app.object(forKey: ProjectListeningPreview.preferenceKey) == nil)
    }
}

extension ProjectPreferencesTests {
    /// Populate the real storage domain once, to detect both a missing key
    /// and one whose writer collides with a neighbouring setting. The second
    /// project has the same parent but never receives an explicit value.
    @Test func everyProjectSettingRoundTripsWithoutLeakingToItsSibling() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let first = ProjectPreferences(application: app, suite: suite)
        let second = ProjectPreferences(application: app, suite: suite)
        let entries = SettingEntry.catalogue(in: app)
        let schema = ProjectPreferenceSchema(entries)
        var factories = [String: Any]()
        for entry in entries where entry.encoder == nil {
            if ProjectPreferenceSchema.shared.contains(entry.key) {
                #expect(schema.rules[entry.key] == nil)
                continue
            }
            #expect(schema.rules[entry.key] != nil, "Missing rule for \(entry.key)")
            if let factory = entry.factory {
                #expect(schema.accepts(entry.key, value: factory), "Invalid factory value for \(entry.key)")
                factories[entry.key] = factory
            }
        }
        app.setPersistentDomain(factories, forName: suite)
        var overrides = try payloadFixtures()
        // Both kinds of dynamic plug-in IDs must work even on a computer
        // that has never discovered or installed the component.
        overrides["plugin.editor.100.200.300"] = "parameters"
        overrides["plugin.editor.vst3.ABCDEF0123456789"] = "vendor"
        for (key, rule) in schema.rules {
            if overrides[key] != nil { continue }
            let current = factories[key] as? NSObject
            switch rule {
            case .flag:
                overrides[key] = !((current as? Bool) ?? false)
            case .number(let range, _):
                let candidates = [0, 1, 2, 5, 10, range.lowerBound, range.upperBound]
                overrides[key] = candidates.first { range.contains($0) && current?.isEqual($0) != true }
            case .numbers(let choices):
                overrides[key] = choices.sorted().first { current?.isEqual($0) != true }
            case .choices(let choices):
                overrides[key] = choices.sorted().first { current?.isEqual($0) != true }
            case .string:
                let candidates = ["factory", "cut", "time,track,cue,channel", "de", "Interview", "0.25", "1200", "123",
                                  "1 0.1@180", "20@-4 2000@0", "-6", "10000000-0000-0000-0000-000000000000"]
                overrides[key] = candidates.first { current?.isEqual($0) != true && rule.accepts($0) }
            case .parameters(let effect):
                overrides[key] = effect.defaults(channels: 2)
            case .presets(let effect):
                overrides[key] = ["Interview": effect.defaults(channels: 2)]
            case .data:
                Issue.record("Missing payload fixture for \(key)")
            }
        }
        for key in schema.rules.keys {
            let sample = try #require(overrides[key], "Missing sample for \(key)")
            #expect(schema.accepts(key, value: sample), "Rejected sample for \(key)")
            #expect((factories[key] as? NSObject)?.isEqual(sample) != true, "Not an override for \(key)")
        }
        var archive: Data?
        first.changed = { archive = $0 }
        first.replaceValues(overrides)
        let data = try #require(archive)
        let raw = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let remoteSuite = UUID().uuidString
        let remote = try #require(UserDefaults(suiteName: remoteSuite))
        defer { remote.removePersistentDomain(forName: remoteSuite) }
        remote.setPersistentDomain(factories, forName: remoteSuite)
        let reopened = ProjectPreferences(application: remote, suite: remoteSuite)
        reopened.load(data)
        let saved = reopened.explicitValues
        for (key, value) in overrides {
            #expect(first.overrides(key: key) && reopened.overrides(key: key), "Lost \(key)")
            #expect(!second.overrides(key: key), "Sibling pinned \(key)")
            if let factory = factories[key] {
                #expect((second.defaults.object(forKey: key) as? NSObject)?.isEqual(factory) == true, "Changed sibling \(key)")
            } else { #expect(second.defaults.object(forKey: key) == nil, "Inherited \(key) unexpectedly") }
            if ProjectPreferenceSchema.folders.contains(key) {
                #expect((raw[key] as? String).flatMap(UUID.init(uuidString:)) != nil)
                #expect(reopened.needsLocalFolder(key))
                let bookmark = try #require(value as? Data)
                #expect(data.range(of: bookmark) == nil)
            } else {
                #expect((raw[key] as? NSObject)?.isEqual(value) == true, "Unexpected package value for \(key)")
                #expect((saved[key] as? NSObject)?.isEqual(value) == true, "Unexpected override for \(key)")
                #expect((reopened.defaults.object(forKey: key) as? NSObject)?.isEqual(value) == true, "Wrong effective value for \(key)")
            }
        }
        #expect(second.explicitValues.isEmpty)
    }

    private func payloadFixtures() throws -> [String: Any] {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let encoder = JSONEncoder()
        var values: [String: Any] = [:]
        for key in ProjectPreferenceSchema.folders { values[key] = Data(("Local test bookmark for " + key).utf8) }
        let role = EquipmentRole(id: UUID(), name: "Desk", kind: .input, channels: 1)
        values[EquipmentRole.libraryKey] = try encoder.encode([role])
        let route = RecordingRoute(source: .role(role.id), firstChannel: 0, channels: 1)
        for key in ["recordingInput", "dictationInput", "projectRecordingInput"] { values[key] = try encoder.encode(route) }
        var library = QuickRecordingPresets(in: store)
        try library.save(.init(name: "Interview", route: route, rate: 48_000), editing: false, in: store)
        values[QuickRecordingPresets.libraryKey] = store.data(forKey: QuickRecordingPresets.libraryKey)
        values[WaveformWindowLayout.toolbar] = try encoder.encode(["play", "stop"])
        values["documentLayouts"] = try encoder.encode(["Interview": WaveformWindowLayout(defaults: store)])
        values["projectTemplates"] = try encoder.encode([ProjectTemplate(name: "Voice", project: TimelineProject())])
        let chain = [BuiltInStep(title: EffectDefinition.basic(.gain).title, values: ["value": -7])]
        values["builtInChains"] = try encoder.encode(["Speech": chain])
        let list = SpeechGeneratorOptions.PunctuationList(rules: [.init(punctuation: "+", speakAs: "plus")])
        values["generator.speech.list"] = try encoder.encode(list)
        for kind in GeneratorPreset.Kind.all {
            let options: GeneratorPreset.Values = switch kind {
            case .signal(let signal): .signal(SignalGeneratorValues(signal, defaults: store).presetFields)
            case .speech: .speech(SpeechGeneratorOptions())
            }
            values[kind.key] = try encoder.encode([GeneratorPreset(name: "Demo", values: options)])
        }
        let preset = SpeechPunctuationPreset(id: UUID(), name: "Signs", rules: list.rules)
        values[SpeechPunctuationPreset.storageKey] = try encoder.encode([preset])
        values[SavedAnalysisRecipe.key] = try encoder.encode([SavedAnalysisRecipe(name: "Voice", value: .init(store))])
        let audio = try AudioClip(samples: [[0, 0.5, 0]], sampleRate: 48_000)
        let model = MultipleExportOptions(source: .waveform(audio, 0..<0, [0]), name: "audit-demo",
                                          initial: .sound, folder: nil, defaults: store)
        defer { model.close() }
        values[ExportSetup.key] = try ExportSetup.encoded([ExportSetup(name: "Voice", options: model, verification: .always)])
        for format in AudioEncoding.allCases {
            let specification = DeliverySpecification(sampleRate: 48_000, maximumTruePeak: -1)
            specification.save(for: format, in: store)
            let key = DeliverySpecification.key(format)
            values[key] = store.data(forKey: key)
            var profile = ProjectEncoderOverrides(format: format)
            var settings = EncoderSettings(encoding: format)
            settings.includeTags = false
            profile.record(settings, against: nil)
            profile.write(to: &values)
        }
        return values
    }
}

extension ProjectPreferencesTests {
    @Test func malformedAndLocalOnlyValuesNeverBecomeProjectOverrides() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let prefs = ProjectPreferences(application: app, suite: suite)
        let invalidRoute = RecordingRoute(source: .system, firstChannel: Int.max, channels: 2)
        let invalid: [String: Any] = [
            "rewindSpeed": true, "sample.length": 0.5, "markerWidth": 20, "pausedWindMode": "unknown",
            "showMeter": 1, "guide.playhead": "invalid", "pointer.dragThreshold": 10,
            "defaults.tone.duration": "nan", "defaults.noise.spectrum": "50@1 10@1", "defaults.tone.level": "1100",
            "detection.find.channels": "wrong", "analysis.dropoutMinimumMS": 0, "takeSplitSeconds": -100,
            "recordingInput": try JSONEncoder().encode(invalidRoute), "projectTemplates": Data("bad".utf8),
            "layout.toolbarItems": Data("bad".utf8), "builtInChains": Data("bad".utf8),
            "plugin.editor.": "vendor", "plugin.editor.vst3./private": "parameters",
            "effect.last.Change Volume": ["value": 1000.0], "effect.presets.Change Volume": ["Test": ["value": true]],
            "lastSettingsPane": "effects", "shortcutLibrary.v1": Data("forbidden".utf8),
            "NSWindow Frame Settings": "none", "nextVersion": ["foo": "bar"]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: invalid.merging(["markerPreviewSeconds": 1.5]) { $1 },
                                                     format: .binary, options: 0)
        prefs.load(data)
        #expect(prefs.explicitValues.keys.sorted() == ["markerPreviewSeconds"])
        #expect(prefs.defaults.double(forKey: "markerPreviewSeconds") == 1.5)
        for key in invalid.keys {
            #expect(prefs.defaults.persistentDomain(forName: prefs.domain.name)?[key] == nil, "Activated \(key)")
        }
        prefs.replaceValues(invalid)
        #expect(prefs.explicitValues.isEmpty)
        #expect(prefs.defaults.persistentDomain(forName: prefs.domain.name)?.isEmpty != false)
    }
}

extension ProjectPreferencesTests {
    @Test func presetAndChainUseProjectValuesDespiteConflictingLibrariesOnAnotherMac() async throws {
        let suite = UUID().uuidString
        let shared = try #require(UserDefaults(suiteName: suite))
        defer { shared.removePersistentDomain(forName: suite) }
        let effect = EffectDefinition.basic(.gain)
        let presets = "effect.presets." + effect.title, last = "effect.last." + effect.title
        let choice = "effect.start." + effect.title, chains = ProjectEffectLibrary.chainsKey
        let values = ["value": -6.020599913279624]
        let steps = [BuiltInStep(title: effect.title, values: values)]
        let unrelated = [BuiltInStep(title: effect.title, values: ["value": 1])]
        shared.set(["Voice": values, "Unrelated": ["value": 7.0]], forKey: presets)
        shared.set(["value": -8], forKey: last)
        shared.set(try JSONEncoder().encode(["Speech": steps, "Unused": unrelated]), forKey: chains)
        let project = ProjectPreferences(application: shared, suite: suite)
        var snapshot: Data?
        project.changed = { snapshot = $0 }
        project.defaults.set("last", forKey: choice)
        project.defaults.set("preset.Voice", forKey: choice)
        ProjectEffectLibrary.saveChain(steps, named: "Speech", in: project.defaults)
        let data = try #require(snapshot)
        let package = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(package[ProjectEffectLibrary.manifestKey] != nil)
        #expect(package[presets] as? ProjectEffectLibrary.Presets == ["Voice": values])
        #expect(ProjectEffectLibrary.decoded(package[chains] as? Data) == ["Speech": steps])
        for sameName in [true, false] {
            let remoteSuite = UUID().uuidString
            let remote = try #require(UserDefaults(suiteName: remoteSuite))
            defer { remote.removePersistentDomain(forName: remoteSuite) }
            if sameName {
                remote.set(["Voice": ["value": 4.0], "Usable": ["value": -1]], forKey: presets)
                remote.set(try JSONEncoder().encode(["Speech": unrelated, "Evening": unrelated]), forKey: chains)
            }
            let original = remote.persistentDomain(forName: remoteSuite) as NSDictionary?
            let copy = ProjectPreferences(application: remote, suite: remoteSuite)
            copy.load(data)
            let defaults = copy.defaults
            #expect(ProjectEffectLibrary.issue(effect, in: defaults) == nil)
            #expect(ProjectEffectLibrary.initial(effect, channels: 1, in: defaults)["value"] == values["value"])
            #expect(defaults.dictionary(forKey: last) as? [String: Double] == ["value": -8])
            let chain = try #require(ProjectEffectLibrary.chains(in: defaults)["Speech"])
            let input = try AudioClip(samples: [[0.5, -0.5, 0]], sampleRate: 8_000)
            let output = try await EffectChainWindow.render(input, chain: chain, clipboard: nil)
            #expect(output.interleaved(0..<3) == [0.25, -0.25, 0])
            if sameName {
                #expect(ProjectEffectLibrary.presets(effect, in: defaults)["Usable"] != nil)
                #expect(ProjectEffectLibrary.chains(in: defaults)["Evening"] != nil)
            }
            ProjectEffectLibrary.saveChain(steps, named: "Evening", in: defaults)
            ProjectEffectLibrary.savePreset(["value": -12], named: "Usable", for: effect, in: defaults)
            #expect(original == remote.persistentDomain(forName: remoteSuite) as NSDictionary?)
        }
    }

    @Test func missingDependencyPreventsPreviewAndApplicationUntilAnExplicitChoice() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let effect = EffectDefinition.basic(.gain)
        let key = "effect.start." + effect.title
        let prefs = ProjectPreferences(application: app, suite: suite)
        let chain = [BuiltInStep(title: effect.title, values: ["value": -6])]
        let incompatible = [BuiltInStep(title: "Unsupported processor", values: [:])]
        let library = try JSONEncoder().encode(["Available": chain, "Programme": incompatible])
        let values: [String: Any] = [key: "preset.Dialogue", ProjectEffectLibrary.chainsKey: library]
        app.set(["Dialogue": ["value": 12.0]], forKey: "effect.presets." + effect.title)
        app.set(try JSONEncoder().encode(["Programme": chain]), forKey: ProjectEffectLibrary.chainsKey)
        prefs.load(try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0))
        let defaults = prefs.defaults
        #expect(ProjectEffectLibrary.issue(effect, in: defaults)?.contains("Dialogue") == true)
        #expect(ProjectEffectLibrary.initial(effect, channels: 1, in: defaults)["value"] != 12)
        #expect(ProjectEffectLibrary.missingChains(in: defaults) == ["Programme"])
        #expect(ProjectEffectLibrary.chains(in: defaults) == ["Available": chain])
        #expect(throws: (any Error).self) { try ProjectSettingTransfer.capture(prefs, panes: [.effects]) }
        let clip = try AudioClip(samples: [[0, 0.25, -0.25]], sampleRate: 48_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(0..<3)
        let screen = EffectEditor(effect: effect, editor: editor, named: nil, audition: .init(player: SilentPlayback())) {}
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(screen))
        panel.title = effect.title
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 540, height: 340))
        try captureQualityWindow(panel, name: "preset-missing", appearance: .aqua)
        let actions = InterfaceShortcuts().controls(in: panel)
        for id in ["Apply", "effect.preview"] {
            let target = ShortcutTarget(kind: "control", context: effect.title, name: id, action: "Activate")
            let action = try #require(actions.first { $0.target == target })
            #expect(!action.enabled && !action.perform())
        }
        #expect(editor.waveformRevision == 0)
        panel.setContentSize(.init(width: 670, height: 530))
        try captureQualityWindow(panel, name: "preset-missing-dark", appearance: .darkAqua)
        try inspectEditSheet(ChainForm(editor: editor) {}, "chain-missing", 630, 525)
        ProjectEffectLibrary.saveChain(chain, named: "Programme", in: defaults)
        ProjectEffectLibrary.savePreset(["value": -9], named: "Dialogue", for: effect, in: defaults)
        #expect(ProjectEffectLibrary.missingChains(in: defaults).isEmpty)
        #expect(ProjectEffectLibrary.issue(effect, in: defaults) == nil)
        #expect(ProjectEffectLibrary.initial(effect, channels: 1, in: defaults)["value"] == -9)
    }

    @Test func transferKeepsReceivingPresetWhenNamesCollide() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let effect = EffectDefinition.basic(.gain), name = "Dialogue"
        let source = ProjectPreferences(application: app, suite: suite)
        let recipient = ProjectPreferences(application: app, suite: suite)
        let key = "effect.start." + effect.title
        ProjectEffectLibrary.savePreset(["value": -9], named: name, for: effect, in: source.defaults)
        source.defaults.set("preset." + name, forKey: key)
        ProjectEffectLibrary.savePreset(["value": -3], named: name, for: effect, in: recipient.defaults)
        let data = try ProjectSettingTransfer.capture(source, panes: [.effects])
        for replacing in [false, true] {
            try ProjectSettingTransfer.apply(data, to: recipient, panes: [.effects], replacing: replacing)
            let library = ProjectEffectLibrary.presets(effect, in: recipient.defaults)
            #expect(library.count == 2)
            #expect(library[name] == ["value": -3])
            #expect(ProjectEffectLibrary.initial(effect, channels: 1, in: recipient.defaults)["value"] == -9)
            #expect(EffectPresetStore.userPresets(for: effect, defaults: app).isEmpty)
        }
    }
}
