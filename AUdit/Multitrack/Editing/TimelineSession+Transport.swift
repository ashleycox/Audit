import AppKit
import AVFAudio

enum TimelinePlaybackPurpose {
    case play, wind, previewCut(TimelineProject), previewCrossfade(TimelineProject), browserAudition(TimelineProject)
    case namedRange(TimelineProject, looping: Bool)
    case playheadAudition(at: Int), selectionNudge(at: Int)
    case rulerScrub(at: Int)

    var playheadAnchor: Int? {
        switch self {
        case .playheadAudition(let frame), .selectionNudge(let frame), .rulerScrub(let frame): frame
        default: nil
        }
    }

    var previewProject: TimelineProject? {
        switch self {
        case .previewCut(let project), .previewCrossfade(let project), .browserAudition(let project), .namedRange(let project, _): project
        case .play, .wind, .playheadAudition, .selectionNudge, .rulerScrub: nil
        }
    }

    func status(rate: Double) -> String {
        switch self {
        case .play, .playheadAudition, .selectionNudge: "Playing"
        case .rulerScrub: "Scrubbing"
        case .wind: rate < 0 ? "Rewinding" : "Fast-forwarding"
        case .previewCut: "Previewing cut"
        case .previewCrossfade: "Previewing crossfade"
        case .browserAudition: "Auditioning clip or marker"
        case .namedRange(_, let looping): looping ? "Looping named range" : "Auditioning named range"
        }
    }
}

extension TimelineSession {
    var previewingEdit: Bool { playbackPurpose.previewProject != nil }
    private var keepsPlayhead: Bool { playbackPurpose.playheadAnchor != nil || previewingEdit }
    var previewingCrossfade: Bool {
        guard status == "Preparing playback" || status == "Previewing crossfade" else { return false }
        if case .previewCrossfade = playbackPurpose { return true }
        return false
    }
    func currentPosition() -> Int { playing && !keepsPlayhead ? min(duration, max(0, transport.currentFrame)) : position }

    func halt(at capturedFrame: Int? = nil) {
        EditAuditions.shared.stop(for: self)
        pendingContinuation?.cancel()
        pendingContinuation = nil
        playsSequence = false
        auditionSpan = nil
        auditionPosition = nil
        playbackOrigin = nil
        speech.cancelSeek()
        pausedWinding.cancel()
        slowPlaybackHeld = false
        // Capture the audible frame before invalidating the transport clock. Anchored auditions
        // keep the editor playhead at the command's starting position.
        if playing && !keepsPlayhead { position = min(duration, max(0, capturedFrame ?? currentPosition())) }
        playbackPurpose = .play
        if playing || status == "Preparing playback" { status = "Paused" }
        playbackRequest?.cancel()
        playbackRequest = nil
        ticker?.cancel()
        ticker = nil
        forwardPlayback?.cancel()
        forwardPlayback = nil
        activeMeterRead = nil
        transport.stop()
        if playing {
            masterLevels = []
            trackLevels = [:]
            playbackPeakHold.stop()
        }
        playing = false
    }

    func play(_ velocity: Double, from frame: Int? = nil, until boundary: Int? = nil, purpose: TimelinePlaybackPurpose = .play,
              sequence: PlaybackSequence? = nil, returningTo origin: Int? = nil, scrub: ScrubGesture.Plan? = nil) {
        UndoHistoryWindows.stopAuditions()
        AnalysisWindows.stopAuditions()
        let anchor = purpose.playheadAnchor
        let previous = origin ?? anchor ?? currentPosition()
        let old = frame ?? previous
        halt(at: purpose.previewProject == nil ? (anchor ?? old) : nil)
        guard duration > 0, !busy else { return }
        let limit = boundary ?? (velocity > 0 ? duration : 0)
        // Unbounded forward Play at the project end restarts from zero. An explicitly bounded
        // audition keeps its requested endpoints.
        let start = velocity > 0 && old >= limit && boundary == nil ? 0 : old
        guard velocity > 0 ? start < limit : start > limit else { return }
        playbackPurpose = purpose
        playsSequence = sequence != nil
        holdsTimelineViewport = false
        playbackOrigin = previous
        if keepsPlayhead { meterRead?.cancel() }
        let selectionPass = purpose.previewProject == nil && purpose.playheadAnchor == nil && velocity > 0 &&
            start == selection.lowerBound && boundary == selection.upperBound
        let snapshot = purpose.previewProject ?? project
        let profiles = TimelineMeterProfiles(defaults)
        let ready = previewingEdit || cachedPlayback?.profiles != profiles ? nil : cachedPlayback
        let frozen = cachedPlayback?.frozen ?? frozenTracks, recent = recentAudio
        let availability = pluginCheck
        auditionSpan = boundary.map { PlaybackSpan(start: start, finish: $0) }
        if keepsPlayhead {
            // The proposed cut uses a different timeline from the editor.
            switch purpose {
            case .previewCut: break
            default: auditionPosition = start
            }
        }
        speed = velocity
        if !previewingEdit { position = anchor ?? start }
        status = "Preparing playback"
        playbackRequest = WorkingFolders.task(in: defaults) { [weak self] in
            do {
                let missing = try await availability?.value ?? []
                try Task.checkCancellation()
                let snapshot = snapshot.playbackSnapshot(omitting: missing)
                let direct: TimelineForwardPlayback?
                // A new forward-only stream can advance processor histories as it plays. Reverse
                // playback and sequences that revisit source ranges need seekable output.
                if ready == nil, velocity > 0, sequence == nil { direct = try await TimelineForwardPlayback.prepare(snapshot, profiles: profiles) } else { direct = nil }
                let readMeters: @Sendable (Int) -> TimelinePlaybackSource.Levels
                if let direct {
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.forwardPlayback = direct
                    if let scrub { (self.transport as? AudioTransport)?.prepareScrub(scrub) }
                    try self.transport.start(sampleRate: snapshot.sampleRate, channels: 2, at: start, rate: velocity, until: boundary ?? Int.max, sequence: nil) { buffer, range, _ in
                        try direct.fill(buffer, within: range)
                    }
                    readMeters = direct.cachedLevels(at:)
                } else {
                    let source: TimelinePlaybackSource
                    if let ready { source = ready }
                    else { source = try await TimelinePlaybackSource.prepare(snapshot, reusing: frozen, recent: recent, profiles: profiles) }
                    try Task.checkCancellation()
                    guard let self else { return }
                    // Keep the prepared source for later playback only while it still belongs to
                    // this editing and plug-in context.
                    if !self.previewingEdit, self.pluginCheck == availability {
                        self.cachedPlayback = source
                        self.frozenTracks.removeAll()
                        self.recentAudio = nil
                    }
                    let audioEnd = velocity > 0 ? min(boundary ?? source.frameCount, source.frameCount) : limit
                    if let scrub { (self.transport as? AudioTransport)?.prepareScrub(scrub) }
                    try self.transport.start(sampleRate: snapshot.sampleRate, channels: 2, at: start, rate: velocity, until: audioEnd, sequence: sequence) { buffer, range, offset in
                        if let sequence { return try source.fill(buffer, sequence: sequence, offset: offset) }
                        return try source.fill(buffer, within: range)
                    }
                    readMeters = source.cachedLevels(at:)
                }
                guard let self else { return }
                self.notices.playbackResumed()
                self.playing = true
                self.activeMeterRead = readMeters
                self.status = self.playbackPurpose.status(rate: velocity)
                self.ticker = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                        guard let self else { return }
                        if !self.transport.isRunning {
                            let interrupted = self.transport.interrupted
                            let message = self.transport.interruptionMessage
                            let destination = selectionPass ? PlaybackRules(self.defaults).selectionDestination(
                                start: start, finish: limit, origin: previous
                            ) : limit
                            self.halt(at: interrupted ? self.position : destination)
                            if interrupted {
                                self.reportPlaybackError(message ?? "The audio output stopped. Check the output device and play again.", purpose: purpose)
                            }
                            return
                        }
                        // Use the audible clock for both the playhead and meter bin. The producer
                        // works ahead of the device and can already have rendered a later block.
                        let audibleFrame = self.transport.currentFrame
                        self.refreshPlayback(at: audibleFrame, levels: readMeters(audibleFrame), profiles: profiles,
                                             time: ProcessInfo.processInfo.systemUptime)
                    }
                }
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                self?.halt()
                self?.status = "Stopped"
                self?.reportPlaybackError(OperationIssue(error, context: .playback).explanation, purpose: purpose)
            }
        }
    }

    /// Apply one reading from the audible clock. Meter hold times use the UI
    /// clock, independent of transport speed and jumps in the project timeline.
    func refreshPlayback(at audibleFrame: Int, levels: TimelineMeterLevels,
                         profiles: TimelineMeterProfiles, time: TimeInterval) {
        masterLevels = levels.master
        trackLevels = levels.tracks
        if !levels.master.isEmpty || !levels.tracks.isEmpty {
            playbackPeakHold.update(levels, at: time, profiles: profiles)
        }
        if !timelineRulerScrubbing, let peak = levels.master.max() {
            speech.reportMeter(peak: levels.masterOverloads.isEmpty ? 0 : 1, name: "Master output",
                               state: speechState, reading: profiles.master.label(peak))
        }
        if !keepsPlayhead {
            position = min(duration, max(0, audibleFrame))
            follow()
        } else if auditionPosition != nil {
            auditionPosition = min(duration, max(0, audibleFrame))
        }
    }

    func seek(_ frame: Int, input: EditorSpeech.SeekInput = .discrete, announce: Bool = true) {
        let frame = min(duration, max(0, frame))
        holdsTimelineViewport = false
        if pausedWinding.isHolding || slowPlaybackHeld || keepsPlayhead { halt() }
        if playing || status == "Preparing playback" {
            let span = auditionSpan
            let full = PlaybackSpan(start: speed > 0 ? 0 : duration, finish: speed > 0 ? duration : 0)
            // Retain the audition's original stop frame when seeking within it. If the seek crosses
            // that boundary, stop and place the cursor without resuming.
            if (span ?? full).canResume(at: frame) {
                play(speed, from: frame, until: span?.finish, purpose: playbackPurpose, returningTo: playbackOrigin)
                auditionSpan = span
            } else {
                halt(at: frame)
                position = frame
            }
        } else { position = frame }
        if announce { speech.didSeek(frame: frame, rate: rate, input: input, state: speechState) }
        follow()
    }

    func zoom(_ count: Int) {
        let length = min(duration, max(1, count))
        let start = max(0, min(duration - length, position - length / 2))
        setTimelineViewport(start..<(start + length))
    }

    var timelineRulerScrubbing: Bool {
        if case .rulerScrub = playbackPurpose { true } else { false }
    }

    func scrubTimelineRuler(at frame: Int, plan: ScrubGesture.Plan? = nil) {
        guard canSeekTimelineRuler, editingAvailable,
              timelineRulerScrubbing || !playing && status != "Preparing playback" else { return }
        var gesture = ScrubGesture(defaults)
        guard let next = plan ?? (rulerScrubEnabled ? gesture.plan(at: frame, time: 0, rate: rate, duration: duration) : nil) else { return }
        if timelineRulerScrubbing, next.continuous {
            if status == "Preparing playback", speed.sign == next.speed.sign { return }
            if (transport as? AudioTransport)?.adjustScrub(next, tolerance: Int(rate * 0.12)) == true { return }
        }
        play(next.speed, from: next.start, until: next.finish, purpose: .rulerScrub(at: frame), scrub: next)
    }

    func stopTimelineRulerScrub() {
        if timelineRulerScrubbing { halt() }
    }

    private func follow() {
        guard !holdsTimelineViewport else { return }
        visibleRange = FollowPlayhead.configured(defaults).viewport(visibleRange, position: position, duration: duration, reversing: speed < 0, timeline: true)
    }

    func releaseSlowPlayback(at hostTime: UInt64?) {
        guard slowPlaybackHeld else { return }
        halt(at: playing ? hostTime.map { transport.frame(atHostTime: $0) } : nil)
        follow()
    }

    @discardableResult func perform(_ command: EditorCommand) -> Bool { perform(command, at: nil) }

    @discardableResult func perform(_ command: EditorCommand, at hostTime: UInt64?, inputEvent: NSEvent? = nil,
                                    holdingSlowPlayback: Bool = false) -> Bool {
        if command == .toggleInspector || command == .selectionDetails || command == .showTrackStatus {
            guard canPerform(command) else { return false }
            SelectionEndsTarget.project(self).performInspectorCommand(command)
            return true
        }
        if command == .toggleSelectionControls || command == .toggleTransportControls || command == .restoreVisibleControls {
            SelectionEndsTarget.project(self).toggleWindowControl(command)
            return true
        }
        if command == .audioClipboards {
            guard canPerform(command) else { return false }
            ClipboardSlots.show(.project(self))
            return true
        }
        if command == .compareEdit {
            guard canPerform(command) else { return false }
            showsEditComparison.toggle()
            return true
        }
        if let available = canPerformTimelineViewCommand(command) {
            guard available else { return false }
            switch command {
            case .toggleMixer: toggleMixer()
            case .toggleProjectOverview: panels.overview.toggle()
            case .toggleAutomationLane:
                guard let id = preferredTimelineLane else { return false }
                toggleAutomationLane(id)
            case .toggleTimelineTrackHeaders: trackHeadersVisible.toggle()
            case .configureTimelineTrackHeaders: trackDialog = .headerControls
            case .toggleTimelineRulerScrub:
                rulerScrubEnabled.toggle()
                if !rulerScrubEnabled { stopTimelineRulerScrub() }
            case .increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight:
                guard let id = preferredTimelineLane else { return false }
                return performTrackMenuCommand(command, trackID: id)
            case .previousZoom:
                if let previousTimelineViewport { setTimelineViewport(previousTimelineViewport) }
            case .scrollBackward, .scrollForward: scrollTimelineViewport(forward: command == .scrollForward)
            default: return false
            }
            return true
        }
        if command == .browseClipsAndCues { return openBrowser() }
        if command == .selectOnlyFocusedTrack || command == .toggleFocusedTrack {
            return preferredTimelineLane.map { performTrackMenuCommand(command, trackID: $0) } == true
        }
        if AnalysisWindows.commands.contains(command), let analysisDocument {
            return AnalysisWindows.perform(command, document: analysisDocument)
        }
        if command == .readEditTarget { guard canPerform(command) else { return false }; readEditTarget(); return true }
        if captureStarting {
            if command == .readTrack, canPerform(command) { readTracks(); return true }
            guard command == .stop || command == .stopRecording else { return false }
            cancelRecordingStart()
            return true
        }
        if recording || checkingInputs {
            guard canPerform(command) else { return false }
            switch command {
            case .record: if recording { finishRecording() } else { startRecording() }
            case .stop, .stopRecording: if recording { finishRecording() } else { endInputCheck() }
            case .readTrack, .readLevels: readTracks()
            case .readPosition: speech.read("Playhead", frames: position, rate: rate)
            default: return false
            }
            return true
        }
        // Use a hardware or key event timestamp when available so bracket and navigation commands
        // target the audio heard when the event occurred.
        let hostTime = hostTime ?? inputEvent.flatMap { event in
            event.type == .keyDown ? AVAudioTime.hostTime(forSeconds: event.timestamp) : nil
        }
        let frame: Int
        if playing, !keepsPlayhead, let hostTime { frame = min(duration, max(0, transport.frame(atHostTime: hostTime))) }
        else { frame = currentPosition() }
        guard canPerform(command, at: frame) else { return false }
        if let navigation = CueNavigation(command),
           let range = navigation.selection(from: selection, duration: duration, sortedCues: cueIndex.frames) {
            selection = range
            return true
        }
        let step = NavigationDistance.seek.frames(visible: visibleRange.count, rate: rate, defaults: defaults)
        let seekInput = EditorSpeech.SeekInput(keyDown: inputEvent)
        if command.edgeDistance != nil {
            return nudgeSelection(command, visibleFrames: visibleRange.count)
        }
        if let interval = command.timeSeek {
            seek(interval.destination(from: frame, end: duration, rate: rate, forward: command == interval.forward), input: seekInput)
            return true
        }
        if let gain = command.masterGainDB {
            setMasterGain(gain)
            return true
        }
        if performTrackCommand(command) || performPassageCommand(command) { return true }
        switch command {
        case .splitAtPlayhead: return split(at: frame, on: selectedTracks)
        case .manageTakes: openTakes()
        case .recordTake: startRecording(intoLanes: true)
        case .play: play(1, from: frame, returningTo: frame)
        case .playPause: if playing || status == "Preparing playback" { halt(at: frame); status = "Paused" } else { play(1, from: frame) }
        case .pause: halt(at: frame); status = "Paused"
        case .stop:
            let target = PlaybackRules(defaults).stop == .start && !keepsPlayhead ? auditionSpan?.start ?? playbackOrigin : nil
            halt(at: target ?? frame)
            if let target { position = min(duration, max(0, target)); follow() }
            status = "Stopped"
        case .stopAndReturn:
            guard let playbackOrigin else { return false }
            halt(at: playbackOrigin)
            position = playbackOrigin
            status = "Stopped"
            follow()
            speech.didSeek(frame: position, rate: rate, input: .discrete, state: speechState)
        case .rewind, .fastForward:
            let value = defaults.object(forKey: command == .rewind ? "rewindSpeed" : "fastForwardSpeed") as? Double ?? 3
            let speed = min(16, max(0.125, value))
            let velocity = command == .rewind ? -speed : speed
            switch pausedWinding.action(isPaused: status == "Paused", event: inputEvent, forward: velocity > 0,
                                         frame: frame, end: duration, step: step) {
            case .continuous:
                play(velocity, from: frame, purpose: .wind, returningTo: frame)
            case .step(let target):
                halt(at: frame)
                seek(target)
            case .audition(let target):
                play(velocity, from: frame, until: target, purpose: .wind, returningTo: frame)
            case .hold(let event, let end):
                play(velocity, from: frame, until: end, purpose: .wind, returningTo: frame)
                if status == "Preparing playback" {
                    pausedWinding.track(event) { [weak self] hostTime in
                        guard let self else { return }
                        halt(at: hostTime.map { transport.frame(atHostTime: $0) })
                    }
                }
            }
        case .playSlowForward, .playSlowBackward:
            play(command == .playSlowForward ? 0.5 : -0.5, from: frame, returningTo: frame)
            slowPlaybackHeld = holdingSlowPlayback && status == "Preparing playback"
        case .skipBackward, .skipForward:
            let distance = NavigationDistance.skip.frames(visible: visibleRange.count, rate: rate, defaults: defaults)
            seek(command == .skipForward ? frame + min(duration - frame, distance) : max(0, frame - distance), input: seekInput)
        case .seekBackward: seek(max(0, frame - step), input: seekInput)
        case .seekForward: seek(frame + min(step, duration - frame), input: seekInput)
        case .jumpToStart: seek(selection.lowerBound, input: seekInput)
        case .jumpToFinish: seek(selection.upperBound, input: seekInput)
        case .jumpToBeginning: seek(0, input: seekInput)
        case .jumpToEnd: seek(duration, input: seekInput)
        case .markStart:
            selection = frame..<(frame > selection.upperBound ? duration : selection.upperBound)
            speech.didMark(start: true, frame: frame, rate: rate, state: speechState)
        case .markFinish:
            selection = (frame < selection.lowerBound ? 0 : selection.lowerBound)..<frame
            speech.didMark(start: false, frame: frame, rate: rate, state: speechState)
        case .playSelection: if !selection.isEmpty { play(1, from: selection.lowerBound, until: selection.upperBound, returningTo: frame) }
        case .playBeforePlayhead, .playAfterPlayhead, .playAroundPlayhead:
            let range = PlaybackSpan.playheadAudition(command, at: frame, end: duration, rate: rate)
            if !range.isEmpty { play(1, from: range.lowerBound, until: range.upperBound, purpose: .playheadAudition(at: frame)) }
        case .previewCut, .previewCutAllTracks: previewCut(allTracks: command == .previewCutAllTracks)
        case .measureCut, .measureCutAllTracks: openCutMeasurements(allTracks: command == .measureCutAllTracks)
        case .playFromFinish: play(1, from: selection.upperBound, returningTo: frame)
        case .previewStart, .previewFinish:
            let end = command == .previewStart ? selection.lowerBound : selection.upperBound
            if end > 0 { play(1, from: max(0, end - Int(rate * TransportPreferences.seconds("markerPreviewSeconds", fallback: 3))), until: end, returningTo: frame) }
        case .goToTime, .setSelection:
            guard canPerform(command) else { return false }
            navigationDialog = command == .goToTime ? .position : .selection
        case .selectionEnds: navigationDialog = .selectionEnds
        case .saveNamedRange: navigationDialog = .nameRange(selection)
        case .browseNamedRanges: navigationDialog = .namedRanges
        case .selectAll: selection = 0..<duration
        case .copy: copyRange(all: false, removing: false)
        case .cut, .cutAllTracks: copyRange(all: command == .cutAllTracks, removing: true)
        case .deleteSelection, .deleteAllTracks: deleteRange(all: command == .deleteAllTracks, action: "Delete")
        case .paste: pasteRange(at: frame)
        case .trim: trimToSelection()
        case .mute: deleteRange(all: false, action: "Silence Selection", silence: true)
        case .undo: if editingAvailable { undoManager?.undo() }
        case .redo: if editingAvailable { undoManager?.redo() }
        case .zoomIn: zoom(max(1, visibleRange.count / 2))
        case .zoomOut: zoom(visibleRange.count + min(duration - visibleRange.count, visibleRange.count))
        case .zoomAll: setTimelineViewport(0..<duration)
        case .zoomSelection: setTimelineViewport(selection)
        case .previousClip, .nextClip, .readClipAtPlayhead, .selectClipRange: return navigateClip(command, at: frame)
        case .clipSettings: return openClipSettings(at: frame)
        case .alignClipStartToPlayhead: return alignClipStart(to: frame)
        case .moveClipToTrack:
            guard let (track, clip) = selectedClipForTrackMove() else { return false }
            trackDialog = .moveClipToTrack(source: track.id, clip: clip)
        case .effectsRack:
            guard let target = ClipEditTarget(self, at: frame) else { return false }
            halt()
            RackEditor(audio: target.asset, defaults: defaults, target: target).show()
        case .alignRecording, .restoreSpeed:
            guard let target = ClipEditTarget(self, at: frame) else { return false }
            halt()
            TimingEditor(command: command, source: target.clip, defaults: defaults, clip: target).show(defaults: defaults)
        case .exportTimeline: InterchangeWindow(project, defaults: defaults).show(in: NSApp.mainWindow)
        case .linkTrackMoves, .unlinkTrackMoves: groupSelection(command == .linkTrackMoves)
        case .checkProjectPlugins: checkPlugins(force: true)
        case .projectSettings: showProjectSettings()
        case .importAudioIntoTrack: return chooseAudioForTrack(at: frame)
        case .crossfadeAtCut: return openCrossfade(at: frame)
        case .readTrack: readTracks()
        case .readLevels: readPlaybackLevels()
        case .resetMeterPeaks:
            playbackPeakHold.reset()
            speech.resetMeterAnnouncements()
        case .readStart: speech.read("Selection start", frames: selection.lowerBound, rate: rate)
        case .readFinish: speech.read("Selection finish", frames: selection.upperBound, rate: rate)
        case .readLength: speech.read("Selection length", frames: selection.count, rate: rate, contextFrame: selection.lowerBound)
        case .readPosition: speech.read("Playhead", frames: frame, rate: rate)
        case .setupRecording: return showRecordingSetup()
        case .record:
            if canCheckArmedInputs { startRecording() }
            else { return showRecordingSetup() }
        default: return false
        }
        return true
    }
}

extension TimelineSession {
    private func previewCut(allTracks: Bool) {
        var edited = project
        let ripple = closesGapAfterDelete
        do {
            try edited.delete(selection, in: targets(all: allTracks), closeGap: ripple)
            let end = edited.duration
            let start = min(selection.lowerBound, end)
            let finish = ripple ? start : min(selection.upperBound, end)
            playEditPreview(.previewCut(edited), around: start..<finish)
        } catch { errorMessage = error.localizedDescription }
    }

    func playEditPreview(_ purpose: TimelinePlaybackPurpose, around range: Range<Int>) {
        let context = TransportPreferences.cutPreviewFrames(rate: rate, defaults: defaults)
        // Effects can ring out beyond the last region. Playback ends at the measured tail.
        play(1, from: range.lowerBound - min(range.lowerBound, context.before),
             until: range.upperBound + min(Int.max - range.upperBound, context.after), purpose: purpose)
    }

    private func reportPlaybackError(_ message: String, purpose: TimelinePlaybackPurpose) {
        if case .previewCrossfade = purpose { crossfadePreviewError = message }
        else { warn(message, playback: true) }
    }

    private func readPlaybackLevels() {
        // The readout may need to prepare playback off the main actor. Measure the captured project
        // and frame, then compare revisions before speaking.
        let profiles = TimelineMeterProfiles(defaults)
        let snapshot = project, time = position, revision = self.revision
        let ready = cachedPlayback?.profiles == profiles ? cachedPlayback : nil
        let frozen = cachedPlayback?.frozen ?? frozenTracks, recent = recentAudio, check = pluginCheck
        let tracks = snapshot.tracks.filter { selectedTracks.contains($0.id) }
        meterRead?.cancel()
        if keepsPlayhead && !playing { speech.speak(status); return }
        if playing, let activeMeterRead {
            speakPlaybackLevels(activeMeterRead(transport.currentFrame), tracks: tracks, profiles: playbackPeakHold.profiles)
            return
        }
        meterRead = WorkingFolders.task(in: defaults) { [weak self] in
            do {
                let source: TimelinePlaybackSource
                if let ready { source = ready }
                else {
                    let unavailable = try await check?.value ?? []
                    try Task.checkCancellation()
                    let project = snapshot.playbackSnapshot(omitting: unavailable)
                    if let forward = try await TimelineForwardPlayback.prepare(project, profiles: profiles) {
                        defer { forward.cancel() }
                        let levels = try await forward.levels(at: min(time, max(0, project.duration - 1)), in: project)
                        try Task.checkCancellation()
                        guard let self, revision == self.revision else { return }
                        speakPlaybackLevels(levels, tracks: tracks, profiles: profiles)
                        return
                    }
                    source = try await TimelinePlaybackSource.prepare(project, reusing: frozen, recent: recent, profiles: profiles)
                }
                try Task.checkCancellation()
                let levels = try await source.levels(at: min(time, max(0, source.frameCount - 1)))
                try Task.checkCancellation()
                guard let self, revision == self.revision else { return }
                if check == pluginCheck { cachedPlayback = source; frozenTracks.removeAll(); recentAudio = nil }
                speakPlaybackLevels(levels, tracks: tracks, profiles: profiles)
            } catch is CancellationError {} catch {
                if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
            }
        }
    }

    private func speakPlaybackLevels(_ levels: TimelineMeterLevels, tracks: [TimelineTrack], profiles: TimelineMeterProfiles) {
        var fields = levels.master.enumerated().map { side, value in
            let name = side == 0 ? "Master left" : "Master right"
            return "\(name), \(profiles.master.measurementName), \(profiles.master.label(value))"
                + (levels.masterOverloads.contains(side) ? ", clipped" : "")
        }
        for track in tracks {
            fields.append("\(trackNames[track]), \(profiles.track.measurementName), \(profiles.track.label(levels.tracks[track.id] ?? 0))"
                          + (levels.trackOverloads.contains(track.id) ? ", clipped" : ""))
        }
        speech.speak(fields.joined(separator: ". "))
    }

    private func readTracks() {
        let plan = displayedRecordingPlan
        let descriptions = recordingReadTargets.map { track in
            var fields = [trackNames[track], "\(track.regions.count) clips", "Gain \(track.gainDB.formatted()) decibels"]
            if track.muted { fields.append("muted") }
            if track.solo { fields.append("solo") }
            if track.armed {
                fields.append("armed")
                if plan.routes[track.id] == nil {
                    if plan.skipsTracks { fields.append(recording ? "skipped in this take" : "will skip") }
                    else { fields.append("check recording input") }
                }
            }
            if !captureStarting, let value = trackLevels[track.id] {
                let input = recording || checkingInputs
                let profile = input ? playbackPeakHold.input.current.profile : playbackPeakHold.profiles.track
                fields.append("\(input ? "Input" : "Track") \(profile.measurementName) \(profile.label(value))")
            }
            return fields.joined(separator: ", ")
        }
        speech.speak(descriptions.joined(separator: ". "))
    }
}
