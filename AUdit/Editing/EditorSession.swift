import AppKit
import AVFAudio
import Observation

@MainActor
@Observable
final class EditorSession {
    enum PlaybackMotion {
        case normal, winding, slow, playheadAudition, namedRange, selectionNudge

        var keepsPlayhead: Bool { self == .playheadAudition || self == .namedRange || self == .selectionNudge }
    }

    private(set) var clip: AudioClip
    private(set) var position = 0
    let dictation: WaveDictation
    let navigation = EditorNavigationState()
    let panels = TimelinePanels()
    private(set) var selection: Range<Int> {
        didSet { if oldValue != selection { navigation.previousSelection = oldValue } }
    }
    private(set) var visibleRange: Range<Int> {
        didSet {
            guard oldValue != visibleRange else { return }
            navigation.recordView(WaveformZoom(self, range: oldValue))
            navigation.zoomAnchor = nil
            navigation.fitView = nil
        }
    }
    private(set) var cues: [Int] = []
    private(set) var transportLabel = "Stopped" {
        didSet {
            if transportLabel != oldValue { speech.report(.transport, state: speechState, text: transportLabel) }
        }
    }
    var speechState: SpeechTransport { SpeechTransport(label: transportLabel) }
    let meter = SourceMeterReadings()
    var showsEditComparison = false
    private(set) var waveformRevision: UInt64 = 0
    private(set) var processing = false
    @ObservationIgnored weak var analysisDocument: NSDocument?
    @ObservationIgnored var documentAllowsEdits: () -> Bool = { true }
    var isBusy: Bool { processing || dictation.active || !documentAllowsEdits() }
    let notices = EditorNotices()
    var playbackError: String? {
        get { notices.playback }
        set {
            if let newValue { warn(newValue, playback: true) }
            else { notices.playbackResumed() }
        }
    }
    var recentRecordingWarnings: (review: RecordingWarningReview, revision: UInt64)?
    var displayName: String
    var projectTarget: ProjectEffectTarget?
    var effectTargetSummary: String { projectTarget?.summary ?? channelSummary }

    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored weak var undoHistory: DocumentUndoHistory?
    @ObservationIgnored var onChange: ((AudioClip) -> Void)?
    @ObservationIgnored let pausedWinding = PausedWinding()
    @ObservationIgnored private let audio: any WaveformPlayback
    @ObservationIgnored private var auditionSpan: PlaybackSpan?
    @ObservationIgnored private var playbackStart: Int?
    @ObservationIgnored private var selectionPlayback = false
    @ObservationIgnored private var playingSequence: PlaybackSequence?
    @ObservationIgnored private var auditionSource: AudioClip?
    @ObservationIgnored let speech: EditorSpeech
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var direction = 1.0
    @ObservationIgnored private var boundary = 0
    @ObservationIgnored private(set) var playbackOrigin: Int?
    @ObservationIgnored private var playbackMotion = PlaybackMotion.normal
    @ObservationIgnored private var slowPlaybackHeld = false
    static var clipboard: AudioClip? {
        get { AudioClipboard.shared.reference.audio }
        set { AudioClipboard.shared.replace(with: newValue) }
    }

    init(clip: AudioClip, displayName: String, speech: EditorSpeech? = nil, dictation: WaveDictation = WaveDictation(),
         defaults: UserDefaults = .standard, audio: any WaveformPlayback = AudioTransport()) {
        self.audio = audio
        self.dictation = dictation
        self.speech = speech ?? EditorSpeech(defaults: defaults)
        self.defaults = defaults
        self.clip = clip
        self.displayName = displayName
        cues = clip.cueFrames
        selection = 0..<clip.frameCount
        visibleRange = FollowPlayhead.openingRange(duration: clip.frameCount, rate: clip.sampleRate, defaults: defaults)
        self.speech.positionContext = { [weak self] frame, field in
            guard let self else { return nil }
            switch field {
            case .time: return nil
            case .track: return displayName
            case .channel: return channelSummary
            case .cue: return self.clip.namedCue(atOrBefore: frame)
            }
        }
    }

    func setCues(_ frames: [Int]) { updateCues(frames) }
    /// During session restoration only, seed the redo target without posting
    /// a document edit or registering an extra undo step.
    func loadSessionState(_ state: WaveformSession.State) {
        clip = state.audio
        cues = clip.cueFrames
        position = state.position
        select(state.selection)
        visibleRange = 0..<clip.frameCount
    }

    func restoreRecoveryLocation(_ location: WaveformRecovery.Location) {
        position = location.position
        select(location.selection)
        navigation.channelScope = location.channels
        follow()
    }

    func setVisibleRange(_ proposed: Range<Int>) {
        let range = proposed.clamped(to: 0..<clip.frameCount)
        if !range.isEmpty || clip.frameCount == 0 { visibleRange = range }
    }

    func setViewportByUser(_ range: Range<Int>) {
        let previous = visibleRange
        setVisibleRange(range)
        if visibleRange != previous { navigation.isHoldingViewport = true }
    }

    var moving: Bool { ticker != nil }
    private var keepsPlayhead: Bool { playbackMotion.keepsPlayhead }
    var auditionsSelectionNudges: Bool { transportLabel == "Paused" || playbackMotion == .selectionNudge }
    var auditioningNamedRange: Bool { transportLabel == "Auditioning named range" || transportLabel == "Looping named range" }
    var isPlayingSlowly: Bool { moving && playbackMotion == .slow }
    var audiblePosition: Int { positionForCommand(nil) }
    var pictureSpeed: Double { moving ? direction : 0 }
    var programmeClock: ProgrammeTimecode?

    private func positionForCommand(_ event: NSEvent?) -> Int {
        guard moving, !keepsPlayhead else { return position }
        // Use the triggering key's host time during playback so delivery delay does not shift a
        // bracket or transport command.
        let frame = event.flatMap { event in
            event.type == .keyDown ? audio.frame(atHostTime: AVAudioTime.hostTime(forSeconds: event.timestamp)) : nil
        } ?? audio.currentFrame
        return min(clip.frameCount, max(0, frame))
    }

    func dictationStatus(_ label: String) { transportLabel = label }

    func close() {
        panels.close()
        dictation.close()
        halt()
        operation?.cancel()
        operation = nil
    }

    func halt(at capturedFrame: Int? = nil, state: String = "Paused") {
        EditAuditions.shared.stop(for: self)
        if moving, !keepsPlayhead { position = min(clip.frameCount, max(0, capturedFrame ?? audio.currentFrame)) }
        stopPlayback()
        let profile = MeterProfile(.source, defaults)
        meter.stopped(profile)
        if profile.resetWhenStopped || profile.clipReset == .stop { speech.resetMeterAnnouncements() }
        transportLabel = state
    }

    private func stopPlayback(preservingHeldKeys: Bool = false) {
        navigation.activePlayCommand = nil
        auditionSpan = nil
        playbackMotion = .normal
        playbackOrigin = nil
        playbackStart = nil
        selectionPlayback = false
        playingSequence = nil
        auditionSource = nil
        speech.cancelSeek()
        meter.stop(reset: false)
        if !preservingHeldKeys {
            pausedWinding.cancel()
            slowPlaybackHeld = false
        }
        ticker?.cancel()
        ticker = nil
        audio.stop()
    }

    func play(rate: Double, from start: Int? = nil, until end: Int? = nil, sequence: PlaybackSequence? = nil,
              motion: PlaybackMotion = .normal, source: AudioClip? = nil) {
        if dictation.active {
            dictation.stop(in: self) { $0.play(rate: rate, from: start, until: end, sequence: sequence, motion: motion, source: source) }
            return
        }
        if motion != .selectionNudge { navigation.isHoldingViewport = false }
        let frame = start ?? positionForCommand(nil)
        startPlayback(rate: rate, at: frame, until: end, sequence: sequence, motion: motion, source: source)
    }

    func startNamedRangeAudition(_ frames: Range<Int>, sequence: PlaybackSequence?) {
        position = audiblePosition
        startPlayback(rate: navigation.normalRate, at: frames.lowerBound, until: frames.upperBound,
                      sequence: sequence, motion: .namedRange, source: nil)
    }

    private func startPlayback(rate: Double, at frame: Int, until end: Int?, sequence: PlaybackSequence?, motion: PlaybackMotion,
                               source: AudioClip?, preservingHeldKeys: Bool = false) {
        UndoHistoryWindows.stopAuditions()
        AnalysisWindows.stopAuditions()
        // Keep the original return point through direction or rate changes generated by the same
        // held key.
        let origin = preservingHeldKeys ? playbackOrigin ?? position : position
        let previousStart = preservingHeldKeys ? playbackStart : nil
        let playingSelection = preservingHeldKeys ? selectionPlayback :
            (motion == .normal && source == nil && frame == selection.lowerBound && end == selection.upperBound)
        stopPlayback(preservingHeldKeys: preservingHeldKeys)
        direction = rate
        var startFrame = min(clip.frameCount, max(0, frame))
        boundary = end ?? (rate < 0 ? 0 : clip.frameCount)
        if sequence == nil && rate > 0 && startFrame >= boundary { startFrame = end == nil ? 0 : selection.lowerBound }
        guard sequence != nil || (rate > 0 && startFrame < boundary) || (rate < 0 && startFrame > boundary) else {
            if !motion.keepsPlayhead { position = startFrame }
            halt()
            return
        }
        do {
            // Winding and held slow playback retain their original tape sound.
            // The preference belongs to this editor, never to shared audition players.
            (audio as? AudioTransport)?.preserveSpeechPitch = navigation.preserveSpeechPitch && motion == .normal
            try audio.start(source ?? clip, at: startFrame, rate: rate, until: boundary, selectedChannels: playbackChannelScope, sequence: sequence)
            notices.playbackResumed()
            playbackMotion = motion
            playbackOrigin = origin
            playbackStart = previousStart ?? startFrame
            selectionPlayback = playingSelection
            if !keepsPlayhead { position = startFrame }
            auditionSource = source
            playingSequence = sequence
            auditionSpan = end.map { PlaybackSpan(start: startFrame, finish: $0) }
            switch motion {
            case .winding: transportLabel = rate < 0 ? "Rewinding" : "Fast-forwarding"
            case .namedRange: transportLabel = sequence == nil ? "Auditioning named range" : "Looping named range"
            default: transportLabel = "Playing"
            }
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(25))
                    guard !Task.isCancelled, let self else { return }
                    // Distinguish normal completion at the requested boundary from output failure
                    // so the playhead does not jump to unheard audio.
                    guard self.audio.isRunning else {
                        let interrupted = self.audio.interrupted
                        let shouldFollow = !self.keepsPlayhead
                        let destination = self.selectionPlayback ? PlaybackRules(self.defaults).selectionDestination(
                            start: self.playbackStart ?? startFrame, finish: self.boundary, origin: self.playbackOrigin ?? origin
                        ) : self.boundary
                        self.halt(at: interrupted ? self.position : destination)
                        if interrupted { self.playbackError = "The audio output stopped. Check the output device and play again." }
                        if shouldFollow { self.follow() }
                        return
                    }
                    let frame = min(self.clip.frameCount, max(0, self.audio.currentFrame))
                    if !self.keepsPlayhead {
                        self.position = frame
                        self.follow()
                    }
                    self.meter.update(self, at: frame)
                }
            }
        } catch {
            halt()
            let issue = OperationIssue(error, context: .playback)
            playbackError = issue.cancelled ? nil : issue.explanation
        }
    }

    func stopByUser(at frame: Int) {
        let returns = PlaybackRules(defaults).stop == .start && playbackMotion == .normal
        halt(at: returns ? playbackStart ?? frame : frame, state: "Stopped")
        if returns { follow() }
    }

    func seek(to frame: Int, input: EditorSpeech.SeekInput = .discrete) {
        guard !dictation.active else { return }
        navigation.isHoldingViewport = false
        let next = min(clip.frameCount, max(0, frame))
        if pausedWinding.isHolding || slowPlaybackHeld || keepsPlayhead { halt() }
        if moving { resumePlayback(at: next) }
        else { position = next }
        speech.didSeek(frame: next, rate: clip.sampleRate, input: input, state: speechState)
        follow()
    }

    func resumePlayback(at requestedFrame: Int? = nil, rate: Double? = nil) {
        guard moving else { return }
        let elapsed = audio.elapsedFrames
        let frame = requestedFrame ?? playingSequence?.segment(at: elapsed).lowerBound ?? audio.currentFrame
        let activeCommand = navigation.activePlayCommand
        if let playingSequence {
            guard let resumed = playingSequence.seeking(to: frame, after: elapsed),
                  requestedFrame != nil || elapsed < playingSequence.streamLength else {
                halt(at: frame)
                return
            }
            startPlayback(rate: rate ?? direction, at: frame, until: boundary, sequence: resumed, motion: playbackMotion,
                          source: auditionSource, preservingHeldKeys: true)
        } else {
            let span = auditionSpan
            let full = PlaybackSpan(start: direction > 0 ? 0 : clip.frameCount, finish: direction > 0 ? clip.frameCount : 0)
            guard (span ?? full).canResume(at: frame) else {
                halt(at: frame)
                return
            }
            startPlayback(rate: rate ?? direction, at: frame, until: span?.finish, sequence: nil, motion: playbackMotion,
                          source: auditionSource, preservingHeldKeys: true)
            if moving { auditionSpan = span }
        }
        if moving { navigation.activePlayCommand = activeCommand }
    }

    func select(_ range: Range<Int>) {
        guard !dictation.active else { return }
        let start = min(clip.frameCount, max(0, range.lowerBound))
        selection = start..<max(start, min(clip.frameCount, range.upperBound))
    }

    func startHeldPlayback(_ command: EditorCommand, event: NSEvent) -> Bool {
        let frame = positionForCommand(event)
        guard command == .playSlowForward || command == .playSlowBackward, canPerform(command, at: frame) else { return false }
        playSlowly(command, at: frame, holding: true)
        return slowPlaybackHeld
    }

    func releaseSlowPlayback(at hostTime: UInt64?) {
        guard slowPlaybackHeld else { return }
        halt(at: hostTime.map { audio.frame(atHostTime: $0) })
        follow()
    }

    private func playSlowly(_ command: EditorCommand, at frame: Int, holding: Bool) {
        position = frame
        play(rate: command == .playSlowForward ? 0.5 : -0.5, from: frame, motion: .slow)
        slowPlaybackHeld = holding && moving
    }

    func perform(_ command: EditorCommand, inputEvent: NSEvent? = nil, applicationChecked: Bool = false) {
        if command == .toggleInspector || command == .selectionDetails {
            SelectionEndsTarget.waveform(self).performInspectorCommand(command)
            return
        }
        if command == .toggleSelectionControls || command == .toggleTransportControls || command == .restoreVisibleControls {
            SelectionEndsTarget.waveform(self).toggleWindowControl(command)
            return
        }
        if command == .audioClipboards { ClipboardSlots.show(.waveform(self)); return }
        if command == .compareEdit {
            guard canPerform(command) else { return }
            showsEditComparison.toggle()
            return
        }
        if command == .browseUndoHistory {
            _ = UndoHistoryWindows.show(analysisDocument)
            return
        }
        if AnalysisWindows.commands.contains(command), let analysisDocument {
            _ = AnalysisWindows.perform(command, document: analysisDocument)
            return
        }
        // Direct key and context events belong to this editor. The menu
        // path has already run its own application handler once.
        let menus = ApplicationActions.auxiliaryMenus
        let owner = analysisDocument?.windowControllers.first?.window
        let context = owner.flatMap { menus?.scoped(to: $0) } ?? menus
        if command.usesDocumentWindow || command == .runCommand || command == .showEditStatus || command == .showActivity {
            if !applicationChecked { _ = ApplicationActions.run(command, from: context) }
            return
        }
        if dictation.active {
            dictation.perform(command, in: self)
            return
        }
        if !applicationChecked, ApplicationActions.run(command, from: context) { return }
        let frame = positionForCommand(inputEvent)
        guard canPerform(command, at: frame) else { return }
        // Record the event-time frame before dispatching so brackets and playback changes use one
        // position even while the ticker advances.
        if moving { position = frame }
        if command == .effectsRack {
            halt(at: frame)
            RackEditor(audio: clip, defaults: defaults, editor: self).show()
            return
        }
        if command == .alignRecording || command == .restoreSpeed {
            halt(at: frame)
            TimingEditor(command: command, source: clip, defaults: defaults, waveform: self).show(defaults: defaults)
            return
        }
        if command == .sampleEditor {
            halt(at: frame)
            AudioEditSheet.show("Sample Editor", size: .init(width: 860, height: 500), defaults: defaults) {
                SampleEditor(editor: self, dismiss: $0)
            }
            return
        }
        if let effect = command.effectDefinition { EffectWindows.show(effect, editor: self); return }
        if command == .generateTextToSpeech {
            if moving { halt(at: position) }
            navigation.dialog = .textToSpeech
            return
        }
        if let generator = GeneratorAction(command) {
            if moving { halt(at: position) }
            navigation.dialog = .generator(generator)
            return
        }
        if performChannelCommand(command) { return }
        let step = NavigationDistance.seek.frames(visible: visibleRange.count, rate: clip.sampleRate, defaults: defaults)
        let seekInput = EditorSpeech.SeekInput(keyDown: inputEvent)
        if let interval = command.timeSeek {
            let target = interval.destination(from: position, end: clip.frameCount, rate: clip.sampleRate, forward: command == interval.forward)
            seek(to: target, input: seekInput)
            return
        }
        switch command {
        case .playPause: if moving { halt(at: position) } else { play(rate: navigation.normalRate, from: position) }
        case .play: play(rate: navigation.normalRate, from: position)
        case .pause: halt(at: position)
        case .stop: stopByUser(at: position)
        case .stopAndReturn:
            guard let playbackOrigin else { return }
            halt(at: playbackOrigin, state: "Stopped")
            follow()
            speech.didSeek(frame: position, rate: clip.sampleRate, input: .discrete, state: speechState)
        case .rewind, .fastForward:
            let velocity = command == .rewind ? -speed("rewindSpeed") : speed("fastForwardSpeed")
            // The paused winding policy chooses stepping, an audition or held playback. A menu
            // invocation has no key event to track.
            switch pausedWinding.action(isPaused: transportLabel == "Paused", event: inputEvent, forward: velocity > 0,
                                         frame: position, end: clip.frameCount, step: step) {
            case .continuous:
                play(rate: velocity, from: position, motion: .winding)
            case .step(let target):
                halt(at: position)
                seek(to: target)
            case .audition(let target):
                play(rate: velocity, from: position, until: target, motion: .winding)
            case .hold(let event, let end):
                play(rate: velocity, from: position, until: end, motion: .winding)
                if moving {
                    pausedWinding.track(event) { [weak self] hostTime in
                        guard let self else { return }
                        halt(at: hostTime.map { audio.frame(atHostTime: $0) })
                    }
                }
            }
        case .playSlowForward, .playSlowBackward:
            playSlowly(command, at: frame, holding: false)
        case .seekBackward: seek(to: position - step, input: seekInput)
        case .seekForward: seek(to: position + min(step, clip.frameCount - position), input: seekInput)
        case .markStart:
            let marker = markerFrame(position)
            // If the new start crosses the finish, extend the finish to the sound end so the
            // resulting range stays ordered.
            selection = marker..<(marker > selection.upperBound ? clip.frameCount : selection.upperBound)
            speech.didMark(start: true, frame: marker, rate: clip.sampleRate, state: speechState)
        case .markFinish:
            let marker = markerFrame(position)
            // If the new finish crosses the start, use the sound beginning as the start.
            selection = (marker < selection.lowerBound ? 0 : selection.lowerBound)..<marker
            speech.didMark(start: false, frame: marker, rate: clip.sampleRate, state: speechState)
        case .jumpToStart: seek(to: selection.lowerBound, input: seekInput)
        case .jumpToFinish: seek(to: selection.upperBound, input: seekInput)
        case .jumpToBeginning: seek(to: 0, input: seekInput)
        case .jumpToEnd: seek(to: clip.frameCount, input: seekInput)
        case .playSelection: if !selection.isEmpty { play(rate: navigation.normalRate, from: selection.lowerBound, until: selection.upperBound) }
        case .playBeforePlayhead, .playAfterPlayhead, .playAroundPlayhead:
            let range = PlaybackSpan.playheadAudition(command, at: frame, end: clip.frameCount, rate: clip.sampleRate)
            if !range.isEmpty {
                startPlayback(rate: navigation.normalRate, at: range.lowerBound, until: range.upperBound,
                              sequence: nil, motion: .playheadAudition, source: nil)
            }
        case .previewCut: previewCut()
        case .measureCut: openCutMeasurements()
        case .previewStart, .previewFinish:
            let end = command == .previewStart ? selection.lowerBound : selection.upperBound
            if end > 0 { play(rate: navigation.normalRate, from: max(0, end - markerPreviewFrames), until: end) }
        case .playFromFinish: play(rate: navigation.normalRate, from: selection.upperBound)
        case .selectAll: select(0..<clip.frameCount)
        case .copy: if !selection.isEmpty { Self.clipboard = clip.sliced(selection) }
        case .cut, .deleteSelection:
            delete(copy: command == .cut)
        case .paste: paste()
        case .trim:
            guard !selection.isEmpty else { return }
            change(to: clip.sliced(selection), playhead: 0, selected: 0..<selection.count, name: "Trim", playbackEdit: .init(before: selection, after: 0..<selection.count), family: .effect)
        case .mute: replaceWithSilence()
        case .undo: undoManager?.undo()
        case .redo: undoManager?.redo()
        case .zoomIn: zoom(length: max(1, visibleRange.count / 2))
        case .zoomOut: zoom(length: min(clip.frameCount, visibleRange.count * 2))
        case .zoomAll: visibleRange = 0..<clip.frameCount
        case .zoomSelection: fitSelection()
        case .changeVolume, .normalize, .noiseReduction: EffectWindows.show(command, for: self)
        case .addCue: addMarker(at: position)
        case .recordDictation: dictation.start(in: self, at: position)
        case .dictationInput: DictationInputPanel.choose(for: self, start: false)
        case .recordSelection: WaveRecordingPanel.show(for: self, withinSelection: true)
        case .record: ApplicationActions.record(in: self)
        case .cancelProcessing: operation?.cancel()
        case .resetMeterPeaks: resetMeter()
        case .readLevels:
            let source = clip, channels = selectedChannels, revision = waveformRevision
            let levelFrame = keepsPlayhead ? audio.currentFrame : position
            let profile = MeterProfile(.source, defaults)
            let range = profile.measuredRange(at: levelFrame, count: source.frameCount, rate: source.sampleRate)
            Task { [weak self] in
                let levels = await ChannelLevels.measure(source, channels: channels, range: range, profile: profile)
                guard let self, waveformRevision == revision else { return }
                speech.speak(levels.map {
                    "Channel \($0.channel + 1), \(profile.measurementName), \(profile.label($0.value))" + ($0.peak >= 1 ? ", clipped" : "")
                }.joined(separator: ". "))
            }
        case .readEditTarget:
            let start = EditorTime.string(frame: selection.lowerBound, rate: clip.sampleRate)
            let finish = EditorTime.string(frame: selection.upperBound, rate: clip.sampleRate)
            speech.speak("\(displayName), \(channelSummary), \(start) to \(finish)")
        case .copyNoiseProfile:
            let source = clip.sliced(selection), channels = selectedChannels, revision = waveformRevision
            let write = AudioClipboard.shared.beginWrite()
            runSelectionJob(title: command.title) { [weak self] in
                let profile = try await ChannelEditing.selected(source, channels: channels)
                try Task.checkCancellation()
                guard self?.waveformRevision == revision else { return }
                if AudioClipboard.shared.finish(profile, for: write) { self?.speech.speak("Noise profile copied") }
            }
        case .readChannels: speech.speak(channelSummary)
        case .readPosition: speech.read("Playhead", frames: position, rate: clip.sampleRate)
        case .readStart: speech.read("Selection start", frames: selection.lowerBound, rate: clip.sampleRate)
        case .readFinish: speech.read("Selection end", frames: selection.upperBound, rate: clip.sampleRate)
        case .readLength: speech.read("Selection length", frames: selection.count, rate: clip.sampleRate, contextFrame: selection.lowerBound)
        case .pasteFileStart, .pasteFileEnd, .pasteFinish, .pasteNew, .mixClipboard, .overwriteClipboard, .replaceClipboard:
            performClipboard(command)
        default: _ = performNavigation(command, seekInput: seekInput)
        }
    }

    private func performClipboard(_ command: EditorCommand) {
        guard let contents = Self.clipboard else { return }
        let start = selection.lowerBound
        switch command {
        case .pasteFileStart: insert(contents, at: 0, name: "Paste at Beginning")
        case .pasteFileEnd: insert(contents, at: clip.frameCount, name: "Paste at End")
        case .pasteFinish: insert(contents, at: selection.upperBound, name: "Paste at Finish")
        case .pasteNew:
            let created = ApplicationActions.openUntitled(.newSound) as? SoundDocument
            created?.session?.insert(contents, at: 0, name: "Paste")
        case .replaceClipboard: insert(contents, at: start, name: "Replace", replacing: selection, family: .replace)
        case .mixClipboard, .overwriteClipboard:
            if clip.frameCount == 0 { insert(contents, at: 0, name: command.title, family: .clipboardCommand(command)); return }
            let source = clip, revision = waveformRevision
            let mixing = command == .mixClipboard
            runSelectionJob(title: command.title) { [weak self] in
                let inserted = try await Self.convert(contents, rate: source.sampleRate, channels: source.channelCount)
                let count = min(source.frameCount - start, inserted.frameCount)
                let interval = start..<(start + count)
                let replacement = mixing ? try await Self.mix(source.sliced(interval), with: inserted) : inserted
                try Task.checkCancellation()
                guard let self, waveformRevision == revision else { return }
                apply(replacement, range: interval, name: mixing ? "Mix" : "Overwrite", family: mixing ? .mix : .overwrite)
            }
        default: break
        }
    }

    @concurrent private static func mix(_ original: AudioClip, with addition: AudioClip) async throws -> AudioClip {
        try ChannelEditing.mix(original, with: addition)
    }

    private func updateCues(_ updated: [Int]) {
        var updatedClip = clip
        updatedClip.cueFrames = updated
        setCuePoints(updatedClip.cuePoints)
    }

    func editCue(at original: Int, to frame: Int, name: String) {
        guard !isBusy, clip.frameCount > 0, (0...clip.frameCount).contains(frame),
              frame == original || !cues.contains(frame) else { return }
        let retained = clip.cuePoints.filter { $0.frame != original }
        var cue = clip.cuePoints.first { $0.frame == original } ?? .init(frame: original, name: name)
        cue.frame = frame
        cue.name = name
        let movedLastMarker = navigation.lastAddedMarker == original ? frame : nil
        setCuePoints((retained + [cue]).sorted { $0.frame < $1.frame }, lastMarker: movedLastMarker)
    }

    func setCuePoints(_ updated: [AudioClip.Cue], action: String = "Set Marker", lastMarker: Int? = nil) {
        installCuePoints(updated, action: action, lastMarker: lastMarker ?? navigation.lastAddedMarker)
    }

    private func installCuePoints(_ updated: [AudioClip.Cue], action: String, lastMarker: Int?) {
        guard !dictation.active else { return }
        let old = clip.cuePoints
        guard old != updated else { return }
        let previousLastMarker = navigation.lastAddedMarker
        undoManager?.registerUndo(withTarget: self) { $0.installCuePoints(old, action: action, lastMarker: previousLastMarker) }
        undoManager?.setActionName(action)
        undoHistory?.recordEdit(in: undoManager)
        clip.cuePoints = updated
        cues = clip.cueFrames
        navigation.lastAddedMarker = lastMarker.flatMap { cues.contains($0) ? $0 : nil }
        onChange?(clip)
    }

    func installNamedRanges(_ ranges: [TimelineNamedRange], action: String) {
        let previous = clip.namedRanges
        guard previous != ranges else { return }
        undoManager?.registerUndo(withTarget: self) { $0.installNamedRanges(previous, action: action) }
        undoManager?.setActionName(action)
        undoHistory?.recordEdit(in: undoManager)
        clip.namedRanges = ranges
        onChange?(clip)
    }

    private func speed(_ key: String) -> Double {
        let saved = defaults.object(forKey: key) as? Double ?? 3
        return min(16, max(0.125, saved))
    }

    func zoom(length: Int) {
        let count = min(clip.frameCount, max(1, length))
        let center = zoomCentre
        let lower = min(clip.frameCount - count, max(0, center - count / 2))
        visibleRange = lower..<(lower + count)
        navigation.zoomAnchor = center
    }

    private func follow() {
        guard !navigation.isHoldingViewport else { return }
        visibleRange = FollowPlayhead.configured(defaults).viewport(visibleRange, position: position, duration: clip.frameCount,
                                                                   reversing: direction < 0, timeline: false)
    }

    private func delete(copy: Bool) {
        guard !selection.isEmpty else { return }
        do {
            let range = selection
            let state = speechState
            let removed = clip.sliced(range)
            let ripple = defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true
            let replacement = try AudioClip.silence(frames: ripple ? 0 : range.count,
                                                    sampleRate: clip.sampleRate, channels: clip.channelCount)
            var next = try clip.replacing(range, with: replacement)
            if !ripple { next.cuePoints = clip.cuePoints }
            let join = range.lowerBound
            let nextPosition = moving || range.contains(position) ? join : ((ripple && position >= range.upperBound) ? position - range.count : position)
            change(to: next, playhead: nextPosition, selected: join..<join, name: copy ? "Cut" : "Delete",
                   playbackEdit: .init(before: range, after: join..<(join + replacement.frameCount)), family: .deletion,
                   changedRange: join..<(join + replacement.frameCount))
            if copy { Self.clipboard = removed }
            speech.didDelete(state: state, frames: range.count, ripple: ripple)
        } catch { present(error) }
    }

    private func paste() {
        guard let insert = Self.clipboard else { return }
        self.insert(insert, at: selection.lowerBound, name: "Paste")
    }

    func insertRecording(_ take: AudioClip, at frame: Int, didRecord: ((Range<Int>) -> Void)? = nil) {
        if clip.frameCount == 0 {
            change(to: take, playhead: 0, selected: 0..<take.frameCount, name: "Record")
            if clip.sampleIdentity == take.sampleIdentity { didRecord?(0..<take.frameCount) }
            return
        }
        insert(take, at: frame, name: "Record", family: nil, didInsert: didRecord)
    }

    func awaitRecordingEdit() async {
        await operation?.value
    }

    private func insert(_ input: AudioClip, at frame: Int, name: String, replacing range: Range<Int>? = nil,
                        family: PostEditFamily? = .paste, didInsert: ((Range<Int>) -> Void)? = nil) {
        let interval = range ?? (frame..<frame)
        // An empty sound adopts the inserted clip's format. An existing sound defines the rate and
        // channel count for conversion.
        let rate = clip.frameCount == 0 ? input.sampleRate : clip.sampleRate
        let channels = clip.frameCount == 0 ? input.channelCount : clip.channelCount
        if input.sampleRate == rate, input.channelCount == channels {
            let revision = waveformRevision
            if clip.frameCount == 0 { change(to: input, playhead: 0, selected: 0..<input.frameCount, name: name, family: family) }
            else { apply(input, range: interval, name: name, family: family) }
            if waveformRevision != revision { didInsert?(selection) }
            return
        }
        let revision = waveformRevision
        runSelectionJob(title: name) { [weak self] in
            let converted = try await Self.convert(input, rate: rate, channels: channels)
            try Task.checkCancellation()
            guard let self, waveformRevision == revision else { return }
            apply(converted, range: interval, name: name, family: family)
            if waveformRevision != revision { didInsert?(selection) }
        }
    }

    @concurrent private static func convert(_ clip: AudioClip, rate: Double, channels: Int) async throws -> AudioClip {
        try clip.converted(toSampleRate: rate, channels: channels)
    }

    private func replaceWithSilence() {
        guard !selection.isEmpty else { return }
        do {
            var silent = try AudioClip.silence(frames: selection.count, sampleRate: clip.sampleRate, channels: clip.channelCount)
            silent.cuePoints = clip.sliced(selection).cuePoints
            apply(silent, range: selection, name: "Replace Selection with Silence", includingEndCue: true)
        } catch { present(error) }
    }

    private func apply(_ replacement: AudioClip, range: Range<Int>, name: String, includingEndCue: Bool = false,
                       family: PostEditFamily? = .effect) {
        do {
            if replacement.sampleRate != clip.sampleRate, range == 0..<clip.frameCount {
                // A whole-sound format conversion can change the sample count. Preserve the
                // playhead's relative position inside the converted clip.
                let ratio = Double(replacement.frameCount) / Double(max(1, clip.frameCount))
                change(to: replacement, playhead: Int((Double(position) * ratio).rounded()),
                       selected: 0..<replacement.frameCount, name: name, family: family)
                return
            }
            let updated = try clip.replacing(range, with: replacement, includingEndCue: includingEndCue)
            let end = range.lowerBound + replacement.frameCount
            change(to: updated, playhead: range.lowerBound, selected: range.lowerBound..<end, name: name, family: family)
        } catch { present(error) }
    }


    func runSelectionJob(title: String = "Process Audio", kind: DocumentActivity.Kind = .render, retry: (() -> Bool)? = nil,
                         completion: (@MainActor (Result<Void, any Error>) -> Void)? = nil,
                         _ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else {
            completion?(.failure(ToolFailure.problem("The document is busy.")))
            return
        }
        processing = true
        let row = ActivityLedger.shared.begin(kind, title, document: analysisDocument) { [weak self] in
            self?.operation?.cancel()
        }
        operation = Task { [weak self] in
            // A task can be cancelled before work starts. Its completion
            // belongs here, outside work, so waiting sheets always resume.
            let result: Result<Void, any Error>
            do {
                try Task.checkCancellation()
                try await work()
                row.finish(.completed, "Finished.")
                result = .success(())
            } catch {
                row.failed(error, recovery: "Check the audio and selection before trying again.", retry: retry)
                result = .failure(error)
            }
            self?.processing = false
            self?.operation = nil
            // Allow the completion to start another job. A sheet receiving
            // the error handles its own presentation.
            if let completion { completion(result) }
            else if case .failure(let error) = result, !(error is CancellationError) { self?.present(error) }
        }
    }

    func process(name: String, transform: @escaping @Sendable (AudioClip) async throws -> AudioClip) {
        guard !isBusy, !selection.isEmpty else { return }
        if let projectTarget { projectTarget.apply(name: name, transform: transform); return }
        let range = selection, source = clip, revision = waveformRevision, chosen = selectedChannels
        // Never retry into a different edit target. Reacquire the audio from the editor so
        // the activity history does not pin an old revision of a large recording.
        runSelectionJob(title: name, retry: { [weak self] in
            guard let self, !isBusy, revision == waveformRevision, selection == range, selectedChannels == chosen,
                  projectTarget == nil else { return false }
            process(name: name, transform: transform)
            return processing
        }) { [weak self] in
            // Render whole-channel selections directly. Route single-channel transforms through the
            // splice that preserves the other channels.
            if chosen.count == source.channelCount {
                let result = try await transform(source.sliced(range))
                try Task.checkCancellation()
                guard let self, revision == self.waveformRevision else { throw CancellationError() }
                self.apply(result, range: range, name: name, includingEndCue: true)
            } else {
                let edit = try await ChannelEditing.render(source, channels: chosen, range: range, transform: transform)
                try Task.checkCancellation()
                guard let self, revision == self.waveformRevision else { throw CancellationError() }
                self.change(to: edit.output, playhead: range.lowerBound, selected: edit.selected, name: name, family: .effect)
            }
        }
    }

    func change(to updated: AudioClip, playhead: Int, selected: Range<Int>, name: String,
                selectAllChannels: Bool = false, playbackEdit: PlaybackEdit? = nil, restoringChannels: IndexSet? = nil,
                family: PostEditFamily? = nil, changedRange: Range<Int>? = nil) {
        guard !dictation.active else { return }
        // Capture the edit location and view state together with the audio. Undo must restore the
        // working context as well as the samples.
        let previous = clip, oldPosition = audiblePosition, oldSelection = selection, oldView = visibleRange
        let oldChannels = navigation.channelScope
        let oldLastMarker = navigation.lastAddedMarker
        // Most edits select their result. Recover the replaced interval from
        // the length difference, including inserts with an empty old range.
        let oldCount = previous.frameCount - updated.frameCount + selected.count
        let splice = playbackEdit ?? (oldCount >= 0 && selected.lowerBound + oldCount <= previous.frameCount
            ? PlaybackEdit(before: selected.lowerBound..<(selected.lowerBound + oldCount), after: selected)
            : PlaybackEdit(before: 0..<previous.frameCount, after: 0..<updated.frameCount))
        undoManager?.registerUndo(withTarget: self) { target in
            // Restore the scope before scheduling any new audio. Otherwise
            // Undo can leave playback on the channels of the later edit.
            target.change(to: previous, playhead: oldPosition, selected: oldSelection, name: name,
                          selectAllChannels: oldChannels == nil, playbackEdit: splice.inverse, restoringChannels: oldChannels)
            target.visibleRange = oldView
            target.navigation.lastAddedMarker = oldLastMarker
        }
        undoManager?.setActionName(name)
        undoHistory?.recordEdit(in: undoManager)
        let frame = splice.map(oldPosition, limit: updated.frameCount)
        let finish = auditionSpan.map { splice.map($0.finish, limit: updated.frameCount) }
        let origin = playbackOrigin.map { splice.map($0, limit: updated.frameCount) }
        let adjustedStart = playbackStart.map { splice.map($0, limit: updated.frameCount) }
        let continuing = moving && audio.isRunning && playbackMotion == .normal && direction > 0 &&
            playingSequence == nil && auditionSource == nil && frame < (finish ?? updated.frameCount)
        if !continuing { halt(state: transportLabel == "Stopped" ? "Stopped" : "Paused") }
        clip = updated
        if selectAllChannels { navigation.channelScope = nil }
        else if let restoringChannels { navigation.channelScope = restoringChannels }
        // Resolve only after capturing the inverse splice and previous
        // transport state. Undo/redo supply an exact snapshot and no family.
        let destination = family?.resolve(defaults: defaults, previous: oldSelection, head: oldPosition,
            result: selected, position: playhead, duration: updated.frameCount, changed: changedRange)
        position = continuing ? frame : destination?.position ?? max(0, min(updated.frameCount, playhead))
        if continuing {
            boundary = finish ?? updated.frameCount
            let span = auditionSpan.map { PlaybackSpan(start: splice.map($0.start, limit: updated.frameCount), finish: boundary) }
            if (audio as? AudioTransport)?.updateWaveform(updated, shift: frame - oldPosition, until: boundary,
                                                         channels: playbackChannelScope) != true {
                // A drained queue or a format change requires a fresh player.
                startPlayback(rate: direction, at: frame, until: finish, sequence: nil, motion: .normal, source: nil)
            }
            if moving { playbackOrigin = origin; auditionSpan = span; playbackStart = adjustedStart }
        }
        select(destination?.selection ?? selected)
        cues = updated.cueFrames
        navigation.lastAddedMarker = nil
        if oldView == 0..<previous.frameCount || oldView.isEmpty { visibleRange = 0..<updated.frameCount }
        else { zoom(length: oldView.count) }
        waveformRevision &+= 1
        resetMeter()
        onChange?(clip)
    }

    func resetMeter() { meter.reset(); speech.resetMeterAnnouncements() }

    func warn(_ message: String, playback: Bool = false) {
        // A project passage uses a temporary waveform with no window.
        // Report failures in the project that owns the edit.
        if let session = projectTarget?.session {
            session.warn(message, playback: playback)
            return
        }
        if notices.add(message, playback: playback) { speech.warning(message, in: analysisDocument) }
    }

    func present(_ error: Error) {
        if let message = EditorNotices.description(error) { warn(message) }
    }
}
