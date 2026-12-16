import AppKit
import Observation

protocol QuickRecordingCapture: RecordingMeterCapture {
    func startQuick(_ preset: QuickRecordingPreset, plan: CapturePlan, captionLocale: Locale?, confidence: Double, warnings: RecordingWarningOptions) async throws -> String?
    func triggerQuick()
    func quickProgress() -> (seconds: Double, peak: Float, failed: Bool, reachedLimit: Bool)
    func liveInputWarnings() -> [String]
    func setPaused(_ paused: Bool)
    func markCaptionCue()
    func finishQuick(interrupted: Bool) async throws -> CaptureResult
    func discardActiveResources()
}

extension QuickRecordingCapture {
    func liveInputWarnings() -> [String] { [] }
}

extension RecordingSession: QuickRecordingCapture {
    func startQuick(_ preset: QuickRecordingPreset, plan: CapturePlan, captionLocale: Locale?, confidence: Double, warnings: RecordingWarningOptions) async throws -> String? {
        try await start([ArmedInput(track: UUID(), route: preset.route, name: preset.name)], projectRate: Double(preset.rate), at: 0,
                        maximumDuration: plan.duration, captionLocale: captionLocale, soundConfidence: confidence,
                        standalone: true, warningOptions: warnings, armedPlan: plan.trigger == .immediate ? nil : plan)
        return sourceSummary()
    }

    func quickProgress() -> (seconds: Double, peak: Float, failed: Bool, reachedLimit: Bool) {
        let state = progress()
        return (state.seconds, state.peak, state.failed, state.reachedLimit)
    }

    func finishQuick(interrupted: Bool) async throws -> CaptureResult { try await finish(interrupted: interrupted) }
}

@MainActor @Observable final class QuickRecorder {
    enum Phase: String {
        case scheduled = "Scheduled", armed = "Armed", waiting = "Waiting for level"
        case idle = "Ready", preparing = "Preparing", recording = "Recording", paused = "Paused", finishing = "Finishing"
    }

    let defaults: UserDefaults
    private(set) var phase = Phase.idle
    private(set) var preset: QuickRecordingPreset?
    private(set) var usingMacInput = false
    private(set) var source: String?
    private(set) var seconds = 0.0
    private(set) var peak: Float = 0
    var meters = RecordingMeters()
    private(set) var liveWarnings: [String] = []
    private(set) var recentWarningTake: RecoverableTake?
    private(set) var message: String?
    private(set) var error: String?
    private(set) var openingLatest = false
    var active: Bool { phase != .idle }
    var canPause: Bool { phase == .recording || phase == .paused }
    var waiting: Bool { phase == .armed || phase == .waiting }
    var canStop: Bool { canPause || waiting || phase == .preparing || phase == .scheduled }
    private(set) var plan = CapturePlan()
    var duration: String { Duration.seconds(max(0, seconds)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1))) }

    @ObservationIgnored private let input: any QuickRecordingCapture
    @ObservationIgnored private let speech: EditorSpeech
    @ObservationIgnored private let open: @MainActor (AudioClip, String) throws -> Void
    @ObservationIgnored private let defaultInput: @Sendable () async throws -> InputChoice
    @ObservationIgnored private(set) var transition: Task<Bool, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var control: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, input: any QuickRecordingCapture = RecordingSession(),
         defaultInput: @escaping @Sendable () async throws -> InputChoice = CaptureHardware.defaultRecordingInput,
         speech: EditorSpeech? = nil,
         open: @escaping @MainActor (AudioClip, String) throws -> Void = {
             NSApp.activate()
             try ToolDocuments.open($0, name: $1)
         }) {
        self.defaults = defaults
        self.input = input
        self.defaultInput = defaultInput
        self.speech = speech ?? EditorSpeech(defaults: defaults)
        self.open = open
    }

    @discardableResult func start(_ preset: QuickRecordingPreset, plan: CapturePlan = CapturePlan()) -> Task<Bool, Never>? {
        prepare(preset, plan: plan)
    }

    /// Reserve the recorder synchronously, before querying Core Audio. A
    /// second command, Stop or Quit must see a pending start, just as for a
    /// stored preset. A damaged library must never redirect a saved take to
    /// another microphone.
    func startImmediate() -> Task<Bool, Never>? {
        guard !active, transition == nil else { return nil }
        if defaults.object(forKey: QuickRecordingPresets.libraryKey) != nil {
            guard let data = defaults.data(forKey: QuickRecordingPresets.libraryKey),
                  QuickRecordingPresets.valid(data) else {
                error = "The recording presets could not be read. Check Recording Presets before starting a take."
                return Task { false }
            }
        }
        return prepare(QuickRecordingPresets(in: defaults).defaultPreset, plan: CapturePlan())
    }

    private func prepare(_ preset: QuickRecordingPreset?, plan: CapturePlan) -> Task<Bool, Never>? {
        guard !active, transition == nil else { return nil }
        self.plan = plan
        phase = plan.start == nil ? .preparing : .scheduled
        usingMacInput = preset == nil
        self.preset = preset
        source = nil
        error = nil
        message = nil
        seconds = 0
        peak = 0
        meters = RecordingMeters()
        liveWarnings = []
        let preferences = SpeechAnalysisPreferences(defaults: defaults)
        let captionLocale = defaults.bool(forKey: SpeechAnalysisPreferences.Key.live) ? preferences.locale : nil
        let confidence = preferences.minimumConfidence
        let warnings = RecordingWarningOptions(defaults: defaults, use: .quick)
        let task = Task { [weak self, input] in
            guard let self else { return false }
            defer { transition = nil }
            do {
                try plan.validate()
                if let date = plan.start {
                    guard date > .now else { throw TimelineFailure.invalid("Choose a future start date and time.") }
                    speech.report(.transport, state: .stopped, text: "Scheduled for " + date.formatted())
                    // Recheck wall time after wake and clock changes. Cancellation
                    // here must leave the device and take directory untouched.
                    while date.timeIntervalSinceNow > 0 {
                        try await Task.sleep(for: .seconds(max(0, min(1, date.timeIntervalSinceNow))))
                    }
                }
                try Task.checkCancellation()
                phase = .preparing
                let selected: QuickRecordingPreset
                if let preset {
                    selected = preset
                } else {
                    selected = try await QuickRecordingPreset.immediate(input: defaultInput())
                    try Task.checkCancellation()
                    self.preset = selected
                }
                source = try await input.startQuick(selected, plan: plan, captionLocale: captionLocale, confidence: confidence, warnings: warnings)
                if Task.isCancelled {
                    // Stop may arrive after the device has already started writing. Flush that prefix.
                    let finalise = Task { try await input.finishQuick(interrupted: true) }
                    _ = try await finalise.value
                    phase = .idle
                    return true
                }
                phase = switch plan.trigger {
                case .level: .waiting
                case .manual: .armed
                case .immediate: .recording
                }
                speech.beginRecording()
                speech.report(.transport, state: .recording, text: waiting ? phase.rawValue : "Quick recording started")
                pollInput()
                return true
            } catch {
                if phase != .scheduled { await input.discardActiveResources() }
                if !(error is CancellationError) { self.error = OperationIssue(error, context: .recording).explanation }
                phase = .idle
                return error is CancellationError
            }
        }
        transition = task
        return task
    }

    private func pollInput() {
        poll = Task { [weak self, input] in
            while !Task.isCancelled {
                let progress = await input.quickProgress()
                let readings = await input.meterReadings()
                let warnings = await input.liveInputWarnings()
                guard let self, !Task.isCancelled, canPause || waiting else { return }
                if waiting && progress.seconds > 0 {
                    phase = .recording
                    speech.report(.transport, state: .recording, text: "Writing recording")
                }
                seconds = progress.seconds
                peak = progress.peak
                liveWarnings = warnings
                speech.inputWarnings(warnings)
                if let readings { meters.update(readings) }
                if phase == .recording { meters.announce(to: speech) }
                if progress.failed {
                    stop(openWhenFinished: false, warning: readings?.interruption ?? "The input stopped delivering audio. Review the recovered take.")
                    return
                }
                if progress.reachedLimit {
                    stop()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    @discardableResult func writeNow() -> Task<Void, Never>? {
        guard waiting else { return nil }
        let task = Task { [input] in await input.triggerQuick() }
        control = task
        return task
    }

    @discardableResult func togglePause() -> Task<Void, Never>? {
        guard canPause else { return nil }
        let pause = phase == .recording
        phase = pause ? .paused : .recording
        let previous = control
        let task = Task { [input, speech] in
            await previous?.value
            // Pause updates begin on the main actor, then reach capture after preceding controls.
            // Announce the transition once the capture actor has applied it.
            await input.setPaused(pause)
            speech.report(.transport, state: pause ? .paused : .recording, text: pause ? "Recording paused" : "Recording resumed")
        }
        control = task
        return task
    }

    @discardableResult func markCue() -> Task<Void, Never>? {
        guard canPause else { return nil }
        let previous = control
        let task = Task { [input] in
            await previous?.value
            await input.markCaptionCue()
        }
        control = task
        return task
    }

    @discardableResult func stop(openWhenFinished: Bool = true, warning: String? = nil) -> Task<Bool, Never>? {
        if phase == .preparing || phase == .scheduled {
            transition?.cancel()
            return transition
        }
        if phase == .finishing { return transition }
        let wasWaiting = waiting
        guard canPause || wasWaiting else { return nil }
        if let warning { speech.recordingFault(warning) }
        phase = .finishing
        poll?.cancel()
        poll = nil
        // Await any queued pause or marker command before closing the take. This keeps the final
        // history and recording state in command order.
        let pending = control
        control = nil
        let title = preset?.name ?? "Quick Recording"
        let task = Task { [weak self, input] in
            guard let self else { return false }
            defer { phase = .idle; transition = nil }
            await pending?.value
            do {
                let result = try await input.finishQuick(interrupted: warning != nil)
                if result.history?.entries.contains(where: { $0.kind == .warning }) == true {
                    recentWarningTake = result.history?.take ?? RecoverableTake(id: result.recoveryFolder, date: .now, seconds: seconds, bytes: 0,
                                                        finished: warning == nil, hasHistory: true)
                } else { recentWarningTake = nil }
                speech.report(.transport, state: .stopped, text: "Quick recording stopped")
                message = [warning, result.warning].compactMap { $0 }.joined(separator: " ")
                if wasWaiting && result.takes.isEmpty { return true }
                if openWhenFinished {
                    guard let first = result.takes.first else { throw TimelineFailure.invalid("The take contains no audio.") }
                    try open(Self.addingCues(from: result.history, to: first.audio), title)
                }
                return true
            } catch {
                self.error = OperationIssue(error, context: .recording).explanation
                return false
            }
        }
        transition = task
        return task
    }

    @discardableResult func openLatest() -> Task<Void, Never>? {
        guard !openingLatest else { return nil }
        openingLatest = true
        error = nil
        let bookmark = defaults.data(forKey: "takesFolder")
        return Task { [weak self] in
            guard let self else { return }
            defer { openingLatest = false }
            do {
                let found = try await TakeRecovery.latestFinished(bookmark: bookmark)
                guard let found else { throw TimelineFailure.invalid("There are no completed recorded takes in the recording folder.") }
                let restored = try await RestorableTake.read(found)
                let audio: AudioClip
                if let input = restored.inputs.first, restored.inputs.count == 1 { audio = try await restored.audition(input) }
                else { audio = restored.clip }
                let history = found.hasHistory ? try? await RecordingHistory.read(found) : nil
                let name = restored.inputs.count == 1 ? restored.inputs.first?.source.name : nil
                try open(Self.addingCues(from: history, to: audio), name ?? found.id.lastPathComponent)
            } catch { self.error = OperationIssue(error, context: .recording).explanation }
        }
    }

    private static func addingCues(from history: RecordingHistory?, to clip: AudioClip) -> AudioClip {
        guard let history, history.sampleRate > 0 else { return clip }
        var output = clip
        var seen = Set(clip.cuePoints.map(\.frame))
        for entry in history.entries where entry.kind == .cue && entry.text == "User cue" {
            guard let frame = Int(exactly: (Double(entry.range.lowerBound) * clip.sampleRate / history.sampleRate).rounded()),
                  (0..<clip.frameCount).contains(frame), seen.insert(frame).inserted else { continue }
            output.cuePoints.append(.init(frame: frame, name: "Recording marker"))
        }
        output.cuePoints.sort { $0.frame < $1.frame }
        return output
    }
}
