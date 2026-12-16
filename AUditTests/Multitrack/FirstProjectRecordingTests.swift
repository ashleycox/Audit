import AppKit
import SwiftUI
import Testing
@testable import AUdit

/// Route a local F9 through the real editor and setup sheet. A synthetic
/// four-channel interface replaces the hardware boundary, including device
/// discovery, so every run starts with identical formats and samples.
@MainActor struct FirstProjectRecordingTests {
    private let suite = UUID().uuidString
    private let defaults: UserDefaults
    private let router = InterfaceShortcuts()

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    /// NSWindow.beginSheet orders an invisible editor onto the desktop.
    /// Intercept presentation only. The application still builds the real
    /// native panel and routes its controls through the usual handlers.
    @MainActor private final class SheetHost: NSWindow {
        private(set) var panel: NSWindow?
        private var completion: ((NSApplication.ModalResponse) -> Void)?

        override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            panel = sheet
            completion = handler
        }

        override func endSheet(_ sheet: NSWindow) {
            guard panel === sheet else { return }
            panel = nil
            completion?(.stop)
            completion = nil
        }
    }

    private actor Input {
        let samples: AudioClip
        let fails: Bool
        private(set) var request: ProjectCaptureRequest?

        init(fails: Bool) throws {
            self.fails = fails
            samples = try AudioClip(samples: [[0, 0, 0], [0.25, 0, -0.25], [0.5, 0, -0.5], [-0.75, 0, 0.75]],
                                    sampleRate: 48_000)
        }

        func begin(_ request: ProjectCaptureRequest) throws {
            self.request = request
            if fails { throw TimelineFailure.invalid("Disconnected input.") }
        }

        func finish() throws -> CaptureResult {
            let active = try #require(request)
            let manifest = RecordingSession.TakeManifest(sampleRate: active.rate, routes: active.inputs,
                                                         offsets: active.inputs.map(\.route.firstChannel), startFrame: active.frame)
            let takes = try manifest.capturedTracks(from: samples, inserts: [:])
            return CaptureResult(takes: takes, warning: nil, recoveryFolder: .temporaryDirectory,
                                 origin: active.frame, masterInserts: active.mix.inserts)
        }
    }

    private func withProject(channels: Int?, fails: Bool = false, transport: Bool = true,
                             check: @MainActor (TimelineSession, DocumentWindow, SheetHost, Input) async throws -> Void) async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Narration", forKey: "newTrack.prefix")
        defaults.set(transport, forKey: "showEditorTransport")
        defaults.set(true, forKey: "projectRecordingOwnInput")
        let device = CaptureSource.device("Studio")
        if let channels {
            let route = RecordingRoute(source: device, firstChannel: 1, channels: channels)
            defaults.set(try JSONEncoder().encode(route), forKey: "projectRecordingInput")
        }
        let inventory = RecordingPathInventory(inputs: [.init(id: device, name: "Studio interface", channels: 4, rate: 48_000)],
                                               outputs: [], system: 0, destination: URL(filePath: "/Recorded Takes"),
                                               bytes: 4_608_000_000)
        let input = try Input(fails: fails)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback(),
                                      recordingInventory: inventory, startCapture: { _, request in try await input.begin(request) },
                                      finishCapture: { _ in try await input.finish() })
        session.load(.init(sampleRate: 48_000, tracks: []))
        let document = TimelineDocument()
        document.fileType = SoundDocument.projectType
        document.attach(session)
        let host = SheetHost(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: host))
        let controller = DocumentWindow.controller(for: TimelineView(session: session).defaultAppStorage(defaults),
                                                   speech: speech, waveform: false)
        document.addWindowController(controller)
        defer { document.close() }
        let window = try #require(controller.window as? DocumentWindow)
        defer { if let sheet = host.panel { host.endSheet(sheet) } }
        window.setContentSize(.init(width: 420, height: 320))
        window.applyInitialFocus(in: defaults)
        try #require(document.windowControllers.first?.window === host)
        try await check(session, window, host, input)
        #expect(host.panel == nil && !host.isVisible && !window.isVisible && !window.isKeyWindow)
    }

    private func record(in window: DocumentWindow) throws {
        let chord = ShortcutChord("f9")
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .function,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: 101))
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { window })
        try #require(menus.canRunPaletteCommand(.record, in: window))
        try #require(router.handle(event, store: store, keyWindow: window) { command in
            #expect(command == .record)
            return menus.runPaletteCommand(command, in: window)
        })
    }

    private func control(_ name: String, in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        return try #require(router.controls(in: window).first { $0.target.controlName == name }, "\(name)")
    }

    @Test func firstTakeCanBeCancelledWithoutCreatingOrArmingAnything() async throws {
        try await withProject(channels: nil) { session, window, host, input in
            let action = try control("emptyEditor.record", in: window)
            #expect(WaveformShortcutCatalogue.targets.contains(action.target))
            try #require(action.enabled && action.perform())
            let sheet = try #require(host.panel)
            #expect(sheet.title == "Set Up Recording")
            #expect(try !control("recordSetup.start", in: sheet).enabled)
            #expect(try !control("recordSetup.check", in: sheet).enabled)
            try captureQualityWindow(sheet, name: "first-recording-no-input", appearance: .aqua)
            try #require(try control("Cancel", in: sheet).perform())
            #expect(await input.request == nil)
            #expect(session.project.tracks.isEmpty && session.selectedTracks.isEmpty)
            #expect(session.undoManager?.canUndo == false)
            #expect(!session.canCheckArmedInputs && !session.canPerform(.recordTake))
        }
    }

    @Test(arguments: [1, 2, 3])
    func f9RecordsTheChosenChannelsAndUndoRestoresTheEmptyProject(channels: Int) async throws {
        try await withProject(channels: channels) { session, window, host, input in
            let undo = try #require(session.undoManager)
            try record(in: window)
            let sheet = try #require(host.panel)
            let start = try control("recordSetup.start", in: sheet)
            try #require(start.enabled)
            #expect(!router.controls(in: sheet).contains { $0.target.controlName == "recordSetup.arm" })
            if channels == 2 {
                try captureQualityWindow(sheet, name: "first-recording", appearance: .aqua)
                sheet.setContentSize(.init(width: 444, height: ProjectRecordingView.sizes(createsTrack: true).compact.height))
                try captureQualityWindow(sheet, name: "first-recording-minimum", appearance: .darkAqua)
            }
            try #require(start.perform())
            let starting = try #require(session.captureTransition)
            try #require(await starting.value)
            let id = try #require(session.firstRecordingTrack?.id)
            let request = try #require(await input.request)
            #expect(request.frame == 0 && request.rate == 48_000)
            #expect(request.inputs.map(\.track) == [id] && request.captionTrack == id)
            #expect(session.recording && !session.canPerform(.setupRecording))
            #expect(session.canPerform(.stopRecording) && !session.canPerform(.addMonoTrack))
            #expect(window.focusAudioEditor())
            session.trackLevels = [id: 0.5]
            #expect(session.perform(.readLevels) && session.perform(.readTrack))
            #expect(session.project.tracks.isEmpty && !undo.canUndo)
            if channels == 2 {
                try captureQualityWindow(window, name: "first-recording-active", appearance: .darkAqua)
            }
            #expect(host.panel == nil)
            try record(in: window)
            let finishing = try #require(session.captureTransition)
            try #require(await finishing.value)
            let track = try #require(session.project.tracks.first)
            #expect(session.project.tracks.count == 1 && session.firstRecordingTrack == nil)
            #expect(track.id == id && track.name == "Narration 1" && track.armed)
            #expect(track.format == (channels == 1 ? TrackFormat.mono : .stereo))
            #expect(track.input?.firstChannel == 1 && track.input?.channels == channels)
            let region = try #require(track.regions.first)
            let audio = try #require(session.project.assets[region.asset])
            #expect(region.source == 0..<3 && region.start == 0 && audio.frameCount == 3)
            #expect(audio.channelCount == channels)
            for channel in 0..<channels {
                #expect(audio.samples(channel: channel, in: 0..<3) == input.samples.samples(channel: channel + 1, in: 0..<3))
            }
            #expect(session.selectedTracks == [id] && session.selection == 0..<3 && session.position == 0)
            #expect(session.canPerform(.undo) && !session.canPerform(.stopRecording))
            let limit = ContinuousClock.now + .seconds(3)
            while (window.firstResponder as? LaneResponder)?.track.id != id, ContinuousClock.now < limit {
                window.contentView?.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect((window.firstResponder as? LaneResponder)?.track.id == id)
            undo.undo()
            #expect(!undo.canUndo && session.project.tracks.isEmpty && session.project.assets.isEmpty)
            #expect(session.selectedTracks.isEmpty && session.keyboardFocusTrack == nil)
            #expect(session.canPerform(.record) && !session.canPerform(.recordTake))
            undo.redo()
            #expect(session.project.tracks.map(\.id) == [id] && session.selection == 0..<3)
        }
    }

    @Test func aFailedStartDoesNotLeaveAnEmptyArmedTrackOrUndoStep() async throws {
        try await withProject(channels: 1, fails: true) { session, window, host, _ in
            try record(in: window)
            let sheet = try #require(host.panel)
            try #require(try control("recordSetup.start", in: sheet).perform())
            let task = try #require(session.captureTransition)
            #expect(await !task.value)
            #expect(session.errorMessage == "Disconnected input.")
            #expect(session.firstRecordingTrack == nil && session.project.tracks.isEmpty)
            #expect(!session.busy && session.canPerform(.record) && !session.canPerform(.undo))
        }
    }

    @Test func stopWhileTheLineCheckReleasesItsInputCancelsThePendingTake() async throws {
        try await withProject(channels: 1) { session, _, _, input in
            let draft = ProjectRecordingDraft(session)
            let track = try #require(draft.track)
            let (wait, release) = AsyncStream<Void>.makeStream()
            let closingCheck = Task { for await _ in wait { break } }
            defer { release.finish() }
            session.startRecording(firstTrack: track, after: closingCheck)
            let task = try #require(session.captureTransition)
            #expect(!session.canPerform(.record) && !session.canPerform(.setupRecording))
            try #require(session.perform(.stopRecording))
            release.finish()
            #expect(await task.value)
            #expect(await input.request == nil)
            #expect(session.firstRecordingTrack == nil && session.project.tracks.isEmpty)
            #expect(session.canPerform(.record) && !session.canPerform(.stopRecording))
        }
    }

    @Test func changingTheDraftChannelsUpdatesOnlyTheFutureTrack() async throws {
        try await withProject(channels: nil) { session, _, _, _ in
            var draft = ProjectRecordingDraft(session)
            #expect(draft.createsTrack && draft.track?.armed == false)
            let id = try #require(draft.track?.id)
            draft.edit { $0.input = .init(source: .device("Studio"), firstChannel: 1, channels: 2) }
            #expect(draft.track?.format == .stereo && draft.track?.armed == true)
            draft.edit { $0.input?.channels = 1 }
            #expect(draft.track?.format == .mono && draft.track?.id == id)
            draft.edit { $0.input = nil }
            #expect(draft.track?.armed == false && session.project.tracks.isEmpty)
            session.addTrack(format: .mono)
            #expect(!draft.apply(to: session))
            #expect(session.project.tracks.count == 1 && session.project.tracks.first?.id != id)
        }
    }

    @Test func recordingOneOfTwoIdenticallyNamedTracksRetainsItsProjectNumber() async throws {
        try await withProject(channels: nil) { session, _, _, _ in
            let route = RecordingRoute(source: .device("Studio"), firstChannel: 0, channels: 1)
            let armed = TimelineTrack(name: "Host", armed: true, input: route)
            session.load(.init(tracks: [.init(name: "Host"), armed]))
            let routeToRecord = try #require(session.recordingInputs([armed], monitoring: []).first)
            #expect(routeToRecord.displayName == "Track 2, Host")
            #expect(routeToRecord.name == "Host")
            let restored = try JSONDecoder().decode(ArmedInput.self, from: JSONEncoder().encode(routeToRecord))
            #expect(restored.name == "Host" && restored.displayName == routeToRecord.displayName)
        }
    }

    @Test func theFirstTakeCanBeStoppedWhenTransportControlsAreHidden() async throws {
        try await withProject(channels: 1, transport: false) { session, window, host, _ in
            try record(in: window)
            let sheet = try #require(host.panel)
            let start = try control("recordSetup.start", in: sheet)
            try #require(start.perform())
            let begin = try #require(session.captureTransition)
            try #require(await begin.value)
            #expect(window.focusAudioEditor())
            let stop = try control("recordSetup.stopFirst", in: window)
            #expect(RecordingShortcutCatalogue.targets.contains(stop.target))
            try captureQualityWindow(window, name: "first-recording-hidden-transport", appearance: .aqua)
            try #require(stop.enabled && stop.perform())
            let finish = try #require(session.captureTransition)
            #expect(await finish.value)
            #expect(!session.recording && session.project.tracks.first?.regions.count == 1)
        }
    }

    @Test func anOlderDeviceScanCannotReplaceAFreshInputList() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults)
        defer { session.close() }
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (paused, resume) = AsyncStream<Void>.makeStream()
        defer { signal.finish(); resume.finish() }
        let old = Task {
            await session.refreshInputs {
                signal.yield()
                for await _ in paused { break }
                throw TimelineFailure.invalid("Stale hardware failure")
            }
        }
        for await _ in entered { break }
        let device = InputChoice(id: .device("Studio"), name: "Studio", channels: 4)
        await session.refreshInputs { [device] }
        resume.finish()
        await old.value
        #expect(session.availableInputs == [device] && session.errorMessage == nil)
    }
}
