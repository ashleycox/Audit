import AppKit
import Testing
import SwiftUI
import AudioToolbox
@testable import AUdit

@MainActor struct WorkspacePreferencesTests {
    @Test func searchingForArrowMovementAndResettingOneSettingPreservesOtherChanges() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigation = SettingsNavigation(defaults: defaults)
        defaults.set(23, forKey: "navigation.seek.percent")
        defaults.set(4, forKey: "rewindSpeed")
        // Search with the reader's wording, locate the specific navigation field, and reset just that entry.
        // The separate rewind speed guards against an overly broad reset.
        let matches = SettingEntry.catalogue(in: defaults).filter { $0.matches("how far do the arrows move?") }
        let match = try #require(matches.first { $0.key == "navigation.seek.percent" })
        #expect(match.changed(in: defaults, shortcuts: navigation.shortcuts))
        navigation.reset([match])
        #expect(!match.changed(in: defaults, shortcuts: navigation.shortcuts))
        #expect(defaults.integer(forKey: "rewindSpeed") == 4)
    }

    @Test func newProjectTemplateContainsTrackSetupWithoutRecordedAudio() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let folder = TrackFolder(name: "Spoken word")
        let region = TimelineRegion(asset: id, name: "Take", start: 2, source: 0..<4)
        let track = TimelineTrack(name: "Narration", regions: [region], gainDB: -3, armed: true, folderID: folder.id, format: .mono)
        let template = ProjectTemplate(name: "Interview", project: TimelineProject(sampleRate: 96_000, tracks: [track], folders: [folder]))
        defaults.set(try JSONEncoder().encode([template]), forKey: "projectTemplates")
        defaults.set(template.name, forKey: "newProjectTemplate")
        let project = DocumentDefaults.newProject(in: defaults)
        try project.validate()
        #expect(project.sampleRate == 96_000 && project.assets.isEmpty && project.duration == 0)
        let copy = try #require(project.tracks.first)
        #expect(copy.name == "Narration" && copy.gainDB == -3 && copy.folderID == folder.id && !copy.armed)
        #expect(track.regions.first?.id == region.id)
    }

    @Test func timingCorrectionChangesThePunchInWhileKeepingTheRawSamples() throws {
        let audio = try AudioClip(samples: [[0, 0.25, 0.5]], sampleRate: 48_000)
        var take = CapturedTrack(track: UUID(), audio: audio, inserts: [], advanceFrames: 1)
        #expect(try take.alignedAtPunchIn().interleaved(0..<2) == [0.25, 0.5])
        take.advanceFrames = -2
        #expect(try take.alignedAtPunchIn().interleaved(0..<5) == [0, 0, 0, 0.25, 0.5])
        #expect(take.audio.frameCount == 3)
    }

    @Test func effectPreviewFromPlayheadUsesOnlyTheRemainingSelection() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("playhead", forKey: "effectPreviewPosition")
        defaults.set(1.0, forKey: "effectPreviewSeconds")
        #expect(EffectPreviewOptions(defaults: defaults).range(count: 500, rate: 100, playhead: 475) == 475..<500)
    }

    @Test func archiveMustContainTheSameRawTakeAndRoutingBeforeItCanBeRetired() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let take = root.appending(path: "Take")
        let archive = root.appending(path: "Archive")
        for url in [take, archive] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        // A byte-for-byte copy of a broken take does not prove that the
        // source can be retired. Archive a real, recoverable test take.
        let input = ArmedInput(track: UUID(), route: .init(source: .device("Input"), firstChannel: 0, channels: 1))
        let routes = RecordingSession.TakeManifest(sampleRate: 48_000, routes: [input], offsets: [0], startFrame: 0)
        try JSONEncoder().encode(routes).write(to: take.appending(path: "Routes.json"))
        try TimelinePCM.write(.init(samples: [[0.5, -0.25]], sampleRate: 48_000), to: take.appending(path: "Take.caf"))
        try Data().write(to: take.appending(path: "Finished"))
        let recording = try #require(TakeRecovery.list(in: root).first)
        #expect(recording.finished)
        try await TakeRecovery.archive(recording, under: archive)
        let saved = archive.appending(path: "Take")
        try TakeRecovery.verify(take, copy: saved)
        try Data("edited".utf8).write(to: saved.appending(path: "Take.caf"))
        #expect(throws: (any Error).self) { try TakeRecovery.verify(take, copy: saved) }
    }

    @Test func channelTestsContainAudioOnlyOnTheRequestedSide() async throws {
        // Check both channels of the device test signal. Silence on the unselected side is as important as
        // producing an audible signal on the requested side.
        let right = try await DeviceSettings.testSignal(right: true)
        #expect(right.samples(channel: 0, in: 0..<right.frameCount).allSatisfy { $0 == 0 })
        #expect(right.samples(channel: 1, in: 0..<right.frameCount).contains { $0 > 0.05 })
    }

    @Test func disconnectedOutputUsesOnlyTheChosenFallback() throws {
        let mac = OutputDevice(id: "builtin", device: 4, name: "Built-in", channels: 2, rate: 48_000, buffer: 128, latency: nil)
        #expect(try OutputRouting.choose("unplugged", from: [mac], system: 4, fallback: true).id == "builtin")
        #expect(throws: TimelineFailure.self) { try OutputRouting.choose("unplugged", from: [mac], system: 4, fallback: false) }
    }

    @Test func newM4ADocumentUsesTheChosenCodecAndKeepsItAfterTheDefaultChanges() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("m4a")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: file) }
        let document = SoundDocument()
        defer { document.close() }
        document.encoderDefaults = defaults
        defaults.set("alac", forKey: "newM4AEncoding")
        document.makeWindowControllers()
        let editor = try #require(document.session)
        let take = try AudioClip(samples: [[Float](repeating: 0.25, count: 1024)], sampleRate: 48_000)
        editor.insertRecording(take, at: 0)
        func save() async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                document.save(to: file, ofType: "com.apple.m4a-audio", for: .saveOperation) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        }
        try await save()
        defaults.set("aac", forKey: "newM4AEncoding")
        editor.change(to: take, playhead: 1, selected: 0..<2, name: "Edit")
        try await save()
        #expect(try AudioFiles.read(file).sourceFormat?.formatID == kAudioFormatAppleLossless)
    }

    @Test func recoveredTakeListCanReadAndAuditionAFlushedRecording() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let parent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        let bookmark = try await WorkingFolders.selectedFolderBookmark(parent)
        defaults.set(bookmark, forKey: "takesFolder")
        let root = try WorkingFolders.takes(in: defaults)
        let folder = root.appending(path: "Interview take")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: folder.appending(path: "Routes.json"))
        let audio = try AudioClip(samples: [[0, 0.25, -0.25]], sampleRate: 48_000)
        try TimelinePCM.write(audio, to: folder.appending(path: "Take.caf"))
        let result = try await TakeRecovery.review(bookmark: bookmark, days: 7)
        let item = try #require(result.first)
        #expect(result.count == 1 && item.id.lastPathComponent == "Interview take" && !item.finished)
        #expect(try await TakeRecovery.audition(item).interleaved(0..<3) == [0, 0.25, -0.25])
        if let path = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"] {
            let host = ShortcutSurface.hosting(RecoveryBrowser(defaults: defaults))
            let window = NSWindow(contentViewController: host)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(.init(width: 560, height: 340))
            let view = host.view
            func listContainsTake(_ view: NSView) -> Bool {
                if let list = view as? NSTableView { return list.numberOfRows > 0 }
                return view.subviews.contains(where: listContainsTake)
            }
            let deadline = ContinuousClock.now + .seconds(5)
            repeat {
                view.layoutSubtreeIfNeeded()
                if listContainsTake(view) { break }
                await Task.yield()
            } while ContinuousClock.now < deadline
            try #require(listContainsTake(view), "The offscreen recording list must contain the recovered take.")
            for (appearance, file) in [(NSAppearance.Name.aqua, "review-takes.png"), (.darkAqua, "review-takes-dark.png")] {
                window.appearance = NSAppearance(named: appearance)
                view.layoutSubtreeIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: path).appending(path: file))
            }
        }
    }

    @Test func settingsSectionsStayAccessibleAtTheMinimumWindowSize() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let path = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"]
        for pane in [SettingsPane.general, .recording, .effects, .templates, .storage, .devices, .files, .shortcuts] {
            defaults.set(pane.rawValue, forKey: "lastSettingsPane")
            let controller = SettingsWindowController(defaults: defaults)
            let window = try #require(controller.window)
            defer { window.close() }
            for (name, size, appearance) in [("compact", NSSize(width: 760, height: 400), NSAppearance.Name.darkAqua),
                                               ("standard", NSSize(width: 900, height: 620), .aqua),
                                               ("large", NSSize(width: 1400, height: 840), .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(size)
                let view = try #require(window.contentView)
                view.layoutSubtreeIfNeeded()
                #expect(view.bounds.width == size.width)
                #expect(InterfaceShortcuts().controls(in: window).contains { $0.target.title.contains("Search settings") })
                if let path {
                    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: path).appending(path: pane.rawValue + "-" + name + ".png"))
                }
            }
        }
    }
}

extension WorkspacePreferencesTests {
    @Test func templateCopiesCheckedPortableValuesAndNeverArmsOrCopiesTakeMaterial() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        defaults.set("Voice", forKey: "newTrack.prefix")
        defaults.set(123, forKey: "markerPreviewSeconds")
        defaults.set(Data([1, 2]), forKey: "scratchFolder")
        defaults.set("test-device", forKey: "playbackDevice")
        let input = RecordingRoute(source: .device("test-input"), firstChannel: 0, channels: 1)
        let bus = TimelineTrack(name: "Return")
        let track = TimelineTrack(name: "Narration", armed: true, monitorsInput: true, input: input,
                                  automation: TrackAutomation(gain: .init(points: [.init(frame: 1, value: -3)]),
                                                              sends: [bus.id: -12]), colour: "Orange")
        let lane = TimelineTrack(name: "Take", takeLane: .init(destination: track.id, pass: UUID()))
        session.load(TimelineProject(tracks: [track, lane, bus]))
        let setup = try TemplateChoices().capture(session, name: "Voice")
        #expect(setup.settings == nil && setup.tracks.count == 2)
        #expect(setup.tracks[0].colour == nil && !setup.tracks[0].monitorsInput && !setup.tracks[0].armed)
        #expect(setup.tracks[0].automation?.sends == [bus.id: -12])
        #expect(setup.tracks[0].automation?.gain.points == [])
        let choices = TemplateChoices(inputs: false, monitoring: true, colours: true, panes: [.templates, .devices, .storage])
        let next = try choices.capture(session, name: setup.name)
        let review = TemplateReview(item: next, previous: setup, session: session, defaults: defaults)
        #expect(review.replacing && !review.changes.isEmpty)
        defaults.set(try JSONEncoder().encode([next]), forKey: "projectTemplates")
        defaults.set(setup.name, forKey: "newProjectTemplate")
        let copy = DocumentDefaults.newProject(in: defaults)
        let payload = try #require(copy.preferences)
        let values = try #require(try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any])
        #expect(values["newTrack.prefix"] as? String == "Voice")
        for key in ["markerPreviewSeconds", "scratchFolder", "playbackDevice", "shortcutLibrary.v1", "projectTemplates"] {
            #expect(values[key] == nil)
        }
        #expect(copy.tracks[0].colour == "Orange" && copy.tracks[0].input == nil)
        #expect(!copy.tracks[0].armed && !copy.tracks[0].monitorsInput)
        #expect(copy.assets.isEmpty && copy.duration == 0 && copy.tracks.allSatisfy { $0.takeLane == nil })
        #expect(session.project.tracks.first?.armed == true)
    }

    @Test func templateReviewShowsOnlyDeliberateChoicesAndCanBeCancelled() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.load(TimelineProject(tracks: [TimelineTrack(name: "Interview", colour: "Blue")]))
        let settingsHost = ShortcutSurface.hosting(TemplateSettings(defaults: defaults).defaultAppStorage(defaults), sizing: [])
        let settingsWindow = NSWindow(contentViewController: settingsHost)
        settingsWindow.isReleasedWhenClosed = false
        defer { settingsWindow.close() }
        settingsWindow.setContentSize(.init(width: 675, height: 858))
        try captureQualityWindow(settingsWindow, name: "settings-templates", appearance: .aqua)
        settingsWindow.setContentSize(.init(width: 570, height: 450))
        try captureQualityWindow(settingsWindow, name: "settings-templates-dark", appearance: .darkAqua)
        let choices = TemplateChoices(colours: true, panes: [.editing, .analysis, .files])
        let previous = ProjectTemplate(name: "Podcast", project: session.project)
        let item = try choices.capture(session, name: previous.name)
        let review = TemplateReview(item: item, previous: previous, session: session, defaults: defaults)
        let options = NSWindow(contentViewController: ShortcutSurface.hosting(TemplateOptions(initial: choices) { _ in }))
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(TemplateReviewSheet(review: review) {}))
        for (window, name) in [(options, "template-options"), (sheet, "template-review")] {
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(try #require(window.contentView?.fittingSize))
            await Task.yield()
            try captureQualityWindow(window, name: name, appearance: .aqua)
            try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
            let cancel = ShortcutTarget(kind: "control", context: name == "template-options" ? TemplateOptions.title : TemplateReviewSheet.title,
                                        name: "template.cancel", action: "Activate")
            let button = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == cancel })
            #expect(button.enabled && button.perform())
            #expect(defaults.data(forKey: "projectTemplates") == nil)
        }
    }
}

extension WorkspacePreferencesTests {
    @Test(arguments: [false, true])
    func directTrackAndComparisonKeysReachOnlyTheVisiblePane(_ inProject: Bool) async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = inProject ? ProjectPreferences(application: app, suite: suite) : nil
        let defaults = project?.defaults ?? app
        let controller = SettingsWindowController(defaults: defaults, project: project)
        let window = try #require(controller.window)
        defer { window.close() }
        let scope = inProject ? "Project Settings" : "AUdit Settings"
        let router = InterfaceShortcuts()
        router.register(TrackShortcutCatalogue.targets)
        func control(_ key: String, action: String = "Activate") -> ShortcutTarget {
            ShortcutTarget(kind: "control", context: scope, name: key, action: action)
        }
        for (pane, keys) in [(SettingsPane.templates, ["newTrack.linked", "newTrack.format", "newClip.overlap"]),
                             (.effects, ["compare.match", "compare.tail", PreviewMeasurements.effectsKey])] {
            controller.navigation.show(pane)
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            let available = router.controls(in: window)
            for key in keys {
                let target = control(key)
                #expect(router.known.contains(target), "Not registered: \(key)")
                #expect(available.contains { $0.target == target }, "Not available: \(key) in \(scope)")
            }
            if pane == .templates {
                #expect(!available.contains { $0.target == control("trackHeader.solo") })
            }
            let key = try #require(keys.first)
            let target = control(key)
            let toggle = try #require(available.first { $0.target == target })
            #expect(toggle.enabled)
            #expect(!defaults.bool(forKey: key))
            // SwiftUI checkboxes can return false from the accessibility
            // press after toggling. Verify dispatch and the observed state.
            let store = ShortcutStore(defaults: app)
            try store.assign(.init("q"), to: target, replacingConflict: true)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "q",
                                                      charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
            #expect(router.handle(event, store: store, keyWindow: window))
            await ShortcutDisclosure.pending(in: window)?.value
            #expect(defaults.bool(forKey: key))
            if inProject { #expect(!app.bool(forKey: key)) }
            if pane == .effects {
                #expect(!available.contains { $0.target == control("newTrack.linked") })
            }
        }
    }
}

extension WorkspacePreferencesTests {
    @Test func resettingTheStartingChoiceFollowsSharedParametersWithoutDeletingProjectPresets() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let gain = EffectDefinition.basic(.gain)
        let key = "effect.start." + gain.title
        let entry = try #require(SettingEntry.catalogue(in: project.defaults).first { $0.key == key })
        app.set("preset.Speech", forKey: key)
        app.set(["Speech": ["value": -3]], forKey: "effect.presets." + gain.title)
        project.pin(entry)
        app.set(["Speech": ["value": -6]], forKey: "effect.presets." + gain.title)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, in: project.defaults)["value"] == -3)
        project.reset([entry])
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, in: project.defaults)["value"] == -6)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, named: "Speech", in: project.defaults)["value"] == -3)
        let copy = ProjectPreferences(application: app, suite: suite)
        let file = try ProjectSettingTransfer.capture(project, panes: [.effects], includeInherited: true)
        try ProjectSettingTransfer.apply(file, to: copy, panes: [.effects], replacing: false)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, in: copy.defaults)["value"] == -6)
        project.pin(entry)
        app.set(["Speech": ["value": -12]], forKey: "effect.presets." + gain.title)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, in: project.defaults)["value"] == -6)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, named: "Speech", in: project.defaults)["value"] == -3)
    }

    @Test func unsupportedEffectDataCannotRunEvenWithASameNamedInstalledPreset() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let gain = EffectDefinition.basic(.gain)
        let name = "Interview"
        app.set([name: ["value": -9]], forKey: "effect.presets." + gain.title)
        let project = ProjectPreferences(application: app, suite: suite)
        let values: [String: Any] = [
            "effect.start." + gain.title: "preset." + name, "effect.presets." + gain.title: [name: ["value": 5]],
            "effect.last." + gain.title: ["value": -2],
            ProjectEffectLibrary.manifestKey: Data(#"{"version":7,"presets":{},"last":[],"chains":[]}"#.utf8)
        ]
        project.load(try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0))
        #expect(ProjectEffectLibrary.issue(gain, in: project.defaults) != nil)
        #expect(ProjectEffectLibrary.parameters(gain, in: project.defaults) == nil)
        var saved: Data?
        project.changed = { saved = $0 }
        project.defaults.set(1.5, forKey: "rewindSpeed")
        let copy = ProjectPreferences(application: app, suite: suite)
        let archive = try #require(saved)
        copy.load(archive)
        #expect(ProjectEffectLibrary.issue(gain, in: copy.defaults) != nil)
        #expect(ProjectEffectLibrary.initial(gain, channels: 1, in: copy.defaults)["value"] != -9)
    }
}

extension WorkspacePreferencesTests {
    @Test func templateIncludesOnlyTheSelectedRecipeAndPreservesModifiedControls() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        let session = TimelineSession(speech: EditorSpeech(defaults: app, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: app, transport: SilentTimelinePlayback())
        defer { session.close(); app.removePersistentDomain(forName: suite) }
        app.set(-20, forKey: "analysis.target")
        let saved = SavedAnalysisRecipe(name: "Dialogue", value: AnalysisRecipe(app))
        app.set(-16, forKey: "analysis.target")
        let unrelated = SavedAnalysisRecipe(name: "Podcast", value: AnalysisRecipe(app))
        app.set(try JSONEncoder().encode([unrelated, saved]), forKey: SavedAnalysisRecipe.key)
        app.set(saved.name, forKey: SavedAnalysisRecipe.selectedKey)
        let choices = TemplateChoices(panes: [.analysis])
        let template = try choices.capture(session, name: "Interview")
        let copy = ProjectPreferences(application: app, suite: suite)
        copy.load(template.project.preferences)
        #expect(SavedAnalysisRecipe.decode(copy.storedValue(SavedAnalysisRecipe.key) as? Data) == [saved])
        #expect(AnalysisRecipe(copy.defaults).target == -16)
        #expect(SavedAnalysisRecipe.label(AnalysisRecipe(copy.defaults), in: copy.defaults) == "Dialogue (modified)")
        let same = try choices.capture(session, name: template.name)
        let review = TemplateReview(item: same, previous: template, session: session, defaults: app)
        #expect(review.changes.isEmpty)
    }

    @Test(arguments: [false, true])
    func recipeImportProtectsBothNamesAndIdentifiers(replacing: Bool) throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let shared = SavedAnalysisRecipe(name: "Interview", value: AnalysisRecipe(app))
        app.set(try JSONEncoder().encode([shared]), forKey: SavedAnalysisRecipe.key)
        let source = ProjectPreferences(application: app, suite: suite)
        source.defaults.set(-17, forKey: "analysis.target")
        let edited = SavedAnalysisRecipe(id: shared.id, name: "Interview", value: AnalysisRecipe(source.defaults))
        source.defaults.set(try JSONEncoder().encode([edited]), forKey: SavedAnalysisRecipe.key)
        source.defaults.set(edited.name, forKey: SavedAnalysisRecipe.selectedKey)
        let data = try ProjectSettingTransfer.capture(source, panes: [.analysis])
        let receiving = ProjectPreferences(application: app, suite: suite)
        let review = try ProjectSettingTransfer.review(data, for: receiving, panes: [.analysis], replacing: replacing)
        #expect(review.changes.contains { $0.contains("Interview (2)") })
        #expect(receiving.explicitValues.isEmpty)
        for _ in 0..<2 {
            try ProjectSettingTransfer.apply(data, to: receiving, panes: [.analysis], replacing: replacing)
            let library = SavedAnalysisRecipe.decode(receiving.defaults.data(forKey: SavedAnalysisRecipe.key))
            try #require(library.count == 2)
            #expect(library[0] == shared)
            #expect(library[1].id != edited.id)
            #expect(library[1].value == edited.value)
            #expect(SavedAnalysisRecipe.label(AnalysisRecipe(receiving.defaults), in: receiving.defaults) == "Interview (2)")
        }
        #expect(SavedAnalysisRecipe.decode(app.data(forKey: SavedAnalysisRecipe.key)) == [shared])
    }

    @Test func aMissingRecipeBlocksOnlyTheAffectedSection() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let source = ProjectPreferences(application: app, suite: suite)
        let receiving = ProjectPreferences(application: app, suite: suite)
        source.defaults.set("Absent", forKey: SavedAnalysisRecipe.selectedKey)
        source.defaults.set(2, forKey: "rewindSpeed")
        let data = try ProjectSettingTransfer.capture(source, panes: [.analysis, .transport])
        let diff = try ProjectSettingTransfer.review(data, for: receiving, panes: [.analysis, .transport], replacing: false)
        #expect(diff.missing == ["Missing analysis recipe “Absent”."])
        #expect(throws: (any Error).self) { try ProjectSettingTransfer.apply(data, to: receiving, panes: [.analysis, .transport], replacing: false) }
        #expect(receiving.explicitValues.isEmpty)
        try ProjectSettingTransfer.apply(data, to: receiving, panes: [.transport], replacing: false)
        #expect(receiving.defaults.double(forKey: "rewindSpeed") == 2)
        #expect(!receiving.overrides(key: SavedAnalysisRecipe.selectedKey))
    }
}

extension WorkspacePreferencesTests {
    @Test func exportReviewListsOnlyRecipesAndSetupsPresentInTheFile() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let source = ProjectPreferences(application: app, suite: suite)
        let other = ProjectPreferences(application: app, suite: suite)
        let audio = try AudioClip(samples: [[0, 0.5, 0]], sampleRate: 48_000)
        let options = MultipleExportOptions(source: .waveform(audio, 0..<0, [0]), name: "audit-demo",
                                            initial: .sound, folder: nil, defaults: app)
        defer { options.close() }
        let local = try ExportSetup(name: "Local album", options: options, verification: .automatic)
        let included = try ExportSetup(name: "Podcast", options: options, verification: .always)
        app.set(try ExportSetup.encoded([local]), forKey: ExportSetup.key)
        source.defaults.set(try ExportSetup.encoded([included]), forKey: ExportSetup.key)
        let radio = SavedAnalysisRecipe(name: "Radio", value: AnalysisRecipe(app))
        let music = SavedAnalysisRecipe(name: "Music", value: AnalysisRecipe(app))
        app.set(try JSONEncoder().encode([radio, music]), forKey: SavedAnalysisRecipe.key)
        source.defaults.set(radio.name, forKey: SavedAnalysisRecipe.selectedKey)
        let panes: Set<SettingsPane> = [.analysis, .files]
        let file = try ProjectSettingTransfer.capture(source, panes: panes)
        let review = try ProjectSettingTransfer.review(file, for: other, panes: panes, replacing: false, exporting: true)
        let summary = review.exported.joined(separator: "\n")
        #expect(summary.contains("Podcast") && summary.contains("Radio"))
        #expect(!summary.contains("Local album") && !summary.contains("Music"))
        #expect(SavedAnalysisRecipe.decode(review.result[SavedAnalysisRecipe.key] as? Data) == [radio])
        #expect(try ExportSetup.decode(review.result[ExportSetup.key] as? Data ?? Data()) == [included])
        #expect(other.explicitValues.isEmpty)
    }

    @Test func transferRejectsARecipeLibraryInsteadOfOneMatchingDependency() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let source = ProjectPreferences(application: app, suite: suite)
        let receiving = ProjectPreferences(application: app, suite: suite)
        let first = SavedAnalysisRecipe(name: "Dialogue", value: AnalysisRecipe(app))
        let second = SavedAnalysisRecipe(name: "Reader", value: AnalysisRecipe(app))
        source.defaults.set(try JSONEncoder().encode([first, second]), forKey: SavedAnalysisRecipe.key)
        source.defaults.set(first.name, forKey: SavedAnalysisRecipe.selectedKey)
        let file = try ProjectSettingTransfer.capture(source, panes: [.analysis])
        var root = try #require(try PropertyListSerialization.propertyList(from: file, format: nil) as? [String: Any])
        root["values"] = source.explicitValues
        let edited = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        #expect(throws: (any Error).self) { try ProjectSettingTransfer.apply(edited, to: receiving, panes: [.analysis], replacing: true) }
        #expect(receiving.explicitValues.isEmpty)
    }
}

extension WorkspacePreferencesTests {
    @Test(arguments: [false, true])
    func analysisTransferOffersTheExplicitChoiceAtMinimumSize(named: Bool) async throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: app, suite: suite)
        let model = SettingsNavigation(defaults: project.defaults, project: project)
        model.pane = .analysis
        project.defaults.set(-20, forKey: "analysis.target")
        if named {
            let recipe = SavedAnalysisRecipe(name: "Dialogue", value: AnalysisRecipe(project.defaults))
            project.defaults.set(try JSONEncoder().encode([recipe]), forKey: SavedAnalysisRecipe.key)
            project.defaults.set(recipe.name, forKey: SavedAnalysisRecipe.selectedKey)
        }
        let host = ShortcutSurface.hosting(SettingsTransferView(model: model, project: project))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 735, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        let title = named ? "settings-transfer-recipe" : "settings-transfer-single"
        try captureQualityWindow(window, name: title, appearance: .aqua)
        try captureQualityWindow(window, name: title + "-dark", appearance: .darkAqua)
        let export = ShortcutTarget(kind: "control", context: SettingsTransferView.scope,
                                    name: "settingReview.finish", action: "Activate")
        #expect(InterfaceShortcuts().controls(in: window).contains { $0.target == export && $0.enabled })
    }
}
