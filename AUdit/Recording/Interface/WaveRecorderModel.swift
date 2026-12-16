import AppKit
import Observation

@MainActor @Observable
final class WaveRecorderModel {
    private enum Phase { case ready, starting, recording, paused, finishing, dismissed }
    private var phase = Phase.ready
    private let capture = RecordingSession()
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var stopTask: Task<Bool, Never>?
    @ObservationIgnored var reportWarning: ((String) -> Void)?
    @ObservationIgnored var waitForEdit: (() async -> Bool)?
    private let prepareLead: RecordingLeadIn.Preparation
    let defaults: UserDefaults
    let speech: EditorSpeech
    var peak: Float = 0
    var meters = RecordingMeters()
    let sampleRate: Double
    let startFrame: Int
    let maximumDuration: Double?
    let leadIn: AudioClip?
    let finish: (AudioClip?) -> Void
    private(set) var history: RecordingHistory?
    private(set) var timingCorrection = 0
    private(set) var activeSource: String?
    var liveWarnings: [String] = []
    var liveCaption: String?
    var cueSchedule: RecordingLeadIn.Schedule?
    var seconds = 0.0
    var error: String?

    init(sampleRate: Double, maximumDuration: Double?, startFrame: Int = 0, leadIn: AudioClip? = nil, defaults: UserDefaults = .standard, speech: EditorSpeech = EditorSpeech(),
         prepareLead: @escaping RecordingLeadIn.Preparation = RecordingLeadIn.preparation, finish: @escaping (AudioClip?) -> Void) {
        self.speech = speech
        self.defaults = defaults
        self.prepareLead = prepareLead
        self.leadIn = leadIn
        self.sampleRate = sampleRate
        self.startFrame = startFrame
        self.maximumDuration = maximumDuration
        self.finish = finish
    }

    var starting: Bool { phase == .starting }
    var canCancel: Bool { phase == .ready || phase == .starting }
    var active: Bool { phase == .recording || phase == .paused }
    var paused: Bool { phase == .paused }
    var busy: Bool { phase == .starting || phase == .finishing }
    var finishing: Bool { phase == .finishing }

    func start(route: RecordingRoute, monitor: Bool = false, afterCheck: Task<Void, Never>? = nil) async {
        guard phase == .ready else { return }
        phase = .starting
        activeSource = nil
        error = nil
        liveWarnings = []
        liveCaption = nil
        cueSchedule = nil
        let task = Task {
            await afterCheck?.value
            guard phase == .starting else { return }
            await openInput(route, monitor: monitor && route.source.isHardware)
        }
        startTask = task
        await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
        startTask = nil
    }

    private func openInput(_ route: RecordingRoute, monitor: Bool) async {
        do {
            try Task.checkCancellation()
            // The user can change pre-roll while this sheet is open. Slice
            // the source at Start rather than reusing the old preference.
            let lead = RecordingLeadIn(defaults: defaults)
            let preceding = leadIn.map { $0.sliced(lead.range(before: min(startFrame, $0.frameCount), rate: sampleRate)) }
            let cue = try await prepareLead(lead, preceding)
            try Task.checkCancellation()
            let preferences = SpeechAnalysisPreferences(defaults: defaults)
            let captionLocale = defaults.bool(forKey: SpeechAnalysisPreferences.Key.live) ? preferences.locale : nil
            try await capture.start([ArmedInput(track: UUID(), route: route, monitors: monitor)], projectRate: sampleRate, at: startFrame,
                                    maximumDuration: maximumDuration, cue: cue, captionLocale: captionLocale,
                                    soundConfidence: preferences.minimumConfidence, warningOptions: .init(defaults: defaults), leadIn: lead) { [weak self] schedule in
                if self?.starting == true { self?.cueSchedule = schedule }
            }
            activeSource = await capture.sourceSummary()
            if Task.isCancelled {
                await capture.discardActiveResources()
                throw CancellationError()
            }
            seconds = 0
            error = nil
            phase = .recording
            speech.beginRecording()
            speech.report(.transport, state: .recording, text: "Recording")
        } catch {
            guard phase != .dismissed else { return }
            if !(error is CancellationError) { self.error = OperationIssue(error, context: .recording).explanation }
            phase = .ready
        }
    }

    func cancel() {
        guard canCancel else { return }
        phase = .dismissed
        startTask?.cancel()
        finish(nil)
    }

    func update() async {
        let progress = await capture.progress()
        liveCaption = await capture.liveCaptionText()
        let warnings = await capture.liveInputWarnings()
        guard active, !Task.isCancelled else { return }
        liveWarnings = warnings
        speech.inputWarnings(warnings)
        seconds = progress.seconds
        peak = progress.peak
        if let readings = await capture.meterReadings() { meters.update(readings) }
        if !paused { meters.announce(to: speech) }
        if progress.failed || progress.reachedLimit {
            let warning = progress.failed ? meters.current.interruption ?? "The recording input stopped delivering audio." : nil
            // Finishing changes the view's polling task ID. Keep decoding and writing
            // independent of cancellation of that task.
            Task { await stop(warning: warning) }
        }
    }

    func markCue() async { if active { await capture.markCaptionCue() } }

    func togglePause() async {
        guard active else { return }
        let pause = !paused
        phase = pause ? .paused : .recording
        await capture.setPaused(pause)
        speech.report(.transport, state: pause ? .paused : .recording, text: pause ? "Recording paused" : "Recording resumed")
    }

    func stop(warning: String? = nil) async {
        _ = await beginStop(warning: warning)?.value
    }

    func finishForClose() -> Task<Bool, Never>? {
        if starting {
            let pending = startTask
            cancel()
            return Task { await pending?.value; return true }
        }
        return beginStop()
    }

    private func beginStop(warning: String? = nil) -> Task<Bool, Never>? {
        // Close, Stop, and a reached recording limit can request the same finishing work. Return
        // the existing task so the take is finalized only once.
        if let stopTask { return stopTask }
        guard active else { return nil }
        if let warning { speech.recordingFault(warning) }
        phase = .finishing
        let task = Task { [self] in
            defer { stopTask = nil }
            return await finishRecording(warning: warning)
        }
        stopTask = task
        return task
    }

    private func finishRecording(warning: String?) async -> Bool {
        do {
            let result = try await capture.finish()
            guard let take = try result.takes.first?.alignedAtPunchIn() else {
                throw TimelineFailure.invalid("The take contains no audio. The original is in Recorded Takes.")
            }
            speech.report(.transport, state: .stopped, text: "Recording stopped")
            history = result.history
            timingCorrection = result.takes.first?.advanceFrames ?? 0
            finish(take)
            if await waitForEdit?() == false {
                error = "The take could not be placed. The original is in \(result.recoveryFolder.path(percentEncoded: false))."
                phase = .ready
                return false
            }
            if let message = result.warning ?? warning {
                // The panel has closed after placement. Keep the document
                // open if Close initiated this stop, so an interrupted take
                // cannot disappear along with its recovery warning.
                reportWarning?(message)
                return false
            }
            return true
        } catch {
            self.error = OperationIssue(error, context: .recording).explanation
            phase = .ready
            return false
        }
    }

    func releaseResources() {
        phase = .dismissed
        let pending = startTask
        pending?.cancel()
        Task { [capture] in
            await pending?.value
            await capture.discardActiveResources()
        }
    }
}

extension EditorSession {
    /// A short take replaces only the captured frames. A full take ends exactly at the selection boundary.
    func record(_ take: AudioClip, into target: Range<Int>, channels: [Int], didRecord: ((Range<Int>) -> Void)? = nil) {
        guard !target.isEmpty, take.frameCount > 0 else { return }
        let original = clip, revision = waveformRevision
        runSelectionJob { [weak self] in
            let edit = try await Self.overwriteRecording(take, in: original, target: target, channels: channels)
            try Task.checkCancellation()
            guard let self, revision == waveformRevision, !edit.selected.isEmpty else { return }
            change(to: edit.output, playhead: edit.selected.lowerBound, selected: edit.selected, name: "Record in Selection")
            if clip.sampleIdentity == edit.output.sampleIdentity { didRecord?(edit.selected) }
        }
    }

    @concurrent static func overwriteRecording(_ take: AudioClip, in original: AudioClip, target: Range<Int>, channels: [Int]) async throws -> ChannelEditing.Edit {
        guard target.lowerBound >= 0, target.upperBound <= original.frameCount else { throw AudioEditError.invalidRange }
        let converted = try take.converted(toSampleRate: original.sampleRate, channels: channels.count)
        // Bound the replacement after resampling. A short take leaves the remainder of the selected
        // passage intact.
        let count = min(target.count, converted.frameCount)
        let range = target.lowerBound..<(target.lowerBound + count)
        var result = try ChannelEditing.replacing(in: original, channels: channels, range: range, with: converted.sliced(0..<count))
        result.cuePoints = original.cuePoints
        return .init(output: result, selected: range)
    }
}
