import AppKit
import Observation

protocol DictationCapture: RecordingMeterCapture {
    func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                        leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) async throws
    func sourceSummary() -> String?
    func prepareCaptions(locale: Locale?, minimumConfidence: Double)
    func liveCaptionText() -> String?
    func liveInputWarnings() -> [String]
    func markCaptionCue()
    func setPaused(_ paused: Bool)
    func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool)
    func finish() async throws -> CaptureResult
    func discardActiveResources()
}

extension DictationCapture {
    func sourceSummary() -> String? { nil }
    func prepareCaptions(locale: Locale?, minimumConfidence: Double) {}
    func liveCaptionText() -> String? { nil }
    func liveInputWarnings() -> [String] { [] }
    func markCaptionCue() {}
}

extension RecordingSession: DictationCapture {
    func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                        leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) async throws {
        try await start([ArmedInput(track: UUID(), route: route)], projectRate: rate, at: frame, cue: cue,
                        captionLocale: dictationCaptionLocale, soundConfidence: dictationSoundConfidence,
                        warningOptions: warningOptions, leadIn: leadIn, cueStarted: cueStarted)
    }

    func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool) {
        let status = progress()
        return (status.seconds, status.peak, status.failed)
    }
}

@MainActor @Observable final class WaveDictation {
    enum Phase { case idle, starting, recording, paused, finishing }
    private(set) var phase = Phase.idle
    var route: RecordingRoute?
    private(set) var liveWarnings: [String] = []
    private(set) var liveCaption: String?
    private(set) var cueSchedule: RecordingLeadIn.Schedule?
    private(set) var frame = 0
    private(set) var activeSource: String?
    private(set) var recordingSeconds = 0.0
    private(set) var peak: Float = 0
    var meters = RecordingMeters()
    private let input: any DictationCapture
    private let presentError: (@MainActor (Error) -> Void)?
    private let prepareLead: RecordingLeadIn.Preparation
    @ObservationIgnored private var anchor = 0
    @ObservationIgnored private var channels: [Int] = []
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private(set) var operation: Task<Bool, Never>?
    @ObservationIgnored var onCaptureInOpenUndoGroup: (() -> Void)?
    var active: Bool { phase != .idle }

    init(input: any DictationCapture = RecordingSession(),
         presentError: (@MainActor (Error) -> Void)? = nil,
         prepareLead: @escaping RecordingLeadIn.Preparation = RecordingLeadIn.preparation) {
        self.input = input
        self.presentError = presentError
        self.prepareLead = prepareLead
    }

    private func report(_ error: any Error, in editor: EditorSession) {
        if let presentError { presentError(error) }
        else { editor.present(error) }
    }

    static let audition: Set<EditorCommand> = [.play, .playPause, .playOne, .playTwo, .playThree, .playSelection,
        .playFromFinish, .previewStart, .previewFinish, .playFromPointer, .rewind, .fastForward]

    func canPerform(_ command: EditorCommand) -> Bool {
        if phase == .starting { return command == .stop || command == .stopRecording }
        guard phase == .recording || phase == .paused else { return false }
        if command == .recordDictation { return phase == .paused }
        return Self.audition.contains(command) || [.pauseRecording, .stopRecording, .stop, .pause, .readPosition, .readLevels].contains(command)
    }

    func start(in editor: EditorSession, at capturedFrame: Int? = nil) {
        guard !active, !editor.isBusy else { return }
        // Stop playback before taking the dictation anchor. A shortcut can supply the frame at the
        // key event so its capture position reflects what was audible when pressed.
        editor.halt(at: capturedFrame)
        guard let route = route ?? RecordingPreferences.route(dictation: true, in: editor.defaults) else { DictationInputPanel.choose(for: editor, start: true); return }
        anchor = editor.position
        frame = anchor
        channels = editor.selectedChannels
        revision = editor.waveformRevision
        peak = 0
        meters = RecordingMeters()
        liveCaption = nil
        liveWarnings = []
        cueSchedule = nil
        activeSource = nil
        recordingSeconds = 0
        phase = .starting
        operation = Task { [weak self, weak editor, input] in
            guard let self, let editor else { return false }
            do {
                let lead = RecordingLeadIn(defaults: editor.defaults)
                let cue = try await prepareLead(lead, editor.clip.sliced(lead.range(before: anchor, rate: editor.clip.sampleRate)))
                try Task.checkCancellation()
                let settings = SpeechAnalysisPreferences(defaults: editor.defaults)
                await input.prepareCaptions(locale: editor.defaults.bool(forKey: SpeechAnalysisPreferences.Key.live) ? settings.locale : nil, minimumConfidence: settings.minimumConfidence)
                try await input.beginDictation(route, rate: editor.clip.sampleRate, at: anchor, cue: cue,
                                               warningOptions: .init(defaults: editor.defaults, use: .dictation), leadIn: lead) { [weak self] schedule in
                    if self?.phase == .starting { self?.cueSchedule = schedule }
                }
                activeSource = await input.sourceSummary()
                try Task.checkCancellation()
                phase = .recording
                editor.dictationStatus("Recording")
                editor.speech.beginRecording()
                ticker = Task { [weak self, weak editor] in
                    while !Task.isCancelled {
                        guard let self, let editor else { return }
                        let progress = await input.dictationProgress()
                        let readings = await input.meterReadings()
                        self.liveCaption = await input.liveCaptionText()
                        let warnings = await input.liveInputWarnings()
                        guard !Task.isCancelled else { return }
                        self.liveWarnings = warnings
                        editor.speech.inputWarnings(warnings)
                        self.peak = progress.peak
                        if let readings { self.meters.update(readings) }
                        self.recordingSeconds = progress.seconds
                        if let elapsed = Int(exactly: (progress.seconds * editor.clip.sampleRate).rounded()),
                           elapsed >= 0, elapsed <= Int.max - self.anchor {
                            self.frame = self.anchor + elapsed
                        }
                        if self.phase == .recording {
                            self.meters.announce(to: editor.speech)
                        }
                        if progress.failed {
                            self.stop(in: editor, warning: readings?.interruption ?? "The recording input stopped delivering audio.")
                            return
                        }
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    }
                }
                return true
            } catch {
                guard phase == .starting else { return false }
                phase = .idle
                editor.dictationStatus("Stopped")
                if !(error is CancellationError) {
                    self.route = nil
                    report(error, in: editor)
                }
                return false
            }
        }
    }

    func markCue() async { if phase == .recording || phase == .paused { await input.markCaptionCue() } }

    func perform(_ command: EditorCommand, in editor: EditorSession) {
        guard canPerform(command) else { return }
        if phase == .starting { cancelStart(in: editor); return }
        if Self.audition.contains(command) { stop(in: editor, audition: command); return }
        switch command {
        case .stop, .stopRecording: stop(in: editor)
        case .recordDictation, .pause, .pauseRecording:
            let pause = phase == .recording
            phase = pause ? .paused : .recording
            let previous = operation
            operation = Task { [weak self, weak editor, input] in
                _ = await previous?.value
                guard !Task.isCancelled else { return false }
                await input.setPaused(pause)
                if self?.phase == (pause ? .paused : .recording) {
                    editor?.dictationStatus(pause ? "Recording paused" : "Recording")
                }
                return true
            }
        case .readLevels:
            let current = meters.current
            editor.speech.speak("Recording input " + current.profile.measurementName + ", " + current.profile.label(current.loudest))
        case .readPosition: editor.speech.read("Recording position", frames: frame, rate: editor.clip.sampleRate)
        default: break
        }
    }

    func stop(in editor: EditorSession, audition: EditorCommand? = nil, warning: String? = nil,
              afterTake: (@MainActor (EditorSession) -> Void)? = nil) {
        guard phase == .recording || phase == .paused else { return }
        if let warning { editor.speech.recordingFault(warning) }
        phase = .finishing
        ticker?.cancel()
        let prior = operation
        operation = Task { [weak self, weak editor, input] in
            _ = await prior?.value
            guard let self, let editor, !Task.isCancelled else { return false }
            var recoveryFolder: URL?
            do {
                let recorded = try await input.finish()
                recoveryFolder = recorded.recoveryFolder
                try Task.checkCancellation()
                guard let take = try recorded.takes.first?.alignedAtPunchIn(), editor.waveformRevision == revision else {
                    throw TimelineFailure.invalid("The dictation could not be placed.")
                }
                let original = editor.clip
                let edit = try await Self.overwrite(take, in: original, at: anchor, channels: channels)
                try Task.checkCancellation()
                guard editor.waveformRevision == revision else {
                    throw TimelineFailure.invalid("The document changed while finishing dictation.")
                }
                let selection = editor.selection == 0..<original.frameCount ? 0..<edit.output.frameCount : editor.selection
                phase = .idle
                editor.dictationStatus("Stopped")
                commit(edit, selection: selection, in: editor)
                editor.storeRecordingWarnings(recorded.history, at: anchor, advance: recorded.takes.first?.advanceFrames ?? 0, in: edit.selected)
                if let history = recorded.history, let input = recorded.takes.first {
                    let rows = history.landmarks(at: anchor, advance: input.advanceFrames, in: edit.selected, rate: editor.clip.sampleRate)
                    AnalysisWindows.importRecording(rows, waveform: editor)
                }
                if let audition { editor.perform(audition) }
                afterTake?(editor)
                if let message = recorded.warning ?? warning {
                    report(TimelineFailure.invalid(message), in: editor)
                    return false
                }
                return true
            } catch {
                guard !Task.isCancelled else { return false }
                editor.dictationStatus("Stopped")
                if let recoveryFolder {
                    report(TimelineFailure.invalid(error.localizedDescription + " The original take is in " + recoveryFolder.path(percentEncoded: false) + "."), in: editor)
                } else { report(error, in: editor) }
                phase = .idle
                return false
            }
        }
    }

    private func commit(_ edit: ChannelEditing.Edit, selection: Range<Int>, in editor: EditorSession) {
        func install() {
            editor.change(to: edit.output, playhead: edit.selected.upperBound, selected: selection, name: "Record Dictation")
        }
        guard let undo = editor.undoManager else { install(); return }
        if undo.groupingLevel > 0 {
            install()
            onCaptureInOpenUndoGroup?()
            return
        }
        // Save review may begin before the next AppKit event opens or closes an undo group.
        let groupsByEvent = undo.groupsByEvent
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        defer {
            undo.endUndoGrouping()
            undo.groupsByEvent = groupsByEvent
        }
        install()
    }

    @concurrent static func overwrite(_ take: AudioClip, in original: AudioClip, at start: Int, channels: [Int]) async throws -> ChannelEditing.Edit {
        guard (0...original.frameCount).contains(start) else { throw AudioEditError.invalidRange }
        let converted = try take.converted(toSampleRate: original.sampleRate, channels: channels.count)
        guard converted.frameCount > 0, converted.frameCount <= Int.max - start else { throw AudioEditError.invalidRange }
        // Overwrite the existing interval covered by the take. When it extends beyond the document,
        // the extra captured frames continue past the old end.
        let end = start + converted.frameCount
        var result = try ChannelEditing.replacing(in: original, channels: channels, range: start..<min(end, original.frameCount), with: converted)
        result.cuePoints = original.cuePoints
        return .init(output: result, selected: start..<end)
    }

    private func cancelStart(in editor: EditorSession) {
        guard phase == .starting else { return }
        phase = .finishing
        let pending = operation
        pending?.cancel()
        operation = Task { [weak self, weak editor, input] in
            _ = await pending?.value
            await input.discardActiveResources()
            self?.phase = .idle
            editor?.dictationStatus("Stopped")
            return true
        }
    }

    func finishCaptureForClose(in editor: EditorSession) -> Task<Bool, Never>? {
        if phase == .starting { cancelStart(in: editor) }
        if phase == .recording || phase == .paused { stop(in: editor) }
        return phase == .finishing ? operation : nil
    }

    func close() {
        ticker?.cancel()
        operation?.cancel()
        phase = .idle
        let input = input
        Task { await input.discardActiveResources() }
    }
}
