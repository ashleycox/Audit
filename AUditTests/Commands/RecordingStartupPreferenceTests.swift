import AppKit
import CoreAudio
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct RecordingStartupPreferenceTests {
    private let suite = UUID().uuidString
    private let defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    @Test func systemOutputNeedsNoDeviceLookupAcrossPlaybackStarts() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var calls = 0
        // Count lookups while toggling monitoring across several route resolutions. System output should keep
        // returning the default route without resolving an explicit device ID.
        for monitoring in [false, true, false] {
            let route = try OutputRouting.route(monitoring: monitoring, defaults: defaults) { _ in calls += 1; return nil }
            #expect(route == OutputRouting.Route())
        }
        #expect(calls == 0)
    }

    @Test func fallbackDropsTheMissingDevicesChannelMapAndKeepsItsSavedChoice() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("headphones", forKey: "playbackDevice")
        defaults.set(3, forKey: "playbackPair")
        #expect(throws: TimelineFailure.self) {
            try OutputRouting.route(monitoring: false, defaults: defaults, resolve: { _ in nil })
        }
        defaults.set(true, forKey: "fallbackToSystemOutput")
        let missing = try OutputRouting.route(monitoring: false, defaults: defaults, resolve: { _ in nil })
        #expect(missing.device == nil && missing.pair == 0)
        let reconnected = try OutputRouting.route(monitoring: false, defaults: defaults) { uid in
            #expect(uid == "headphones")
            return 16
        }
        #expect(reconnected.device == 16 && reconnected.pair == 3)
    }

    @Test func devicesShowsTheFallbackLayoutAndReportedHardwareLatencyWithoutChangingTheSavedPair() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("absent interface", forKey: "playbackDevice")
        defaults.set(3, forKey: "playbackPair")
        defaults.set(true, forKey: "fallbackToSystemOutput")
        let output = OutputDevice(id: "speaker", device: 8, name: "Sample Output", channels: 2, rate: 48_000, buffer: 256, latency: 96)
        let panel = DeviceSettings(defaults: defaults, inventory: { ([output], 8) }).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(panel))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 640, height: 770))
        let view = try #require(window.contentView)
        func hasLatencyAndFallback() -> Bool {
            var queue: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            var latency = false, fallback = false
            while let element = queue.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
                let object = element as? NSObject
                let value = object?.responds(to: selector) == true ? object?.perform(selector)?.takeUnretainedValue() as? String : nil
                let text = [value, AUditControlString(element, "AXDescription"), AUditControlString(element, "AXTitle")]
                    .compactMap { $0 }.joined(separator: " ")
                latency = latency || text.contains("96 frames")
                fallback = fallback || text.contains("until the chosen device reconnects")
                queue.append(contentsOf: AUditControlChildren(element).map { $0 as AnyObject })
            }
            return latency && fallback
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while !hasLatencyAndFallback() && ContinuousClock.now < deadline {
            await Task.yield()
            view.layoutSubtreeIfNeeded()
        }
        #expect(hasLatencyAndFallback())
        window.setContentSize(.init(width: 640, height: 1120))
        try captureQualityWindow(window, name: "settings-devices", appearance: .aqua)
        window.setContentSize(.init(width: 490, height: 540))
        try captureQualityWindow(window, name: "settings-devices-dark", appearance: .darkAqua)
        #expect(defaults.integer(forKey: "playbackPair") == 3 && defaults.string(forKey: "playbackDevice") == "absent interface")
        if let path = ProcessInfo.processInfo.environment["AUDIT_RECORDING_PREVIEWS"] {
            for (name, width, appearance) in [("compact", 520, NSAppearance.Name.darkAqua), ("standard", 690, .aqua)] {
                window.setContentSize(.init(width: width, height: 760))
                window.appearance = NSAppearance(named: appearance)
                view.layoutSubtreeIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(filePath: path).appending(path: "devices-with-status-" + name + ".png"))
            }
        }
    }

    @Test(arguments: [true, false])
    func aMissingInputSurvivesInPreferencesAndPreventsAutomaticCapture(preserveUnavailable: Bool) async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let missing = RecordingRoute(source: .device("unavailable interface"), firstChannel: 2, channels: 2)
        var route: RecordingRoute? = missing
        let (messages, update) = AsyncStream<String>.makeStream()
        defer { update.finish() }
        let fields = RecordingRouteFields(route: Binding(get: { route }, set: { route = $0 }),
            error: Binding(get: { nil }, set: { if let message = $0 { update.yield(message) } }),
            chooseAutomatically: true, preserveUnavailable: preserveUnavailable,
            loadSources: { ([InputChoice(id: .system, name: "Mac audio", channels: 2)], nil) })
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(fields))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        var stream = messages.makeAsyncIterator()
        #expect(await stream.next()?.contains("saved input is unavailable") == true)
        #expect(route == (preserveUnavailable ? missing : nil))
    }

    private actor SilentInput: DictationCapture {
        private(set) var started = false
        private(set) var cueFrames: Int?
        private(set) var released = false
        let waitAtPunch: (@Sendable () async -> Void)?
        init(waitAtPunch: (@Sendable () async -> Void)? = nil) { self.waitAtPunch = waitAtPunch }
        func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                            leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) async throws {
            started = true
            cueFrames = cue?.frameCount
            await waitAtPunch?()
            try Task.checkCancellation()
        }
        func setPaused(_ paused: Bool) {}
        func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool) { (0, 0, false) }
        func finish() throws -> CaptureResult { throw AudioEditError.invalidRange }
        func discardActiveResources() { released = true }
    }

    @Test func stoppingAnArmedDictationDuringItsCueReleasesTheInputWithoutApplyingAudio() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1, forKey: "recordCountIn")
        defaults.set(120, forKey: "recordTempo")
        let (entered, armed) = AsyncStream<Void>.makeStream()
        // Pause the input fixture at arming so the test can stop capture during the cue. Explicit stream
        // signals order this transition without depending on the count-in duration.
        let (waiting, release) = AsyncStream<Void>.makeStream()
        let input = SilentInput {
            armed.yield()
            for await _ in waiting { break }
        }
        let dictation = WaveDictation(input: input)
        dictation.route = .init(source: .system, firstChannel: 0, channels: 1)
        let clip = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "Armed dictation", dictation: dictation, defaults: defaults)
        defer { editor.close(); armed.finish(); release.finish() }
        editor.perform(.recordDictation)
        for await _ in entered { break }
        #expect(dictation.phase == .starting && editor.canPerform(.stopRecording))
        #expect(await input.cueFrames == 24_000)
        editor.perform(.stopRecording)
        #expect(await dictation.operation?.value == true)
        #expect(await input.released)
        #expect(!dictation.active && editor.clip.interleaved(0..<1) == [0.25])
    }

    @Test func cancellingWhileBuildingTheDictationCueLeavesTheDocumentAndInputUntouched() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = SilentInput()
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (hold, release) = AsyncStream<Void>.makeStream()
        let dictation = WaveDictation(input: input, prepareLead: { _, _ in
            signal.yield()
            for await _ in hold { break }
            return nil
        })
        let clip = try AudioClip(samples: [[0.5, -0.5]], sampleRate: 48000)
        let editor = EditorSession(clip: clip, displayName: "Stop before capture", dictation: dictation, defaults: defaults)
        defer { editor.close(); release.finish(); signal.finish() }
        dictation.route = .init(source: .system, firstChannel: 0, channels: 1)
        editor.perform(.recordDictation)
        for await _ in entered { break }
        #expect(editor.canPerform(.stopRecording))
        editor.perform(.stopRecording)
        #expect(await dictation.operation?.value == true)
        #expect(!dictation.active && editor.clip.interleaved(0..<2) == [0.5, -0.5])
        #expect(await !input.started)
    }

    @Test func projectCloseCancelsTheLeadInBeforeCaptureStarts() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (hold, release) = AsyncStream<Void>.makeStream()
        let session = TimelineSession(defaults: defaults, prepareLead: { _, _ in
            signal.yield()
            for await _ in hold { break }
            // The fixture always terminates before the hardware boundary.
            guard Task.isCancelled else { throw AudioEditError.invalidRange }
            throw CancellationError()
        })
        defer { session.close(); release.finish(); signal.finish() }
        let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        session.load(.init(tracks: [.init(name: "Speech", armed: true, input: route)]))
        session.startRecording()
        for await _ in entered { break }
        #expect(session.canPerform(.stop) && session.canPerform(.stopRecording))
        let finish = try #require(session.finishCaptureForClose())
        #expect(await finish.value)
        #expect(!session.captureStarting && !session.recording && !session.busy && session.errorMessage == nil)
    }

    @Test func cancellingTheRecordingSheetDuringCountInDismissesItWithoutATake() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var dismissed = 0
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (hold, release) = AsyncStream<Void>.makeStream()
        let model = WaveRecorderModel(sampleRate: 48000, maximumDuration: nil, defaults: defaults, prepareLead: { _, _ in
            signal.yield()
            for await _ in hold { break }
            guard Task.isCancelled else { throw AudioEditError.invalidRange }
            throw CancellationError()
        }, finish: { take in
            #expect(take == nil)
            dismissed += 1
        })
        defer { model.releaseResources(); release.finish(); signal.finish() }
        let start = Task { await model.start(route: .init(source: .system, firstChannel: 0, channels: 2)) }
        for await _ in entered { break }
        #expect(model.canCancel && model.starting)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(WaveRecorder(model: model)))
        window.title = "Record Audio"
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (name, width, appearance) in [("compact", 420, NSAppearance.Name.darkAqua), ("standard", 550, .aqua)] {
            window.setContentSize(.init(width: width, height: 330))
            window.appearance = NSAppearance(named: appearance)
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            if let path = ProcessInfo.processInfo.environment["AUDIT_RECORDING_PREVIEWS"] {
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let image = try #require(bitmap.representation(using: .png, properties: [:]))
                try image.write(to: URL(filePath: path).appending(path: "recording-" + name + ".png"))
            }
        }
        let cancel = try #require(InterfaceShortcuts().controls(in: window).first {
            $0.target.title.contains("Cancel") && $0.target.title.hasSuffix("Activate")
        })
        #expect(cancel.perform())
        await start.value
        #expect(dismissed == 1 && !model.active && model.error == nil)
    }

    @Test func pastedExtraTracksUseTheConfiguredInputWithoutChangingTheDestination() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let route = RecordingRoute(source: .device("new input"), firstChannel: 2, channels: 1)
        let previous = RecordingRoute(source: .device("existing input"), firstChannel: 0, channels: 1)
        defaults.set(try JSONEncoder().encode(route), forKey: "recordingInput")
        defaults.set(true, forKey: "monitorNewTracks")
        let session = TimelineSession(defaults: defaults)
        defer { session.close() }
        let track = TimelineTrack(name: "Existing", input: previous)
        session.load(.init(tracks: [track]))
        let saved = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: saved) }
        let clip = try AudioClip(samples: [[0.5]], sampleRate: session.rate)
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Voice", start: 0, source: 0..<1)
        AudioClipboard.shared.replace(with: nil, timeline: .init(tracks: [[region], [region]], media: [id: clip], frames: 1, rate: session.rate))
        session.perform(.paste)
        let tracks = session.project.tracks
        try #require(tracks.count == 2)
        #expect(tracks[0].input == previous && !tracks[0].monitorsInput)
        #expect(tracks[1].input == route && tracks[1].monitorsInput && !tracks[1].armed)
    }
}

extension RecordingStartupPreferenceTests {
    @Test func changingMacOutputsRequiresFreshLiveMonitorConfirmation() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let speakers = OutputDevice(id: "speakers", device: 1, name: "Speakers", channels: 2, rate: 48_000, buffer: 128, latency: 96)
        let phones = OutputDevice(id: "phones", device: 2, name: "Headphones", channels: 2, rate: 48_000, buffer: 256, latency: 128)
        defaults.set(true, forKey: "fallbackToSystemOutput")
        defaults.set("phones", forKey: "monitorDevice")
        let bindings = EquipmentRole.Bindings(verifiedMonitor: .init(uid: "phones", first: 0))
        defaults.set(try JSONEncoder().encode(bindings), forKey: EquipmentRole.localKey)
        let live = try OutputRouting.liveRoute(defaults: defaults, devices: [speakers, phones], system: 1)
        #expect(live.device == phones.device)
        #expect(throws: TimelineFailure.self) { try OutputRouting.liveRoute(defaults: defaults, devices: [speakers], system: 1) }
        defaults.removeObject(forKey: "monitorDevice")
        #expect(throws: TimelineFailure.self) { try OutputRouting.liveRoute(defaults: defaults, devices: [speakers, phones], system: 1) }
        #expect(try OutputRouting.liveRoute(defaults: defaults, devices: [speakers, phones], system: 2).device == 2)
    }

    @Test func projectRolesResolveIndependentlyOnEachMacAndNeverSubstituteMic() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: defaults, suite: suite)
        let role = EquipmentRole(id: UUID(), name: "Guest", kind: .input, channels: 2)
        let output = EquipmentRole(id: UUID(), name: "Studio", kind: .playback, channels: 2)
        project.defaults.set(try JSONEncoder().encode([role, output]), forKey: EquipmentRole.libraryKey)
        project.defaults.set(output.id.uuidString, forKey: "playbackRole")
        let route = RecordingRoute(source: .role(role.id), firstChannel: 1, channels: 1)
        let binding = EquipmentRole.Bindings(routes: [role.id: .init(uid: "studio-A", first: 2), output.id: .init(uid: "studio-A", first: 4)])
        defaults.set(try JSONEncoder().encode(binding), forKey: EquipmentRole.localKey)
        #expect(try EquipmentRole.resolved(route, defaults: project.defaults) == RecordingRoute(source: .device("studio-A"), firstChannel: 3, channels: 1))
        #expect(OutputRouting.Request(defaults: project.defaults).pair == 5)
        let otherName = UUID().uuidString
        let other = try #require(UserDefaults(suiteName: otherName))
        defer { other.removePersistentDomain(forName: otherName) }
        other.set(project.defaults.data(forKey: EquipmentRole.libraryKey), forKey: EquipmentRole.libraryKey)
        #expect(throws: TimelineFailure.self) { try EquipmentRole.resolved(route, defaults: other) }
        let replacement = EquipmentRole.Bindings(routes: [role.id: .init(uid: "studio-B", first: 0)])
        other.set(try JSONEncoder().encode(replacement), forKey: EquipmentRole.localKey)
        #expect(try EquipmentRole.resolved(route, defaults: other).source == .device("studio-B"))
        #expect(try EquipmentRole.resolved(route, defaults: project.defaults).source == .device("studio-A"))
        let track = ArmedInput(track: UUID(), route: route, name: "Guest")
        let choice = InputChoice(id: .device("studio-A"), name: "Interface", channels: 2)
        #expect(throws: TimelineFailure.self) {
            try EquipmentRole.inputs([track], defaults: project.defaults, available: [choice], maySkip: true)
        }
        let host = ArmedInput(track: UUID(), route: .init(source: choice.id, firstChannel: 0, channels: 1))
        let resolved = try EquipmentRole.inputs([track, host], defaults: project.defaults, available: [choice], maySkip: true)
        #expect(resolved.connected.map(\.track) == [host.track] && resolved.omitted == ["Guest"])
    }

    @Test func openingProjectRetainsRouteButNeverArmsInput() {
        var track = TimelineTrack(name: "Guest")
        track.input = RecordingRoute(source: .role(UUID()), firstChannel: 0, channels: 1)
        track.armed = true
        let reopened = TimelineProject(tracks: [track]).disarmingInputs()
        #expect(!reopened.tracks[0].armed && reopened.tracks[0].input == track.input)
    }
}

extension RecordingStartupPreferenceTests {
    @Test(arguments: [44_100, 48_000, 96_000])
    func loopbackSeparatesRoundTripCorrectionFromCaptureOrigin(rate: Int) throws {
        let origin = -130, offset = 45
        let pulse = LoopbackCalibration.burst().map { -$0 * 0.4 }
        var input = [Float](repeating: 0, count: rate * 2)
        for target in LoopbackCalibration.starts(rate) {
            let index = target - origin + offset
            input.replaceSubrange(index..<(index + pulse.count), with: pulse)
        }
        #expect(try LoopbackCalibration.offset(input, rate: rate, origin: origin) == offset)
        input = [Float](repeating: 0, count: rate * 2)
        #expect(throws: TimelineFailure.self) { try LoopbackCalibration.offset(input, rate: rate, origin: origin) }
    }

    @Test func localTimingCorrectionRequiresSameRateChannelAndBuffer() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let route = RecordingRoute(source: .device("A"), firstChannel: 0, channels: 1)
        let input = InputChoice(id: route.source, name: "Studio", channels: 2, rate: 48_000, buffer: 128)
        let device = OutputDevice(id: "B", device: 2, name: "Test", channels: 2, rate: 48_000, buffer: 128, latency: 22)
        func path() -> InputCalibration.Path? {
            InputCalibration.path(route, rate: 48_000, defaults: defaults, inputs: [input], outputs: [device], system: 2)
        }
        let active = try #require(path())
        try InputCalibration(path: active, frames: 44, date: .distantPast, measured: true).save(to: defaults)
        defaults.set(-9, forKey: InputCalibration.offsetKey)
        func correction(_ hz: Double) -> InputCalibration.Result {
            InputCalibration.correction(for: route, rate: hz, path: path(), defaults: defaults, inProject: true)
        }
        #expect(correction(48_000).total == 35)
        #expect(correction(44_100).total == -9)
        defaults.set(256, forKey: "outputBufferFrames")
        #expect(correction(48_000).total == -9)
    }
}

extension RecordingStartupPreferenceTests {
    @Test func recordingAndStorageSettingsOffscreen() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("{track}-{date}-{counter}", forKey: "takePattern")
        defaults.set(TakeFilePolicy.Rule.seconds.rawValue, forKey: "takeSplitRule")
        let report = LocalStorageReport(groups: [
            .init(id: "Waveform cache", location: "Memory", retention: "32 MiB limit", bytes: 8_000_000, oldest: .now),
            .init(id: "Waveform sessions", location: "Waveform Sessions", retention: "30 days", bytes: 18_462_880, oldest: .now),
            .init(id: "Protected sessions and rack originals", location: "Waveform Racks", retention: "Protected", bytes: 5_750_000, oldest: .now),
            .init(id: "Recorded audio", location: "Recorded Takes", retention: "Verified backups · Indefinitely", bytes: 19_602_000, oldest: .now),
            .init(id: "Interrupted takes", location: "Recorded Takes", retention: "Protected", bytes: 1_204_000, oldest: .now),
            .init(id: "Recording history", location: "Recorded Takes", retention: "Events · 90 days", bytes: 19_752, oldest: .now),
            .init(id: "Captions and sound analysis in history", location: "Recorded Takes", retention: "30 days", bytes: 10_560, oldest: .now)
        ])
        func inspect(_ view: some View, _ name: String, height: Int) throws {
            let panel = NSWindow(contentViewController: ShortcutSurface.hosting(view.defaultAppStorage(defaults)))
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.setContentSize(.init(width: 640, height: height))
            try captureQualityWindow(panel, name: name, appearance: .aqua)
            panel.setContentSize(.init(width: 490, height: 530))
            try captureQualityWindow(panel, name: name + "-dark", appearance: .darkAqua)
        }
        try inspect(RecordingSettings(defaults: defaults), "settings-recording", height: 1470)
        try inspect(StorageSettings(defaults: defaults), "settings-storage", height: 1080)
        try inspect(StorageReportView(defaults: defaults, preview: report), "local-storage", height: 720)
    }
}

extension RecordingStartupPreferenceTests {
    @Test func waveformPreflightUsesTheSavedInputWithoutOpeningIt() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        defaults.set(try JSONEncoder().encode(route), forKey: "recordingInput")
        let inventory = RecordingPathInventory(inputs: [.init(id: .system, name: "Mac audio", channels: 2, rate: 48_000)],
                                               outputs: [], system: 0, destination: URL(filePath: "/Recorded Takes"),
                                               bytes: 4_608_000_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let model = WaveRecorderModel(sampleRate: 48_000, maximumDuration: nil, defaults: defaults, speech: speech) { _ in }
        var loaded = false
        let view = WaveRecorder(model: model, inventory: inventory, didLoad: { loaded = true })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 450, height: 254))
        let deadline = ContinuousClock.now + .seconds(4)
        while !loaded {
            try #require(ContinuousClock.now < deadline)
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(!model.active && !model.busy)
        try captureQualityWindow(window, name: "record-audio", appearance: .aqua)
        try captureQualityWindow(window, name: "record-audio-dark", appearance: .darkAqua)
    }
}
