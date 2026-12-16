import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct QuickRecordingTests {
    private let source = InputChoice(id: .device("Test interface"), name: "Test interface", channels: 4)

    private var inventory: RecordingPathInventory {
        .init(inputs: [.init(id: source.id, name: source.name, channels: 4, rate: 48_000, buffer: 128, latency: 21)],
              outputs: [], system: 0, destination: URL(filePath: "/Recorded Takes"), bytes: 9_216_000_000)
    }

    private func preset(name: String = "Interview", channel: Int = 0) -> QuickRecordingPreset {
        .init(name: name, route: .init(source: source.id, firstChannel: channel, channels: 2), rate: 48_000)
    }

    @Test func presetCreationEditingAndDeletionPersistWithStableIDs() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var library = QuickRecordingPresets(in: defaults)
        let first = preset(name: "  Interview  ", channel: 2)
        let second = preset(name: "Studio")
        try library.save(first, editing: false, in: defaults)
        try library.save(second, editing: false, in: defaults)
        #expect(QuickRecordingPresets(in: defaults).defaultPreset?.name == "Interview")
        #expect(throws: TimelineFailure.self) { try library.save(preset(name: "studio"), editing: false, in: defaults) }

        // Edit the persisted default preset to check that renaming it and changing its route and
        // rate preserve its ID and selection.
        var changed = try #require(library.defaultPreset)
        changed.name = "Field recorder"
        changed.route.firstChannel = 1
        changed.rate = 44_100
        try library.save(changed, editing: true, in: defaults)
        #expect(changed.id == first.id)
        #expect(QuickRecordingPresets(in: defaults).defaultPreset == changed)

        library.select(second.id, in: defaults)
        library.delete(second.id, in: defaults)
        #expect(QuickRecordingPresets(in: defaults).defaultPreset == changed)
        library.delete(first.id, in: defaults)
        #expect(QuickRecordingPresets(in: defaults).entries.isEmpty)
        #expect(throws: TimelineFailure.self) { try library.save(changed, editing: true, in: defaults) }
    }

    @Test func menuTargetsQuickTakeAndFinalizesOnlyOnce() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        var opened: AudioClip?
        let recorder = QuickRecorder(defaults: defaults, input: capture, speech: silentSpeech(defaults)) { clip, _ in opened = clip }
        let controller = RecordingMenuController(defaults: defaults, recorder: recorder, documents: { [] })
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        #expect(menu.item(withTitle: "Quick Record")?.isEnabled == true)
        #expect(controller.dockMenu().item(withTitle: "Open Latest Take")?.isEnabled == true)

        let configured = preset(channel: 2)
        let start = try #require(recorder.start(configured))
        #expect(await start.value)
        #expect(await capture.preset == configured)
        controller.menuNeedsUpdate(menu)
        #expect(menu.item(withTitle: "Interview") != nil)
        #expect(menu.item(withTitle: "Test interface, channels 3–4") != nil)
        #expect(menu.item(withTitle: "Open Recording") != nil)
        #expect(controller.dockMenu().item(withTitle: "Quick Record")?.isEnabled == false)
        let pause = try #require(menu.item(withTitle: "Pause Recording"))
        #expect(NSApp.sendAction(try #require(pause.action), to: pause.target, from: pause))
        #expect(recorder.phase == .paused)
        controller.menuNeedsUpdate(menu)
        let cue = try #require(menu.item(withTitle: "Set Recording Marker"))
        #expect(NSApp.sendAction(try #require(cue.action), to: cue.target, from: cue))

        let stop = try #require(recorder.stop())
        let quit = try #require(controller.finishForQuit())
        #expect(await stop.value)
        #expect(await quit.value)
        #expect(await capture.finishes == 1)
        #expect(await capture.paused)
        #expect(await capture.cues == 1)
        #expect(opened?.frameCount == 5)
        #expect(opened?.cuePoints.map(\.frame) == [2])
        #expect(recorder.phase == .idle)
    }

    @Test func quitWaitsForStandaloneCaptureWithoutOpeningAWindow() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        let recorder = QuickRecorder(defaults: defaults, input: capture, speech: silentSpeech(defaults)) { _, _ in
            // Fail if the completion callback opens a document while quitting. A standalone take can be finalized
            // and recovered without changing the window set.
            Issue.record("Quit tried to open a new window for an independently recoverable take.")
        }
        let start = try #require(recorder.start(preset()))
        #expect(await start.value)
        let review = RecordingQuitReview()
        var continued = false
        let quit = try #require(review.request(documents: { [] }, standalone: { recorder.stop(openWhenFinished: false) }) { continued = true })
        #expect(!continued)
        await quit.value
        #expect(continued)
        #expect(await capture.finishes == 1)
        #expect(recorder.phase == .idle)
    }

    @Test func openLatestFindsCompletedAudioAfterAnInterruptionAndUsesItsSavedRoute() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let directory = URL.temporaryDirectory.appending(path: domain, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        defaults.set(try WorkingFolders.bookmark(for: directory), forKey: "takesFolder")
        let root = try WorkingFolders.takes(in: defaults)
        let arm = ArmedInput(track: UUID(), route: preset(channel: 1).route, name: "Interview")
        let manifest = RecordingSession.TakeManifest(sampleRate: 48_000, routes: [arm], offsets: [1], startFrame: 0)
        let raw = try AudioClip(samples: [[0, 0, 0], [0.25, 0.5, 0.25], [-0.5, -0.25, -0.5]], sampleRate: 48_000)
        for (name, marker) in [("Interrupted", true), ("Still recording", false)] {
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try TimelinePCM.write(raw, to: folder.appending(path: "Take.caf"))
            try JSONEncoder().encode(manifest).write(to: folder.appending(path: "Routes.json"))
            if marker { try Data().write(to: folder.appending(path: "Interrupted")) }
        }
        var opened: (AudioClip, String)?
        let recorder = QuickRecorder(defaults: defaults, speech: silentSpeech(defaults)) { opened = ($0, $1) }
        await recorder.openLatest()?.value
        let found = try #require(opened)
        #expect(found.1 == "Interview")
        #expect(found.0.channelCount == 2)
        #expect(found.0.interleaved(0..<3) == [0.25, -0.5, 0.5, -0.25, 0.25, -0.5])
    }

    @Test func recordingPathChecksAllHardwareChannelsAndDisconnectedRoutes() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(921, forKey: "minimumRecordingSpaceMB")
        defaults.set("{track}-{counter}", forKey: "takePattern")
        let targets = [RecordingPathSummary.Target(name: "Interview", route: preset(channel: 2).route)]
        let details = RecordingPathSummary.inspect(targets, rate: 44_100, project: false,
                                                   standalone: false, defaults: defaults, inventory: inventory)
        #expect(details.duration == Double(9_216_000_000 - 921_000_000) / (4 * 4 * 48_000))
        #expect(details.lines.joined().contains("Interview-001/Take.caf"))
        #expect(details.headline.contains("Ch 3–4"))
        var disconnected = inventory
        disconnected.inputs = []
        #expect(RecordingPathSummary.inspect(targets, rate: 44_100, project: false, standalone: false,
                                             defaults: defaults, inventory: disconnected).problem != nil)
        // Exercise the actual popover content without starting a hardware check.
        var actions: [String] = []
        let view = RecordingPathDetails(path: details, hasInput: true, meters: nil, issue: nil,
                                        checkInput: { actions.append("check") },
                                        refresh: { actions.append("refresh") },
                                        done: { actions.append("done") })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.setContentSize(NSSize(width: 442, height: 302))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try captureQualityWindow(window, name: "recording-path-\(appearance.rawValue)", appearance: appearance)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        for name in ["check", "refresh", "done"] {
            let target = ShortcutTarget(kind: "control", context: "Recording Path", name: "recordPath." + name, action: "Activate")
            let action = try #require(controls.first { $0.target == target })
            #expect(action.perform())
        }
        #expect(actions == ["check", "refresh", "done"])
    }

    @Test func renderPresetEditorAndRecordingControlsOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let choice = source
        let draft = preset(channel: 2)
        let editor = QuickRecordingPresetEditor(preset: draft, defaults: defaults, loadSources: { ([choice], choice.id) })
        let recorder = QuickRecorder(defaults: defaults, input: QuickCaptureFixture(), speech: silentSpeech(defaults), open: { _, _ in })
        let initial = QuickRecordingView(recorder: recorder, record: {}, openLatest: {}, managePresets: {}, inventory: inventory)
        let firstRun = NSWindow(contentViewController: ShortcutSurface.hosting(initial))
        firstRun.isReleasedWhenClosed = false
        let root = try #require(firstRun.contentView)
        root.layoutSubtreeIfNeeded()
        firstRun.setContentSize(root.fittingSize)
        try captureQualityWindow(firstRun, name: "quick-recording-first", appearance: .aqua)
        try captureQualityWindow(firstRun, name: "quick-recording-first-dark", appearance: .darkAqua)
        firstRun.close()
        let start = try #require(recorder.start(draft))
        try #require(await start.value)
        let controls = QuickRecordingView(recorder: recorder, record: {}, openLatest: {}, managePresets: {}, inventory: inventory)
        let icon = try #require(RecordingMenuController.applicationIcon)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(editor))
        let status = NSWindow(contentViewController: ShortcutSurface.hosting(VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(nsImage: RecordingMenuController.statusImage(icon: icon, active: false))
                Image(nsImage: RecordingMenuController.statusImage(icon: icon, active: true))
            }.padding(.leading, 20)
            controls
        }.padding(.top, 12).background(Color(nsColor: .windowBackgroundColor))))
        defer { window.close(); status.close() }
        for window in [window, status] { window.isReleasedWhenClosed = false }
        let deadline = ContinuousClock.now + .seconds(2)
        while !InterfaceShortcuts().controls(in: window).contains(where: { $0.target.title.contains("First channel") }),
              ContinuousClock.now < deadline {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try captureQualityWindow(window, name: "recording-preset-\(appearance.rawValue)", appearance: appearance)
            try captureQualityWindow(status, name: "quick-recording-\(appearance.rawValue)", appearance: appearance)
        }
        _ = await recorder.stop(openWhenFinished: false)?.value
    }

    private func silentSpeech(_ defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }
}

private actor QuickCaptureFixture: QuickRecordingCapture {
    private let inputID = UUID()
    private(set) var preset: QuickRecordingPreset?
    private(set) var paused = false
    private(set) var cues = 0
    private(set) var finishes = 0
    private var waiting = false

    func startQuick(_ preset: QuickRecordingPreset, plan: CapturePlan, captionLocale: Locale?, confidence: Double, warnings: RecordingWarningOptions) async throws -> String? {
        self.preset = preset
        waiting = plan.trigger != .immediate
        return "Test interface, channels 3–4"
    }

    // Use the same synthetic signal for the live peak and the held
    // level. The capture hardware normally supplies both on each poll.
    func meterReadings() -> RecordingReadings? { RecordingReadings(values: [inputID: 0.2]) }

    func triggerQuick() { waiting = false }
    func quickProgress() -> (seconds: Double, peak: Float, failed: Bool, reachedLimit: Bool) { (waiting ? 0 : 1.5, 0.2, false, false) }
    func setPaused(_ paused: Bool) { self.paused = paused }
    func markCaptionCue() { cues += 1 }

    func finishQuick(interrupted: Bool) async throws -> CaptureResult {
        finishes += 1
        let audio = try AudioClip(samples: [[0, 0.25, 0.1, 0.2, 0], [0, 0.2, 0.2, 0.1, 0]], sampleRate: 48_000)
        let marked = RecordingHistory.Entry(kind: .cue, range: 2..<3, text: "User cue", source: "Test interface", channelRange: 0..<2)
        let history = RecordingHistory(sampleRate: 48_000, entries: cues == 0 ? [] : [marked])
        return CaptureResult(takes: [.init(track: UUID(), audio: audio, inserts: [])], warning: nil,
                             recoveryFolder: URL(filePath: "/tmp/Quick Recording Fixture"), origin: nil, masterInserts: [], history: history)
    }

    func discardActiveResources() {}
}

extension QuickRecordingTests {
    @Test func cancellingScheduledInputNeverOpensTheMicrophone() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        let recorder = QuickRecorder(defaults: defaults, input: capture, speech: silentSpeech(defaults), open: { _, _ in })
        let scheduled = try #require(recorder.start(preset(), plan: .init(start: .now.addingTimeInterval(3600))))
        #expect(recorder.phase == .scheduled)
        #expect(!recorder.canPause)
        let stop = try #require(recorder.stop())
        #expect(await stop.value)
        #expect(await scheduled.value)
        #expect(await capture.preset == nil)
        #expect(recorder.phase == .idle)
        #expect(await capture.finishes == 0)
    }

    @Test func armedWindowStartsWritingAndDoesNotChangeTheDefaultPreset() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        let recorder = QuickRecorder(defaults: defaults, input: capture, speech: silentSpeech(defaults), open: { _, _ in })
        var library = QuickRecordingPresets(in: defaults)
        let configured = preset()
        try library.save(configured, editing: false, in: defaults)
        let view = QuickRecordingView(recorder: recorder, record: {}, openLatest: {}, managePresets: {}, trigger: .level, inventory: inventory)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        window.title = "Quick Recording"
        defer { window.close() }
        func press(_ name: String) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let action = try #require(InterfaceShortcuts().controls(in: window).first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › quickRecording." + name + " — Activate") == true
            })
            try #require(action.enabled && action.perform())
        }
        await Task.yield()
        try press("limit")
        await Task.yield()
        // The offscreen window has no ordering pass. Resolve the fit after
        // each phase change before capturing the controls at their real size.
        let content = try #require(window.contentView)
        func fit() {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(content.fittingSize)
            content.layoutSubtreeIfNeeded()
        }
        fit()
        try captureQualityWindow(window, name: "armed-recording", appearance: .aqua)
        try captureQualityWindow(window, name: "armed-recording-dark", appearance: .darkAqua)
        try press("record")
        let start = try #require(recorder.transition)
        try #require(await start.value)
        try #require(recorder.phase == .waiting)
        #expect(recorder.plan.duration == 60)
        #expect(!recorder.canPause && recorder.canStop)
        // A single yield can draw an empty meter before the first poll.
        let firstReading = ContinuousClock.now + .seconds(3)
        while recorder.meters.hold == nil, ContinuousClock.now < firstReading { await Task.yield() }
        try #require(recorder.meters.hold == 0.2)
        fit()
        try captureQualityWindow(window, name: "recording-waiting", appearance: .aqua)
        try press("write")
        let deadline = ContinuousClock.now + .seconds(3)
        while recorder.phase != .recording, ContinuousClock.now < deadline { await Task.yield() }
        #expect(recorder.phase == .recording)
        let stop = try #require(recorder.stop())
        #expect(await stop.value)
        #expect(QuickRecordingPresets(in: defaults).defaultPreset == configured)
        await Task.yield()
        fit()
        try captureQualityWindow(window, name: "quick-recording-ready", appearance: .aqua)
    }
}

extension QuickRecordingTests {
    @Test func aSavedThresholdNeverDelaysAnImmediateQuickRecording() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var configured = preset()
        configured.suggestion = .init(trigger: .level, thresholdDB: -21, historySeconds: 5)
        var library = QuickRecordingPresets(in: defaults)
        try library.save(configured, editing: false, in: defaults)
        let restored = try #require(QuickRecordingPresets(in: defaults).defaultPreset)
        #expect(restored.suggestion?.plan == CapturePlan(trigger: .level, thresholdDB: -21, historySeconds: 5))
        let capture = QuickCaptureFixture()
        let recorder = QuickRecorder(defaults: defaults, input: capture, speech: silentSpeech(defaults), open: { _, _ in })
        let start = try #require(recorder.start(restored))
        #expect(await start.value)
        #expect(recorder.plan.trigger == .immediate && recorder.plan.start == nil && recorder.plan.duration == nil)
        #expect(recorder.phase == .recording)
        let stop = try #require(recorder.stop())
        #expect(await stop.value)
    }

    @Test func warningOverridesAndNewTrackChoicesLeaveDictationAlone() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let quick = RecordingWarningOptions.Use.quick
        defaults.set(false, forKey: RecordingWarningOptions.enabledKey)
        defaults.set(true, forKey: quick.key("separate"))
        defaults.set(true, forKey: quick.key(RecordingWarningOptions.enabledKey))
        #expect(!RecordingWarningOptions(defaults: defaults, use: .dictation).enabled)
        #expect(RecordingWarningOptions(defaults: defaults, use: .quick).enabled)
        let project = RecordingRoute(source: .role(UUID()), firstChannel: 0, channels: 1)
        defaults.set(true, forKey: "projectRecordingOwnInput")
        defaults.set(try JSONEncoder().encode(project), forKey: "projectRecordingInput")
        var track = TimelineTrack(name: "Host")
        RecordingPreferences.applyDefault(to: &track, defaults: defaults)
        #expect(track.input == project && !track.armed && !track.monitorsInput)
        #expect(RecordingPreferences.route(in: defaults) == nil)
        #expect(RecordingPreferences.route(dictation: true, in: defaults) == nil)
    }
}

extension QuickRecordingTests {
    /// Route the Dock item to a silent capture with a synthetic default
    /// device. A second start must be refused even during device lookup.
    @Test func firstQuickRecordCreatesANewSoundWithoutWritingAPreset() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        var take: AudioClip?
        let recorder = QuickRecorder(defaults: defaults, input: capture, defaultInput: {
            InputChoice(id: .device("USB"), name: "Interface", channels: 4, rate: 48_000)
        }, speech: silentSpeech(defaults)) { audio, _ in take = audio }
        let controller = RecordingMenuController(defaults: defaults, recorder: recorder, documents: { [] })
        let menu = controller.dockMenu()
        let item = try #require(menu.item(withTitle: EditorCommand.quickRecord.title))
        #expect(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
        #expect(recorder.phase == .preparing)
        #expect(!controller.perform(.quickRecord))
        let start = try #require(recorder.transition)
        #expect(await start.value)
        let actual = try #require(await capture.preset)
        #expect(actual.route == RecordingRoute(source: .device("USB"), firstChannel: 0, channels: 2))
        #expect(actual.rate == 48_000)
        #expect(recorder.phase == .recording)
        let stop = try #require(recorder.stop())
        #expect(await stop.value)
        #expect(take?.frameCount == 5)
        #expect(defaults.object(forKey: QuickRecordingPresets.libraryKey) == nil)
    }

    @Test func onlyAUsableDefaultDeviceCanSupplyAnImmediateTake() throws {
        let mono = InputChoice(id: .device("Mic"), name: "Mic", channels: 1, rate: 44_100)
        let automatic = try QuickRecordingPreset.immediate(input: mono)
        #expect(automatic.route.channels == 1)
        #expect(automatic.rate == 44_100)
        for invalid in [InputChoice(id: .system, name: "Mac audio", channels: 2, rate: 44_100),
                        InputChoice(id: mono.id, name: mono.name, channels: 0, rate: 44_100),
                        InputChoice(id: mono.id, name: mono.name, channels: 2, rate: .nan)] {
            #expect(throws: TimelineFailure.self) { try QuickRecordingPreset.immediate(input: invalid) }
        }
    }

    @Test(arguments: [false, true])
    func quickRecordNeverSubstitutesTheMacInputForASavedPreset(damaged: Bool) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let capture = QuickCaptureFixture()
        let recorder = QuickRecorder(defaults: defaults, input: capture, defaultInput: {
            Issue.record("Tried to replace a saved input.")
            throw CancellationError()
        }, speech: silentSpeech(defaults), open: { _, _ in })
        var library = QuickRecordingPresets(in: defaults)
        let saved = preset(channel: 2)
        try library.save(saved, editing: false, in: defaults)
        if damaged { defaults.set(Data([0]), forKey: QuickRecordingPresets.libraryKey) }
        let start = try #require(recorder.startImmediate())
        let started = await start.value
        if damaged {
            #expect(!started)
            #expect(await capture.preset == nil)
            #expect(recorder.error != nil)
            #expect(!recorder.active)
        } else {
            #expect(started)
            #expect(await capture.preset == saved)
            let stop = try #require(recorder.stop())
            #expect(await stop.value)
        }
    }
}

extension QuickRecordingTests {
    @Test func invalidLimitKeepsTheRecordingIdleAndTheFieldEditable() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let recorder = QuickRecorder(defaults: defaults, input: QuickCaptureFixture(), speech: silentSpeech(defaults))
        var library = QuickRecordingPresets(in: defaults)
        try library.save(preset(), editing: false, in: defaults)
        let view = QuickRecordingView(recorder: recorder, record: {}, openLatest: {}, managePresets: {}, inventory: inventory)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let router = InterfaceShortcuts()
        let host = try #require(window.contentView)
        func action(_ name: String, _ verb: String = "Activate") throws -> InterfaceShortcuts.Action {
            host.layoutSubtreeIfNeeded()
            return try #require(router.controls(in: window).first {
                $0.target.controlName == "quickRecording." + name && $0.target.controlAction == verb
            }, "\(name)")
        }
        host.layoutSubtreeIfNeeded()
        window.setContentSize(host.fittingSize)
        try captureQualityWindow(window, name: "quick-recording", appearance: .aqua)
        try captureQualityWindow(window, name: "quick-recording-dark", appearance: .darkAqua)
        let inactive = ["quickRecording.date", "quickRecording.duration", "quickRecording.level", "recordSetup.seconds"]
        #expect(!router.controls(in: window).contains { inactive.contains($0.target.controlName ?? "") && $0.enabled })
        #expect(try action("limit").perform())
        await ShortcutDisclosure.pending(in: window)?.value
        _ = try action("duration", "Focus").perform()
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("0", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        #expect(try !action("record").enabled)
        #expect(recorder.phase == .idle)
        #expect(field.string == "0")
        window.setContentSize(host.fittingSize)
        try captureQualityWindow(window, name: "quick-recording-limit", appearance: .aqua)
        try captureQualityWindow(window, name: "quick-recording-limit-dark", appearance: .darkAqua)
        field.insertText("1", replacementRange: NSRange(location: 0, length: 1))
        await Task.yield()
        #expect(try action("record").enabled)
        #expect(recorder.phase == .idle)
    }

    @Test func pathHasALabelWhileWaitingForTheFirstInputReading() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let path = RecordingPathView(targets: [], rate: 48_000, defaults: defaults, active: RecordingReadings())
        #expect(path.headline(RecordingPathSummary()) == "Recording path")
    }
}
