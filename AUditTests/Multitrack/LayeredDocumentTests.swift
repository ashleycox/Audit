import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct LayeredDocumentTests {
    @MainActor private struct Fixture {
        let directory: URL
        let url: URL
        let document: SoundDocument
        let defaults: UserDefaults
        let suite = UUID().uuidString

        init() throws {
            directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            url = directory.appending(path: "Interview.wav")
            var audio = try AudioClip(samples: [[0.25, 0.5, -0.25, -0.5], [-0.5, -0.25, 0.5, 0.25]], sampleRate: 48_000)
            audio.cuePoints = [.init(frame: 1, name: "Start")]
            try AudioFiles.write(audio, to: url, encoding: .wave)
            document = try SoundDocument(contentsOf: url, ofType: "com.microsoft.waveform-audio")
            defaults = try #require(UserDefaults(suiteName: suite))
            document.warningDefaults = defaults
            document.makeProjectPreferences = { [defaults, suite] in ProjectPreferences(application: defaults, suite: suite) }
            document.makeWindowControllers()
        }

        func close() {
            document.close()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func save(_ destination: URL, project: Bool = false, operation: NSDocument.SaveOperationType? = nil) async throws {
            let type = project ? SoundDocument.projectType : "com.microsoft.waveform-audio"
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                document.save(to: destination, ofType: type, for: operation ?? (project ? .saveAsOperation : .saveOperation)) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        }
    }

    @Test func tracksMenuCreatesTrackInSameWindowAndUndoRestoresWaveform() throws {
        let f = try Fixture()
        defer { f.close() }
        let originalMenus = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = originalMenus }
        let window = try #require(f.document.windowControllers.first?.window)
        let editor = try #require(f.document.session)
        editor.select(1..<3)
        let menus = ApplicationMenus(keyWindow: { window })
        menus.install()
        let file = try #require(NSApp.mainMenu?.item(withTitle: "File")?.submenu)
        #expect(file.item(withTitle: "New")?.submenu?.items.map(\.title) == ["New Sound", "New Project"])
        #expect(file.item(withTitle: "Import")?.submenu?.items.map(\.title) == ["Import and Create…", "Import Audio into Track…", "Import and Replace…", "Import Timeline…"])
        let save = try #require(file.item(withTitle: "Save"))
        func checkSave(_ title: String) {
            #expect(menus.validateMenuItem(save))
            #expect(save.title == title)
            #expect(menus.paletteTitle(.saveDocument, in: window) == title)
            #expect(EditorCommand.menuCommand(for: save) == .saveDocument)
        }
        checkSave("Save")
        let tracks = try #require(NSApp.mainMenu?.item(withTitle: "Tracks")?.submenu)
        #expect(tracks.items.prefix(3).map(\.title) == ["Add Track", "Mono Track", "Stereo Track"])
        let manager = try #require(f.document.undoManager)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        // Use the native Tracks action with an existing sound window. It should promote that document to a
        // layered editor while leaving undo able to restore the waveform.
        let added = menus.performShortcut(.addMonoTrack)
        manager.endUndoGrouping()
        try #require(added)
        let timeline = try #require(f.document.timelineSession)
        #expect(timeline.project.tracks.count == 2)
        #expect(timeline.project.tracks.last?.format == .mono)
        checkSave("Save Mix")
        #expect(timeline.showsMixSaveNotice)
        #expect(timeline.selection == 1..<3)
        #expect(f.document.fileURL == f.url)
        #expect(f.document.windowControllers.count == 1 && f.document.windowControllers.first?.window === window)
        manager.undo()
        checkSave("Save")
        #expect(f.document.session === editor && !f.document.needsProjectDestination)
        #expect(editor.selection == 1..<3)
        manager.redo()
        checkSave("Save Mix")
        #expect(timeline.showsMixSaveNotice)
        #expect(f.document.timelineSession === timeline && timeline.project.tracks.count == 2)
    }

    @Test func saveWritesAudibleMixAndProjectSaveAsChangesTheDestination() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.document.performTrackCommand(.moveSelectionLeaveSilence)
        let timeline = try #require(f.document.timelineSession)
        let moved = try #require(timeline.selectedTrack)
        timeline.updateTrack(moved.id, action: "Gain") { $0.gainDB = -6.020599913279624 }
        var calls = 0
        f.document.mixSaveChoice = { url in
            #expect(url == f.url)
            calls += 1
            return (.mix, .application)
        }
        try await f.save(f.url)
        #expect(calls == 1)
        let saved = try AudioFiles.read(f.url)
        #expect(saved.samples(channel: 0, in: 0..<4) == [0.125, 0.25, -0.125, -0.25])
        #expect(saved.samples(channel: 1, in: 0..<4) == [-0.25, -0.125, 0.25, 0.125])
        #expect(saved.cuePoints.first?.name == "Start")
        #expect(f.document.needsProjectDestination && f.document.fileURL == f.url)
        #expect(timeline.showsMixSaveNotice)
        #expect(EditorCommand.saveDocument.title(in: f.document) == "Save Mix")
        try await f.save(f.url)
        #expect(calls == 1)
        let package = f.directory.appending(path: "Interview.auditproject")
        try await f.save(package, project: true)
        #expect(f.document.fileURL == package)
        #expect(f.document.fileType == SoundDocument.projectType)
        #expect(!f.document.needsProjectDestination)
        #expect(!timeline.showsMixSaveNotice)
        #expect(EditorCommand.saveDocument.title(in: f.document) == "Save")
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.tracks.count == 2)
        #expect(reopened.tracks.last?.gainDB == moved.gainDB - 6.020599913279624)
    }

    @Test func projectSaveAsKeepsEarlierWaveformUndoAndRedoVisibleAndSavable() async throws {
        let f = try Fixture()
        defer { f.close() }
        let editor = try #require(f.document.session)
        let undo = try #require(f.document.undoManager)
        let original = editor.clip
        undo.groupsByEvent = false
        editor.select(1..<3)
        undo.beginUndoGrouping()
        editor.perform(.trim)
        undo.endUndoGrouping()
        let trimmed = editor.clip
        try #require(trimmed.frameCount == 2)

        undo.beginUndoGrouping()
        f.document.performTrackCommand(.addMonoTrack)
        undo.endUndoGrouping()
        let timeline = try #require(f.document.timelineSession)
        let trackIDs = timeline.project.tracks.map(\.id)
        let initialRevision = try #require(f.document.originalTimelineRevision)
        let package = f.directory.appending(path: "Interview.auditproject")
        try await f.save(package, project: true)
        try #require(f.document.fileType == SoundDocument.projectType)

        // Undo Add Track, then reach the Trim recorded by the waveform editor.
        try #require(timeline.perform(.undo))
        try #require(timeline.project.tracks.count == 1 && timeline.revision == initialRevision)
        try #require(timeline.perform(.undo))
        func checkAudio(_ project: TimelineProject, equals expected: AudioClip) throws {
            let track = try #require(project.tracks.first)
            let region = try #require(track.regions.first)
            let audio = try #require(project.assets[region.asset])
            #expect(track.id == trackIDs[0] && region.start == 0 && region.source == 0..<expected.frameCount)
            #expect(audio.interleaved(region.source) == expected.interleaved(0..<expected.frameCount))
            #expect(audio.cuePoints == expected.cuePoints)
        }
        #expect(f.document.timelineSession === timeline && timeline.duration == original.frameCount)
        #expect(f.document.originalTimelineRevision == initialRevision)
        try checkAudio(timeline.project, equals: original)
        try await f.save(package, project: true, operation: .saveOperation)
        try checkAudio(TimelineArchive.read(from: package), equals: original)

        try #require(timeline.perform(.redo))
        try checkAudio(timeline.project, equals: trimmed)
        try #require(timeline.perform(.redo))
        #expect(timeline.project.tracks.map(\.id) == trackIDs)
        try await f.save(package, project: true, operation: .saveOperation)
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.tracks.map(\.id) == trackIDs)
        try checkAudio(reopened, equals: trimmed)
    }

    @Test func savingSoloedMonoTrackKeepsTheOriginalStereoWaveLayout() async throws {
        let f = try Fixture()
        defer { f.close() }
        let samples: [Float] = [0.125, 0.25, -0.375, -0.5]
        let mono = try AudioClip(samples: [samples], sampleRate: 48_000)
        let source = f.directory.appending(path: "Voice.wav")
        try AudioFiles.write(mono, to: source, encoding: .wave)
        f.document.importIntoSound([source], replacing: false)
        let timeline = try #require(f.document.timelineSession)
        await timeline.operation?.value
        let imported = try #require(timeline.selectedTrack)
        try #require(timeline.project.format(of: imported) == .mono)
        timeline.updateTrack(imported.id, action: "Solo") { $0.solo = true }
        f.document.mixSaveChoice = { _ in (.mix, .ask) }

        try await f.save(f.url)
        let saved = try AudioFiles.read(f.url)
        try #require(saved.channelCount == 2 && saved.frameCount == samples.count)
        for channel in 0..<2 { #expect(saved.samples(channel: channel, in: 0..<samples.count) == samples) }
        #expect(timeline.project.audibleTracks.map(\.id) == [imported.id])
    }

    @Test func waveformAudioSavePreventsAddingATrackUntilItFinishes() async throws {
        let f = try Fixture()
        defer { f.close() }
        let editor = try #require(f.document.session)
        let output = f.directory.appending(path: "Copy.flac")
        f.document.confirmAudioReplacement = { _, _, encoding, notice, _, _ in
            #expect(encoding == .flac)
            #expect(notice?.contains("FLAC") == true)
            return false
        }
        // The FLAC save checks the destination asynchronously on every explicit
        // save. The attempt below runs on the same main-actor turn as the request.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            f.document.save(to: output, ofType: "org.xiph.flac", for: .saveToOperation) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
            #expect(f.document.savingAudio)
            #expect(f.document.canPerformTrackCommand(.addMonoTrack) == false)
            f.document.performTrackCommand(.addMonoTrack)
            #expect(f.document.timelineSession == nil && f.document.session === editor)
        }
        #expect(!f.document.savingAudio && f.document.canPerformTrackCommand(.addMonoTrack) == true)
        let saved = try AudioFiles.read(output)
        #expect(saved.interleaved(0..<saved.frameCount) == editor.clip.interleaved(0..<editor.clip.frameCount))
        f.document.performTrackCommand(.addMonoTrack)
        #expect(f.document.timelineSession?.project.tracks.count == 2)
    }

    @Test func cancellingLayeredSavePreservesOriginalAndKeepsWarningEnabled() async throws {
        let f = try Fixture()
        defer { f.close() }
        let original = try Data(contentsOf: f.url)
        f.document.performTrackCommand(.addStereoTrack)
        f.document.mixSaveChoice = { _ in (.cancel, .application) }
        await #expect(throws: CocoaError(.userCancelled)) { try await f.save(f.url) }
        #expect(try Data(contentsOf: f.url) == original)
        #expect(WarningPreference.layeredAudioSave.enabled(in: f.defaults))
        #expect(f.document.timelineSession?.project.tracks.count == 2)
        #expect(f.document.timelineSession?.showsMixSaveNotice == true)
        #expect(EditorCommand.saveDocument.title(in: f.document) == "Save Mix")
    }

    @Test func projectSaveDisablesMixCommandsUntilTheNewDestinationIsKnown() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.document.performTrackCommand(.addMonoTrack)
        let source = try Data(contentsOf: f.url)
        let package = f.directory.appending(path: "Interview.auditproject")
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            f.document.save(to: package, ofType: SoundDocument.projectType, for: .saveAsOperation) { error in
                if let error { completion.resume(throwing: error) }
                else { completion.resume() }
            }
            // The first save owns the destination until its callback.
            #expect(!f.document.canSaveAudioDocument)
            f.document.mixSaveChoice = { _ in
                Issue.record("A second save reached the mix confirmation.")
                return (.cancel, .ask)
            }
            var rejected = false
            f.document.save(to: f.url, ofType: "com.microsoft.waveform-audio", for: .saveOperation) { error in
                rejected = error is TimelineFailure
            }
            #expect(rejected)
        }
        #expect(f.document.canSaveAudioDocument && f.document.fileURL == package)
        #expect(try Data(contentsOf: f.url) == source)
        #expect(f.document.timelineSession?.showsMixSaveNotice == false)
    }

    @Test func importReplacesOnlyTheChosenTrackAndUndoRestoresItsContents() async throws {
        let f = try Fixture()
        defer { f.close() }
        let addition = try AudioClip(samples: [[0.125, 0.5]], sampleRate: 48_000)
        // Write a short source file to enter through document import. The existing audio, the new track, and
        // the later track replacement can then be distinguished by their sample contents.
        let source = f.directory.appending(path: "Other.wav")
        try AudioFiles.write(addition, to: source, encoding: .wave)
        let undo = try #require(f.document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        f.document.importIntoSound([source], replacing: false)
        let timeline = try #require(f.document.timelineSession)
        await timeline.operation?.value
        undo.endUndoGrouping()
        let imported = try #require(timeline.selectedTrack)
        let original = try #require(timeline.project.tracks.first)
        #expect(original.duration == 4 && imported.duration == 2)
        undo.beginUndoGrouping()
        timeline.replaceTrack(imported.id, from: f.url)
        await timeline.operation?.value
        undo.endUndoGrouping()
        #expect(timeline.selectedTrack?.id == imported.id && timeline.selectedTrack?.duration == 4)
        #expect(timeline.project.tracks.first?.regions == original.regions)
        #expect(timeline.selectedTrack?.name == imported.name)
        undo.undo()
        #expect(timeline.selectedTrack?.regions == imported.regions)
    }

    @Test func aRecoveredArrangementSavesItsMixToTheOriginalSound() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.document.performTrackCommand(.addStereoTrack)
        let recovery = f.directory.appending(path: "Recovery")
        try f.document.write(to: recovery, ofType: SoundDocument.projectType)
        let recovered = SoundDocument()
        recovered.fileURL = f.url
        recovered.fileType = "com.microsoft.waveform-audio"
        try recovered.read(from: recovery, ofType: "com.microsoft.waveform-audio")
        recovered.makeWindowControllers()
        defer { recovered.close() }
        try #require(recovered.timelineSession?.project.tracks.count == 2)
        #expect(recovered.needsProjectDestination)
        #expect(recovered.timelineSession?.showsMixSaveNotice == true)
        #expect(EditorCommand.saveDocument.title(in: recovered) == "Save Mix")
        #expect(recovered.undoHistory.savedID == nil)
        #expect(recovered.timelineSession?.project.originalSound?.format?.bits == f.document.waveform?.clip.sourceFormat?.bits)
        var warned = false
        recovered.warningDefaults = f.defaults
        recovered.mixSaveChoice = { _ in warned = true; return (.mix, .ask) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            recovered.save(to: f.url, ofType: "com.microsoft.waveform-audio", for: .saveOperation) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        #expect(warned)
        #expect(recovered.undoHistory.savedID == nil)
        let audio = try AudioFiles.read(f.url)
        #expect(audio.frameCount == 4 && audio.channelCount == 2)
        #expect(audio.samples(channel: 0, in: 0..<4) == [0.25, 0.5, -0.25, -0.5])
    }

    @Test func channelConversionKeepsTheSingleWaveformAndItsSaveDestination() async throws {
        let f = try Fixture()
        defer { f.close() }
        let editor = try #require(f.document.session)
        editor.select(1..<3)
        f.document.performTrackCommand(.convertTrackToMono)
        #expect(editor.navigation.dialog == .mixToMono)
        editor.navigation.dialog = nil
        let observe = editor.onChange
        await withCheckedContinuation { continuation in
            editor.onChange = { clip in
                observe?(clip)
                editor.onChange = observe
                continuation.resume()
            }
            editor.convertWholeSound(to: .mono)
        }
        #expect(editor.clip.channelCount == 1)
        #expect(editor.clip.samples(channel: 0, in: 0..<4) == [-0.125, 0.125, 0.125, -0.125])
        #expect(editor.selection == 1..<3 && f.document.timelineSession == nil)
        f.document.mixSaveChoice = { _ in Issue.record("A waveform save prompted for a project"); return (.cancel, .ask) }
        try await f.save(f.url)
        #expect(try AudioFiles.read(f.url).channelCount == 1)
    }

    @Test(arguments: [EditorCommand.convertTrackToMono, .importReplace])
    func undoingAWholeSoundLayoutChangeRestoresRightChannelEditing(_ operation: EditorCommand) async throws {
        let f = try Fixture()
        defer { f.close() }
        let editor = try #require(f.document.session)
        let original = editor.clip
        editor.select(1..<3)
        try #require(editor.performChannelCommand(.editRightChannel))
        try #require(editor.selectedChannels == [1])
        let source = f.directory.appending(path: "Replacement.wav")
        if operation == .importReplace {
            try AudioFiles.write(AudioClip(samples: [[0.125, 0.5]], sampleRate: 48_000), to: source, encoding: .wave)
        }
        let undo = try #require(f.document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let observe = editor.onChange
        await withCheckedContinuation { continuation in
            editor.onChange = { clip in
                observe?(clip)
                editor.onChange = observe
                continuation.resume()
            }
            if operation == .importReplace { f.document.importIntoSound([source], replacing: true) }
            else { editor.convertWholeSound(to: .mono) }
        }
        undo.endUndoGrouping()
        try #require(editor.clip.channelCount == 1 && editor.navigation.channelScope == nil)
        try #require(undo.canUndo)
        undo.undo()
        #expect(editor.selectedChannels == [1] && editor.selection == 1..<3)
        #expect(editor.clip.interleaved(0..<editor.clip.frameCount) == original.interleaved(0..<original.frameCount))
        #expect(f.document.session === editor && f.document.timelineSession == nil)
    }

    @Test func saveWarningNamesTheAudioDestinationAndOffersAProject() throws {
        // Use a representative audio URL to check that the alert tells the user which file is at risk. Its
        // three buttons must distinguish a flattened mix, a project save, and cancellation.
        let alert = LayeredSaveWarning.alert(for: URL(fileURLWithPath: "/example/Interview.wav"))
        #expect(alert.messageText.contains("Interview.wav"))
        #expect(alert.buttons.map(\.title) == ["Save Mix", "Save Project As…", "Cancel"])
        let scope = try #require(alert.accessoryView as? NSPopUpButton)
        #expect(scope.indexOfSelectedItem == 0)
        #expect(scope.itemTitles == ["Ask next time", "Skip for this project", "Skip on this Mac"])
    }

    @Test func resetWarningsRestoresEverySuppressionAndKeepsOtherPreferences() throws {
        let f = try Fixture()
        defer { f.close() }
        let store = ShortcutStore(defaults: f.defaults)
        store.warnAboutVoiceOverShortcuts = false
        WarningPreference.layeredAudioSave.setEnabled(false, in: f.defaults)
        f.defaults.set(19, forKey: "rewindSpeed")
        var announcements: [String] = []
        let speech = EditorSpeech(defaults: f.defaults, voiceOverEnabled: { true }, post: { text, _ in announcements.append(text) })
        let host = ShortcutSurface.hosting(GeneralSettings(defaults: f.defaults, shortcuts: store, speech: speech))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "General"
        window.setContentSize(.init(width: 620, height: 150))
        host.view.layoutSubtreeIfNeeded()
        let reset = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.contains("Reset Warnings") })
        #expect(reset.perform())
        #expect(announcements == ["Warnings reset"])
        #expect(WarningPreference.allCases.allSatisfy { $0.enabled(in: f.defaults) })
        #expect(store.warnAboutVoiceOverShortcuts)
        #expect(f.defaults.integer(forKey: "rewindSpeed") == 19)
    }
}
