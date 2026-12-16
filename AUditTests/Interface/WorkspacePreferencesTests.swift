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
        for name in ["Take.caf","Routes.json","Finished"] { try Data(name.utf8).write(to: take.appending(path: name)) }
        try await TakeRecovery.archive(.init(id: take, date: .now, seconds: 0.1, bytes: 8, finished: true), under: archive)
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
