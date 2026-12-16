import AppKit
import SwiftUI
import Testing
@testable import AUdit

/// The same synthetic channel map feeds the visible controls and the final
/// hardware check. No test opens an audio device or posts system speech.
@MainActor struct RecordingReadinessTests {
    private let suite = UUID().uuidString
    private let defaults: UserDefaults
    private let host = TimelineTrack(name: "Host", armed: true,
                                     input: .init(source: .device("studio"), firstChannel: 0, channels: 1))
    private let guest = TimelineTrack(name: "Guest", armed: true, monitorsInput: true,
                                      input: .init(source: .device("studio"), firstChannel: 1, channels: 1))
    private var studio: InputChoice {
        .init(id: .device("studio"), name: "Studio interface", channels: 1, rate: 48_000)
    }
    private var inventory: RecordingPathInventory {
        .init(inputs: [studio], outputs: [], system: 0, destination: URL(filePath: "/Recorded Takes"), bytes: 4_608_000_000)
    }

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    private func project(_ tracks: [TimelineTrack], preview: Bool = false,
                         start: @escaping ProjectCaptureRequest.Start = { _, _ in throw CancellationError() },
                         finish: @escaping @Sendable (isolated RecordingSession) async throws -> CaptureResult = { _ in
                             throw CancellationError()
                         }) -> TimelineSession {
        let preferences = ProjectPreferences(application: defaults, suite: suite)
        let speech = EditorSpeech(defaults: preferences.defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, transport: SilentTimelinePlayback(), preferences: preferences,
                                      recordingInventory: preview ? inventory : nil, startCapture: start, finishCapture: finish)
        session.load(.init(sampleRate: 48_000, tracks: tracks))
        session.availableInputs = [studio]
        session.defaults.set(true, forKey: "recordAvailableInputs")
        return session
    }

    @Test func repeatedNamesAndDisconnectedChannelsAreListedInProjectOrder() throws {
        var missing = guest
        missing.id = UUID()
        missing.input = .init(source: .role(UUID()), firstChannel: 0, channels: 1)
        let session = project([guest, host, missing])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let plan = session.recordingPlan
        #expect(plan.skipsTracks)
        #expect(plan.connected == ["Host"])
        #expect(plan.unavailable == ["Track 1, Guest", "Track 3, Guest"])
        #expect(session.recordButtonTitle == "Record Available Tracks")
        #expect(session.recordButtonValue == plan.summary)
        #expect(session.recordingHelp(for: .recordTake)?.contains(plan.summary) == true)
        let armed = session.recordingInputs(session.project.tracks, monitoring: [])
        #expect(try plan.confirm(armed, defaults: session.defaults, available: [studio]).map(\.track) == [host.id])
        session.defaults.set(false, forKey: "recordAvailableInputs")
        #expect(!session.recordingPlan.canRecord && !session.canPerform(.recordTake))
        #expect(session.recordButtonTitle == "Record…")
        #expect(session.recordButtonHelp.contains("Track 3, Guest"))
        #expect(throws: ProjectRecordingPlan.ChangedInputs.self) {
            try plan.confirm(armed, defaults: session.defaults, available: [studio])
        }
    }

    @Test func invalidSavedOffsetsRemainSafeToInspectAndDisarm() throws {
        var track = guest
        track.input?.firstChannel = Int.max
        let session = project([track])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        #expect(!session.canCheckArmedInputs)
        #expect(TrackStatus(session).rows.first?.input == "Input unavailable")
        #expect(RecordingInputFields.summary(track.input, choices: [studio]) == "Unavailable channels")
        try #require(session.performTrackMenuCommand(.armTracks, trackID: track.id))
        #expect(session.project.tracks.first?.armed == false)
    }

    @Test func missingAssignmentsAndLocksCannotBeSkipped() {
        let locked = TimelineTrack(name: "Music", locked: true, armed: true, input: host.input)
        let session = project([host, .init(name: "Narrator", armed: true), locked])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        #expect(!session.canCheckArmedInputs && !session.canPerform(.recordTake))
        #expect(session.recordingPlan.unassigned == ["Narrator"])
        #expect(session.recordingPlan.locked == ["Music"])
        #expect(session.recordButtonValue.contains("Narrator") && session.recordButtonValue.contains("Music"))
        session.startRecording()
        #expect(session.captureTransition == nil && !session.busy)
    }

    @Test func changingTheHardwareBehindAnInputRoleRequiresReview() throws {
        let role = EquipmentRole(id: UUID(), name: "Voice", kind: .input, channels: 1)
        let track = TimelineTrack(name: "Host", armed: true, input: .init(source: .role(role.id), firstChannel: 0, channels: 1))
        let session = project([track])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.defaults.set(try JSONEncoder().encode([role]), forKey: EquipmentRole.libraryKey)
        let alternative = InputChoice(id: .device("other"), name: "Another input", channels: 1)
        session.availableInputs = [studio, alternative]
        func assign(_ device: String) throws {
            let map = EquipmentRole.Bindings(routes: [role.id: .init(uid: device, first: 0)])
            session.defaults.set(try JSONEncoder().encode(map), forKey: EquipmentRole.localKey)
        }
        try assign("studio")
        let plan = session.recordingPlan
        try #require(plan.canRecord)
        let armed = session.recordingInputs([track], monitoring: [])
        try assign("other")
        #expect(throws: ProjectRecordingPlan.ChangedInputs.self) {
            try plan.confirm(armed, defaults: session.defaults, available: session.availableInputs)
        }
        #expect(try session.recordingPlan.confirm(armed, defaults: session.defaults,
                                                   available: session.availableInputs).first?.route.source == alternative.id)
    }

    @Test func recordingPathRetainsSkippedTracksAlongsideOtherWarnings() throws {
        let second = InputChoice(id: .device("second"), name: "Second interface", channels: 2, rate: 44_100)
        let music = TimelineTrack(name: "Music", armed: true, input: .init(source: second.id, firstChannel: 0, channels: 2))
        let tracks = [guest, host, music]
        let session = project(tracks)
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.defaults.set("{track}-{counter}", forKey: "takePattern")
        session.defaults.set(0, forKey: "minimumRecordingSpaceMB")
        var devices = inventory
        devices.inputs.append(second)
        session.availableInputs = devices.inputs
        let plan = session.recordingPlan
        let targets = tracks.map { RecordingPathSummary.Target(name: $0.name, route: $0.input, monitor: $0.monitorsInput) }
        let report = RecordingPathSummary.inspect(targets, rate: 48_000, project: true, standalone: false,
                                                  defaults: session.defaults, inventory: devices, plan: plan)
        let warning = try #require(report.warning)
        #expect(report.omitted == ["Guest"] && warning.contains("different clocks"))
        let path = RecordingPathView(targets: targets, rate: 48_000, defaults: session.defaults,
                                     session: session, plan: plan, preview: devices)
        #expect(path.headline(report).contains("Guest") && path.headline(report).contains("different clocks"))
        #expect(report.lines.contains("Software monitoring off"))
        #expect(report.lines.joined().contains("Host + Music-001/Take.caf"))
        #expect(report.duration == 4_608_000_000 / (4.0 * 3 * 48_000))
    }

    @Test func anInputReturningDuringStartCannotAddAnUnreviewedTrack() async throws {
        var expanded = studio
        expanded.channels = 2
        let fresh = [expanded]
        let session = project([host, guest]) { _, request in
            let domain = try #require(request.domain)
            _ = try request.plan.confirm(request.inputs, defaults: domain.open(), available: fresh)
            Issue.record("A second input was added without being reviewed.")
        }
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let revision = session.inputRevision
        try #require(session.recordingPlan.skipsTracks && session.perform(.record))
        let starting = try #require(session.captureTransition)
        #expect(await !starting.value)
        #expect(session.errorMessage?.contains("Set Up Recording") == true)
        #expect(!session.recording && !session.busy && session.activeRecordingPlan == nil)
        #expect(session.project.tracks.allSatisfy { $0.armed && $0.regions.isEmpty })
        // A stale path refresh raced the capture scan. Its one-channel
        // result must not replace the new two-channel inventory.
        session.acceptPathInputs([studio], since: revision)
        #expect(session.recordingPlan.connected == ["Host", "Guest"])
    }

    @Test func returningInputChangesTheNextTakeButCannotJoinOneInProgress() {
        let session = project([host, guest])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.activeRecordingPlan = session.recordingPlan
        session.checkingInputs = true
        #expect(TrackStatus(session).rows[1].omission == "Will skip")
        var both = studio
        both.channels = 2
        session.availableInputs = [both]
        #expect(TrackStatus(session).rows[1].omission == nil)
        #expect(session.displayedRecordingPlan.summary == session.recordButtonValue)
        // Replay the same change after a take has started without Guest.
        session.checkingInputs = false
        session.recording = true
        #expect(TrackStatus(session).rows[1].omission == "Skipped in this take")
        session.recording = false
    }

    @Test func lossOfAnInputDuringCheckKeepsStopAvailableAndPreventsAnEmptyTake() throws {
        let session = project([host, guest])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.checkingInputs = true
        #expect(session.canPerform(.record))
        session.availableInputs = []
        #expect(!session.canPerform(.record) && !session.perform(.record))
        #expect(session.checkingInputs && session.canPerform(.stopRecording))
        #expect(session.recordButtonValue.contains("Guest") && session.recordButtonValue.contains("Host"))
        session.checkingInputs = false
    }

    @Test(arguments: [EditorCommand.stop, .stopRecording])
    func stopDuringTheTransitionFromCheckToTakeCancelsOnlyTheTake(_ command: EditorCommand) async throws {
        let session = project([host, guest]) { _, _ in Issue.record("Started despite Stop during input release.") }
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.checkingInputs = true
        try #require(session.perform(.record))
        let releasing = try #require(session.captureTransition)
        #expect(session.captureStarting && session.recordAfterCheck != nil)
        try #require(session.canPerform(command) && session.perform(command))
        #expect(await releasing.value)
        #expect(session.recordAfterCheck == nil && session.activeRecordingPlan == nil)
        #expect(!session.recording && !session.busy && !session.captureStarting && session.errorMessage == nil)
    }

    @Test func inputLossWhileClosingALineCheckCannotSilentlyChangeTheTake() async throws {
        let session = project([host, guest]) { _, _ in Issue.record("Capture started after losing a reviewed route.") }
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        var both = studio
        both.channels = 2
        session.availableInputs = [both]
        session.checkingInputs = true
        try #require(session.perform(.record))
        let stopping = try #require(session.captureTransition)
        session.availableInputs = [studio]
        #expect(await !stopping.value)
        #expect(session.errorMessage?.contains("inputs changed") == true)
        #expect(session.recordAfterCheck == nil && !session.recording && !session.busy)
        #expect(session.recordingPlan.skipsTracks)
    }

    @Test func partialTakeCapturesOnlyTheReviewedSamplesAndCanBeUndone() async throws {
        let source = studio
        let expected = host.id
        let session = project([guest, host], start: { _, request in
            let domain = try #require(request.domain)
            let actual = try request.plan.confirm(request.inputs, defaults: domain.open(), available: [source])
            #expect(actual.map(\.track) == [expected] && request.captionTrack == expected)
            #expect(request.inputs.allSatisfy { !$0.monitors })
        }, finish: { _ in
            let samples = try AudioClip(samples: [[0.25, -0.5, 0.125]], sampleRate: 48_000)
            return CaptureResult(takes: [.init(track: expected, audio: samples, inserts: [])], warning: nil,
                                 recoveryFolder: .temporaryDirectory, origin: 0, masterInserts: [])
        })
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let undo = UndoManager()
        session.undoManager = undo
        try #require(session.perform(.record))
        let start = try #require(session.captureTransition)
        try #require(await start.value)
        #expect(session.recordingSource == "Host" && session.recording)
        try #require(session.perform(.stopRecording))
        let finish = try #require(session.captureTransition)
        try #require(await finish.value)
        #expect(session.project.tracks[0].regions.isEmpty && session.project.tracks[0].armed)
        #expect(session.project.tracks[0].input == guest.input)
        let region = try #require(session.project.tracks[1].regions.first)
        #expect(session.project.assets[region.asset]?.interleaved(0..<3) == [0.25, -0.5, 0.125])
        #expect(session.selection == 0..<3 && session.position == 0)
        undo.undo()
        #expect(session.project.tracks.allSatisfy { $0.armed && $0.regions.isEmpty })
    }
}

extension RecordingReadinessTests {
    /// Read the same control values the native accessibility hierarchy
    /// exposes. Keep each element alive during traversal to avoid proxy reuse.
    private func value(_ identifier: String, in window: NSWindow) throws -> String {
        window.contentView?.layoutSubtreeIfNeeded()
        var visited: [ObjectIdentifier: AnyObject] = [:]
        func find(_ item: AnyObject) -> AnyObject? {
            let key = ObjectIdentifier(item)
            guard visited[key] == nil else { return nil }
            visited[key] = item
            if AUditControlString(item, "AXIdentifier") == identifier { return item }
            for child in AUditControlChildren(item) {
                if let match = find(child as AnyObject) { return match }
            }
            return nil
        }
        let item = try #require(find(window), "Missing \(identifier)")
        let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
        return (item as? NSObject).flatMap {
            $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? String : nil
        } ?? AUditControlString(item, "AXValue")
    }

    private func window(_ content: some View, session: TimelineSession, size: NSSize) -> NSWindow {
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(
            content.defaultAppStorage(session.defaults).transaction { $0.disablesAnimations = true }, sizing: []))
        panel.isReleasedWhenClosed = false
        panel.setContentSize(size)
        return panel
    }

    @Test func transportAndSetupReadTheSameTracksWithHelpTagsOff() async throws {
        let session = project([host, guest], preview: true)
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        session.defaults.set(false, forKey: HelpTags.preference)
        let summary = session.recordingPlan.summary
        let editor = window(TimelineView(session: session), session: session, size: .init(width: 420, height: 320))
        defer { editor.close() }
        await Task.yield()
        #expect(try value("Record Armed Tracks", in: editor) == summary)
        #expect(try value("recordPath.open", in: editor).contains(summary))
        try captureQualityWindow(editor, name: "project-recording-ready-compact", appearance: .darkAqua)
        editor.setContentSize(.init(width: 860, height: 510))
        try captureQualityWindow(editor, name: "project-recording-ready", appearance: .aqua)
        editor.setContentSize(.init(width: 1440, height: 900))
        try captureQualityWindow(editor, name: "project-recording-ready-large", appearance: .darkAqua)
        var cancelled = false
        let setup = ProjectRecordingView(session: session, selecting: guest.id) { cancelled = true }
        let sheet = window(setup, session: session, size: .init(width: 540, height: 420))
        defer { sheet.close() }
        await Task.yield()
        #expect(try value("recordSetup.start", in: sheet) == summary)
        #expect(try value("recordPath.open", in: sheet).contains(summary))
        try captureQualityWindow(sheet, name: "project-recording-skip", appearance: .aqua)
        sheet.setContentSize(.init(width: 444, height: 420))
        try captureQualityWindow(sheet, name: "project-recording-skip-minimum", appearance: .darkAqua)
        let router = InterfaceShortcuts()
        func control(_ name: String) throws -> InterfaceShortcuts.Action {
            sheet.contentView?.layoutSubtreeIfNeeded()
            return try #require(router.controls(in: sheet).first { $0.target.controlName == name }, "Missing \(name)")
        }
        try #require(try control("recordSetup.start").enabled && control("recordSetup.check").enabled)
        try #require(try control("recordSetup.arm").perform())
        await Task.yield()
        #expect(try value("recordSetup.start", in: sheet) == "Will record “Host”.")
        try #require(try control("Cancel").perform())
        #expect(cancelled && session.project.tracks[1].armed && session.recordingPlan.skipsTracks)
        #expect(!sheet.isVisible && !editor.isVisible)
    }

    @Test func narrowSetupKeepsTheCompleteSkippedListAvailableAndBlocksRecordingWhenRequired() async throws {
        let tracks = [host] + (1...9).map { number in
            TimelineTrack(name: "Remote microphone \(number)", armed: true, input: guest.input)
        }
        let session = project(tracks, preview: true)
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let sheet = window(ProjectRecordingView(session: session) {}, session: session, size: .init(width: 444, height: 420))
        defer { sheet.close() }
        await Task.yield()
        let longReading = try value("recordPath.open", in: sheet)
        #expect(session.recordingPlan.unavailable.count == 9)
        #expect(session.recordingPlan.unavailable.allSatisfy { longReading.contains($0) })
        try captureQualityWindow(sheet, name: "project-recording-many", appearance: .accessibilityHighContrastDarkAqua)
        session.defaults.set(false, forKey: "recordAvailableInputs")
        await Task.yield()
        #expect(try value("recordSetup.start", in: sheet) == session.recordingPlan.problem)
        let actions = InterfaceShortcuts().controls(in: sheet)
        for id in ["recordSetup.start", "recordSetup.check"] {
            let action = try #require(actions.first { $0.target.controlName == id })
            #expect(!action.enabled)
        }
        try captureQualityWindow(sheet, name: "project-recording-blocked", appearance: .aqua)
    }
}

extension RecordingReadinessTests {
    @Test func newTrackDefaultRetainsItsWholeChannelSpanInTheProject() throws {
        let session = project([])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let route = RecordingRoute(source: studio.id, firstChannel: 1, channels: 3)
        session.defaults.set(true, forKey: "projectRecordingOwnInput")
        session.defaults.set(try JSONEncoder().encode(route), forKey: "projectRecordingInput")
        let saved = try #require(session.project.preferences)
        let reopened = ProjectPreferences(application: defaults, suite: suite)
        reopened.load(saved)
        #expect(RecordingPreferences.newTrackInput(in: reopened.defaults) == route)
        #expect(RecordingPreferences.newTrackInput(in: defaults) == nil)
        #expect(!route.validConfiguration && route.validProjectConfiguration)
        #expect(!RecordingRoute(source: studio.id, firstChannel: Int.max, channels: 1).validProjectConfiguration)
        #expect(!RecordingRoute(source: studio.id, firstChannel: 1, channels: 256).validProjectConfiguration)
        #expect(RecordingRoute(source: studio.id, firstChannel: 0, channels: 256).validProjectConfiguration)
    }

    @Test(arguments: ["AUdit Settings", "Project Settings"])
    func multichannelDefaultsExposeTheFourProjectInputControls(in scope: String) async throws {
        let session = project([])
        defer { session.close(); defaults.removePersistentDomain(forName: suite) }
        let device = InputChoice(id: studio.id, name: "Studio interface", channels: 8, rate: 48_000)
        let selected = RecordingRoute(source: studio.id, firstChannel: 1, channels: 4)
        var route: RecordingRoute? = selected
        var error: String?
        let (events, signal) = AsyncStream<Void>.makeStream()
        defer { signal.finish() }
        let fields = RecordingRouteFields(route: Binding(get: { route }, set: { route = $0 }),
                                          error: Binding(get: { error }, set: { error = $0 }),
                                          chooseAutomatically: false, preserveUnavailable: true,
                                          allowsMultichannel: true, loadSources: { ([device], nil) },
                                          didLoad: { signal.yield() })
        let panel = window(fields.padding().shortcutScope(scope), session: session, size: .init(width: 320, height: 172))
        defer { panel.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        for await _ in events { break }
        await Task.yield()
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(error == nil && route == selected)
        let controls = InterfaceShortcuts().controls(in: panel)
        for field in ["source", "channels", "first", "count"] {
            let target = ShortcutTarget(kind: "control", context: scope, name: "recordSetup.project." + field, action: "Activate")
            #expect(RecordingShortcutCatalogue.targets.contains(target))
            #expect(InterfaceShortcuts.match([target], in: controls)?.enabled == true)
        }
        let appearance: NSAppearance.Name = scope == "Project Settings" ? .darkAqua : .aqua
        try captureQualityWindow(panel, name: "recording-default-\(appearance.rawValue)", appearance: appearance)
        #expect(!panel.isVisible)
    }

    @Test func readTrackAndStatusIdentifySkippedTracksWithoutChangingSelection() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ProjectPreferences(application: defaults, suite: suite)
        var announcements = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { message, _ in announcements.append(message) })
        let session = TimelineSession(speech: speech, transport: SilentTimelinePlayback(), preferences: preferences)
        defer { session.close() }
        session.load(.init(tracks: [host, guest]))
        session.availableInputs = [studio]
        session.defaults.set(true, forKey: "recordAvailableInputs")
        session.selectedTracks = [guest.id]
        try #require(session.perform(.readTrack))
        let reading = try #require(announcements.last)
        #expect(reading.contains("Guest") && reading.contains("will skip"))
        let status = TrackStatus(session)
        #expect(status.rows[1].state.contains("will skip"))
        #expect(status.armed.contains("Guest · Input unavailable · will skip"))
        #expect(session.selectedTracks == [guest.id] && session.project.tracks.allSatisfy(\.armed))
        let panel = window(TrackStatusView(session: session) { _ in }, session: session, size: .init(width: 350, height: 470))
        defer { panel.close() }
        try captureQualityWindow(panel, name: "recording-status", appearance: .aqua)
        panel.setContentSize(.init(width: 290, height: 245))
        try captureQualityWindow(panel, name: "recording-status-mini", appearance: .darkAqua)
        let strip = MixerStrip(session: session, row: status.rows[1], active: true, names: [:], height: 140,
                               browse: {}, details: .constant(true))
        let mixer = window(strip, session: session, size: .init(width: 170, height: 470))
        defer { mixer.close() }
        try captureQualityWindow(mixer, name: "recording-strip", appearance: .darkAqua)
    }
}
