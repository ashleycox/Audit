import AppKit
import Observation

protocol QuickRecordingCapture: Actor {
    func startQuick(_ preset: QuickRecordingPreset, captionLocale: Locale?, confidence: Double, warnings: RecordingWarningOptions) async throws -> String?
    func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool)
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
    func startQuick(_ preset: QuickRecordingPreset, captionLocale: Locale?, confidence: Double, warnings: RecordingWarningOptions) async throws -> String? {
        try await start([ArmedInput(track: UUID(), route: preset.route, name: preset.name)], projectRate: Double(preset.rate), at: 0,
                        captionLocale: captionLocale, soundConfidence: confidence, standalone: true, warningOptions: warnings)
        return sourceSummary()
    }

    func finishQuick(interrupted: Bool) async throws -> CaptureResult { try await finish(interrupted: interrupted) }
}

@MainActor @Observable final class QuickRecorder {
    enum Phase: String {
        case idle = "Ready", preparing = "Preparing", recording = "Recording", paused = "Paused", finishing = "Finishing"
    }

    let defaults: UserDefaults
    private(set) var phase = Phase.idle
    private(set) var preset: QuickRecordingPreset?
    private(set) var source: String?
    private(set) var seconds = 0.0
    private(set) var peak: Float = 0
    private(set) var liveWarnings: [String] = []
    private(set) var recentWarningTake: RecoverableTake?
    private(set) var message: String?
    private(set) var error: String?
    private(set) var openingLatest = false
    var active: Bool { phase != .idle }
    var canPause: Bool { phase == .recording || phase == .paused }
    var canStop: Bool { canPause || phase == .preparing }
    var duration: String { Duration.seconds(max(0, seconds)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1))) }

    @ObservationIgnored private let input: any QuickRecordingCapture
    @ObservationIgnored private let speech: EditorSpeech
    @ObservationIgnored private let open: @MainActor (AudioClip, String) throws -> Void
    @ObservationIgnored private var transition: Task<Bool, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var control: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, input: any QuickRecordingCapture = RecordingSession(),
         speech: EditorSpeech? = nil, open: @escaping @MainActor (AudioClip, String) throws -> Void = {
             NSApp.activate()
             try ToolDocuments.open($0, name: $1)
         }) {
        self.defaults = defaults
        self.input = input
        self.speech = speech ?? EditorSpeech(defaults: defaults)
        self.open = open
    }

    @discardableResult func start(_ preset: QuickRecordingPreset) -> Task<Bool, Never>? {
        guard !active, transition == nil else { return nil }
        phase = .preparing
        self.preset = preset
        source = nil
        error = nil
        message = nil
        seconds = 0
        peak = 0
        liveWarnings = []
        let preferences = SpeechAnalysisPreferences(defaults: defaults)
        let captionLocale = defaults.bool(forKey: SpeechAnalysisPreferences.Key.live) ? preferences.locale : nil
        let confidence = preferences.minimumConfidence
        let warnings = RecordingWarningOptions(defaults: defaults)
        let task = Task { [weak self, input] in
            guard let self else { return false }
            defer { transition = nil }
            do {
                source = try await input.startQuick(preset, captionLocale: captionLocale, confidence: confidence, warnings: warnings)
                if Task.isCancelled {
                    // Stop may arrive after the device has already started writing. Flush that prefix.
                    let finalise = Task { try await input.finishQuick(interrupted: true) }
                    _ = try await finalise.value
                    phase = .idle
                    return true
                }
                phase = .recording
                speech.resetMeterAnnouncements()
                speech.report(.transport, state: .recording, text: "Quick recording started")
                pollInput()
                return true
            } catch {
                await input.discardActiveResources()
                if !(error is CancellationError) { self.error = error.localizedDescription }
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
                let progress = await input.dictationProgress()
                let warnings = await input.liveInputWarnings()
                guard let self, !Task.isCancelled, canPause else { return }
                seconds = progress.seconds
                peak = progress.peak
                liveWarnings = warnings
                if phase == .recording { speech.reportMeter(peak: peak, name: "Recording input", state: .recording) }
                if progress.failed {
                    stop(openWhenFinished: false, warning: "The input stopped delivering audio. Review the recovered take.")
                    return
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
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
        if phase == .preparing {
            transition?.cancel()
            return transition
        }
        if phase == .finishing { return transition }
        guard canPause else { return nil }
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
                    recentWarningTake = RecoverableTake(id: result.recoveryFolder, date: .now, seconds: seconds, bytes: 0,
                                                        finished: warning == nil, hasHistory: true)
                } else { recentWarningTake = nil }
                speech.report(.transport, state: .stopped, text: "Quick recording stopped")
                message = [warning, result.warning].compactMap { $0 }.joined(separator: " ")
                if openWhenFinished {
                    guard let first = result.takes.first else { throw TimelineFailure.invalid("The take contains no audio.") }
                    try open(Self.addingCues(from: result.history, to: first.audio), title)
                }
                return true
            } catch {
                self.error = error.localizedDescription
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
            } catch { self.error = error.localizedDescription }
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
