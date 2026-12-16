import AppKit
import SwiftUI
import Testing
@testable import AUdit

/// Exercise document transitions with the same window, responder chain and
/// undo manager. No key events are sent to the application or the desktop.
@MainActor struct DocumentWorkflowTests {
    typealias Sound = EverydayWorkflowTests.Sound

    /// Drive an AppKit display pass, including queued changes from SwiftUI.
    /// A lane can exist before it has a visible row or owns keyboard focus.
    static func layout(_ window: NSWindow) async {
        window.contentView?.layoutSubtreeIfNeeded()
        await withCheckedContinuation { completion in
            RunLoop.main.perform { completion.resume() }
        }
        window.contentView?.layoutSubtreeIfNeeded()
    }

    static func control(_ name: String, in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        return try #require(controls.first { $0.target.controlName == name }, "Missing control \(name)")
    }

    static func activate(_ name: String, in window: NSWindow) async throws {
        let action = try control(name, in: window)
        try #require(action.enabled && action.perform(), "Unavailable action \(name)")
        await layout(window)
    }

    private func requireFocus(_ track: UUID, in window: NSWindow) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            await Self.layout(window)
            if let lane = window.firstResponder as? LaneResponder, lane.track.id == track, !lane.visibleRect.isEmpty { return }
            try Task.checkCancellation()
        } while ContinuousClock.now < deadline
        try #require((window.firstResponder as? LaneResponder)?.track.id == track)
        try #require((window.firstResponder as? LaneResponder)?.visibleRect.isEmpty == false)
    }

    /// Awaiting a worker in an invisible window doesn't create a new
    /// NSEvent. Explicitly close the group at the completion boundary so
    /// Undo cannot combine the import, the edit and the track creation.
    func edit(_ sound: Sound, perform: () async throws -> Void) async rethrows {
        let automatic = sound.manager.groupsByEvent
        sound.manager.groupsByEvent = false
        sound.manager.beginUndoGrouping()
        defer {
            sound.manager.endUndoGrouping()
            sound.manager.groupsByEvent = automatic
        }
        try await perform()
    }

    private func markAndRemoveFourthNote(in sound: Sound) async throws -> AudioClip {
        let editor = sound.editor
        let original = editor.clip
        let note = 144_000..<192_000
        try #require(original.frameCount == 384_000 && original.channelCount == 2)
        try sound.press(" ", code: 49)
        try #require(sound.playback.isRunning)
        sound.playback.eventFrame = note.lowerBound
        try sound.press("[", code: 33)
        sound.playback.eventFrame = note.upperBound
        try sound.press("]", code: 30)
        try sound.press(" ", code: 49)
        try #require(editor.selection == note && editor.canPerform(.deleteSelection))
        try await edit(sound) { try sound.press("\u{7f}", code: 51) }
        let cut = editor.clip
        try #require(cut.frameCount == original.frameCount - note.count)
        for channel in 0..<2 {
            let kept = original.samples(channel: channel, in: 0..<note.lowerBound)
                + original.samples(channel: channel, in: note.upperBound..<original.frameCount)
            // Keep mismatches concise even when the input contains hundreds
            // of thousands of samples.
            #expect(kept.elementsEqual(cut.samples(channel: channel, in: 0..<cut.frameCount)))
        }
        #expect(editor.canPerform(.undo) && !editor.canPerform(.deleteSelection))
        try sound.press("z", code: 6, flags: .command)
        #expect(editor.clip.sampleIdentity == original.sampleIdentity)
        #expect(editor.selection == note && editor.canPerform(.redo))
        try sound.press("z", code: 6, flags: [.command, .shift])
        try #require(editor.clip.sampleIdentity == cut.sampleIdentity)
        #expect(editor.selection == note.lowerBound..<note.lowerBound)
        #expect(sound.window.firstResponder === sound.input)
        return cut
    }

    @Test func waveformCutSurvivesAddingTracksSavingReopeningAndExporting() async throws {
        let music = try await KeyboardPractice.sound()
        let sound = try Sound(audio: music)
        defer { sound.close() }
        let sourceBytes = try Data(contentsOf: sound.file)
        let window = try #require(sound.window as? DocumentWindow)
        let menus = ApplicationMenus(shortcuts: sound.store, keyWindow: { window })
        let previous = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = previous }
        menus.install()
        await Self.layout(window)
        let cut = try await markAndRemoveFourthNote(in: sound)
        try #require(menus.performShortcut(.toggleInspector))
        await Self.layout(window)
        try #require(menus.performShortcut(.toggleInspector))
        await Self.layout(window)
        #expect(window.firstResponder === sound.input)
        try await edit(sound) { try #require(menus.performShortcut(.addMonoTrack)) }
        let timeline = try #require(sound.document.timelineSession)
        try #require(timeline.project.tracks.count == 2)
        #expect(window === sound.document.windowControllers.first?.window)
        #expect(timeline.showsMixSaveNotice && timeline.duration == cut.frameCount)
        let ids = timeline.project.tracks.map(\.id)
        if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            for (size, name, appearance) in [
                (NSSize(width: 420, height: 320), "layered-save-compact", NSAppearance.Name.darkAqua),
                (NSSize(width: 1440, height: 900), "layered-save-wide", .aqua),
                (NSSize(width: 800, height: 414), "layered-save", .aqua)
            ] {
                window.setContentSize(size)
                window.appearance = NSAppearance(named: appearance)
                await Self.layout(window)
                try await waitForTimelineWaveform(in: window, track: timeline.project.tracks[0], visible: timeline.visibleRange)
                try captureQualityWindow(window, name: name, appearance: appearance)
            }
        }
        try await checkMixer(timeline, window: window)
        #expect(timeline.canPerform(.exportSound))
        let speed = sound.defaults.integer(forKey: "rewindSpeed") == 5 ? 3 : 5
        timeline.defaults.set(speed, forKey: "rewindSpeed")
        #expect(sound.defaults.integer(forKey: "rewindSpeed") != speed)
        let package = sound.folder.appending(path: "audit-demo.auditproject")
        // Bypass only the filesystem chooser. Save Project As must adopt
        // the package and leave the original WAV untouched.
        sound.document.projectDestination = { _ in package }
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            sound.document.chooseProjectDestination { error in
                if let error { completion.resume(throwing: error) }
                else { completion.resume() }
            }
        }
        #expect(sound.document.fileURL == package && !timeline.showsMixSaveNotice)
        #expect(try Data(contentsOf: sound.file) == sourceBytes)
        let reopened = try TimelineDocument(contentsOf: package, ofType: SoundDocument.projectType)
        defer { reopened.close() }
        let preferences = ProjectPreferences(application: sound.defaults, suite: sound.suite)
        let speech = EditorSpeech(defaults: preferences.defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let restored = TimelineSession(speech: speech, transport: SilentTimelinePlayback(), preferences: preferences)
        reopened.attach(restored)
        #expect(restored.defaults.integer(forKey: "rewindSpeed") == speed)
        #expect(restored.project.tracks.map(\.id) == ids)
        #expect(restored.canPerform(.exportSound) && !restored.showsMixSaveNotice)
        let source = MultipleExportOptions(source: .timeline(restored.project, restored.selectedTracks, selection: restored.selection),
            name: "Delivery", initial: .project, folder: sound.folder, defaults: restored.defaults, singleFile: true)
        defer { source.close() }
        source.selectFormat(.wave)
        await source.waitForReview()
        let output = sound.folder.appending(path: "Delivery.wav")
        try await ExportWriter.writeSingle(source.plan.get(), to: output)
        let delivered = try AudioFiles.read(output)
        try #require(delivered.frameCount == cut.frameCount && delivered.channelCount == 2)
        #expect(delivered.sampleRate == 48_000)
        #expect(delivered.cuePoints.map(\.name) == [1, 2, 3, 5, 6, 7, 8].map { "Note \($0)" })
        #expect(delivered.cuePoints.map(\.frame) == (0..<7).map { $0 * 48_000 })
        for channel in 0..<2 {
            let frames = 0..<cut.frameCount
            let actual = delivered.samples(channel: channel, in: frames)
            #expect(actual.elementsEqual(cut.samples(channel: channel, in: frames)))
        }
        #expect(try Data(contentsOf: sound.file) == sourceBytes)
    }

    private func checkMixer(_ session: TimelineSession, window: DocumentWindow) async throws {
        let ids = session.project.tracks.map(\.id)
        let selection = session.selectedTracks
        let destinations = CommandDirectory.audio(sound: nil, timeline: session)
        let first = try #require(destinations.first { $0.id == "track." + ids[0].uuidString })
        try #require(first.perform())
        try await requireFocus(ids[0], in: window)
        #expect(session.selectedTracks == selection)
        let view = MixerView(session: session).defaultAppStorage(session.defaults)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
        panel.identifier = .init("AUdit.Surface.Mixer")
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 820, height: 400))
        await Self.layout(panel)
        try await Self.activate("mixer.next", in: panel)
        #expect(session.selectedTracks == selection && session.keyboardFocusTrack == ids[0])
        try await Self.activate("mixer.selectInTimeline", in: panel)
        try await requireFocus(ids[1], in: window)
        #expect(session.selectedTracks == [ids[1]])
        try await Self.activate("strip.mute", in: panel)
        #expect(session.project.tracks.map(\.muted) == [false, true])
        try await Self.activate("strip.mute", in: panel)
        #expect(session.project.tracks.allSatisfy { !$0.muted })
        #expect(!panel.isVisible && !window.isVisible)
    }
}

extension DocumentWorkflowTests {
    @Test func silenceASelectionOnOneOfTwoTracksAndUndo() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let original = try Data(contentsOf: sound.file)
        let bed = sound.folder.appending(path: "bed.wav")
        let notes = [Float](repeating: 0.125, count: sound.left.count)
        try AudioFiles.write(AudioClip(samples: [notes, notes], sampleRate: 48_000), to: bed, encoding: .wave)
        try #require(sound.document.canPerformTrackCommand(.addStereoTrack) == true)
        await edit(sound) { sound.document.performTrackCommand(.addStereoTrack) }
        let session = try #require(sound.document.timelineSession)
        try #require(session.project.tracks.count == 2)
        let backing = session.project.tracks[1].id
        await edit(sound) {
            session.replaceTrack(backing, from: bed)
            await session.operation?.value
        }
        try #require(session.errorMessage == nil && !session.busy)
        session.selectMixerTrackInTimeline(backing)
        try await requireFocus(backing, in: sound.window)
        let untouched = session.project.tracks[0].regions
        let range = 2..<4
        session.selection = range
        let originalMix = try await TimelineMixer.render(session.project)
        try #require(session.selectedTracks == [backing] && session.canPerform(.mute))
        try await edit(sound) { try #require(session.perform(.mute)) }
        let result = try await TimelineMixer.render(session.project)
        try #require(result.frameCount == notes.count && result.channelCount == 2)
        for (channel, dry) in [sound.left, sound.right].enumerated() {
            let expected = dry.indices.map { range.contains($0) ? dry[$0] : dry[$0] + notes[$0] }
            #expect(result.samples(channel: channel, in: dry.indices) == expected)
            #expect(originalMix.samples(channel: channel, in: dry.indices) == dry.map { $0 + 0.125 })
        }
        #expect(session.project.tracks[0].regions == untouched)
        #expect(session.selectedTracks == [backing] && session.canPerform(.undo))
        try #require(sound.manager.undoActionName == "Silence Selection")
        try #require(session.perform(.undo))
        let restored = try await TimelineMixer.render(session.project)
        #expect(restored.interleaved(0..<notes.count) == originalMix.interleaved(0..<notes.count))
        #expect(session.canPerform(.redo) && session.selection == range)
        try await requireFocus(backing, in: sound.window)
        #expect(try Data(contentsOf: sound.file) == original)
    }
}
