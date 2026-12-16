import Foundation
import Observation

enum NavigationDialog: Hashable, Identifiable {
    case generator(GeneratorAction), textToSpeech
    case selectionEnds
    case position, selection, previewRange, cutMeasurements, zoom, channels, mixToMono, crossfade, blend, silence, findAudio, autoCues
    case cue(Int), renameLastMarker(Int), waveformMarkers, markerSelection
    case nameRange(Range<Int>), namedRanges
    case spectrogramInspector, spectrogramChannel, spectralSelection, spectralAttenuation
    var id: Self { self }
}

@MainActor @Observable final class EditorNavigationState {
    var storedSelection: Range<Int>?
    var previousSelection: Range<Int>?
    var previousZoom: Range<Int>?
    var previousView: WaveformZoom?
    var fitView: (selection: Range<Int>, revision: UInt64, view: WaveformZoom)?
    var zoomAnchor: Int?
    var waveformPixels = 800
    var markGroup: WaveformMarkGroup?
    var findingOffset: (revision: UInt64, original: Range<Int>, display: Range<Int>)?
    var pointerFrame: Int?
    var pointerRange: (frames: Range<Int>, revision: UInt64)?
    var isPreviewRangeToolActive = false
    var previewDragRange: Range<Int>?
    var channelScope: IndexSet?
    var waveformWidth = 800
    var isHoldingViewport = false
    @ObservationIgnored var viewportGesture: (id: UUID, snapshot: WaveformViewportSnapshot)?
    var isDraggingSelection = false
    var snappedSelectionMarker: Int?
    var snapLabel: String?
    var amplitudeScale = 1.0
    var activePlayCommand: EditorCommand?
    var normalRate = 1.0
    var preserveSpeechPitch = false
    var lastMatch: (revision: UInt64, frame: Int)?
    var lastAddedMarker: Int?
    var searchNotice: String?
    var dialog: NavigationDialog?
    var cutMeasurement: PreviewMeasurementView.Work?
    var showSpectrogram = false
    var spectrogramProbe: (clip: UUID, probe: SpectrogramProbe)?
    var spectrogramChannel: Int?
    var spectrogramHeight: CGFloat?
    @ObservationIgnored var spectrogramLayout: SpectrogramSplitLayout?
    var spectralSelection: (clip: UUID, selection: SpectralSelection)?
}

extension EditorCommand {
    static let additionalNavigationCommands: [EditorCommand] = [
        .selectChannels, .allChannels, .toggleLeft, .toggleRight, .editCue, .previousCueRange, .trimSilence, .crossfadeClipboard,
        .playOne, .playTwo, .playThree, .playFromPointer, .goToTime, .setSelection, .selectView, .previousSelection, .storeSelection, .recallSelection,
        .pageBackward, .pageForward, .scrollBackward, .scrollForward, .nudgeStartEarlier, .nudgeStartLater,
        .nudgeFinishEarlier, .nudgeFinishLater, .startToBeginning, .startToFinish, .finishToStart, .finishToEnd,
        .cueAtStart, .cueAtFinish, .startToNextCue, .startToPreviousCue, .finishToNextCue, .finishToPreviousCue, .nextCueRange,
        .zoomTenToOne, .zoomOneToOne, .zoomOneSecond, .zoomTenSeconds, .zoomOneMinute, .zoomOneHour,
        .previousZoom, .specifyZoom, .userZoom, .verticalZoomIn, .verticalZoomOut, .verticalZoomAll,
        .speedSlower, .speedNormal, .speedFaster, .preserveSpeechPitch
    ]
}

extension EditorSession {
    @discardableResult func performNavigation(_ command: EditorCommand, seekInput: EditorSpeech.SeekInput = .discrete) -> Bool {
        let start = selection.lowerBound, finish = selection.upperBound, end = clip.frameCount
        if let navigation = CueNavigation(command) {
            if let newRange = navigation.selection(from: selection, duration: end, sortedCues: cues) { select(newRange) }
            return true
        }
        if command.edgeDistance != nil {
            nudgeSelection(command, visibleFrames: visibleRange.count)
            return true
        }
        switch command {
        case .snapStartToZeroCrossing, .snapFinishToZeroCrossing, .snapBothBracketsToZeroCrossings:
            snapSelection(toZeroCrossings: command)
        case .playOne, .playTwo, .playThree:
            // Repeat the active playback command to stop its audition. Each command owns its own
            // playback mode.
            if navigation.activePlayCommand == command {
                stopByUser(at: position)
                return true
            }
            do {
                let sequence = try playbackSequence(for: command)
                if let first = sequence.ranges.first, let last = sequence.ranges.last {
                    play(rate: navigation.normalRate, from: first.lowerBound, until: last.upperBound, sequence: sequence)
                    if transportLabel != "Paused" && transportLabel != "Stopped" { navigation.activePlayCommand = command }
                }
            } catch { present(error) }
        case .playFromPointer:
            if let frame = navigation.pointerFrame, clip.frameCount > 0 { play(rate: navigation.normalRate, from: min(frame, end - 1)) }
        case .playPointerRange, .zoomPointerRange:
            guard let range = previewRange, !range.isEmpty else { return false }
            if command == .zoomPointerRange { setVisibleRange(range) }
            else { play(rate: navigation.normalRate, from: range.lowerBound, until: range.upperBound) }
        case .setPreviewRange: navigation.dialog = .previewRange
        case .togglePreviewRangeTool: navigation.isPreviewRangeToolActive.toggle()
        case .toggleSpectrogram: navigation.showSpectrogram.toggle()
        case .inspectSpectrogram: navigation.dialog = .spectrogramInspector
        case .chooseSpectrogramChannel: navigation.dialog = .spectrogramChannel
        case .increaseSpectrogramHeight, .decreaseSpectrogramHeight:
            if let layout = navigation.spectrogramLayout {
                setSpectrogramHeight(layout.height(for: navigation.spectrogramHeight) + (command == .increaseSpectrogramHeight ? 24 : -24))
            }
        case .resetSpectrogramHeight: navigation.spectrogramHeight = nil
        case .setSpectralSelection: navigation.dialog = .spectralSelection
        case .clearSpectralSelection: navigation.spectralSelection = nil
        case .attenuateSpectralSelection: navigation.dialog = .spectralAttenuation
        case .markPreviewStart:
            setPreviewRange(position..<max(position, previewRange?.upperBound ?? position))
            speech.speak(speech.positionText("Preview start", frame: position, rate: clip.sampleRate))
        case .markPreviewFinish:
            setPreviewRange(min(position, previewRange?.lowerBound ?? position)..<position)
            speech.speak(speech.positionText("Preview finish", frame: position, rate: clip.sampleRate))
        case .clearPreviewRange: navigation.pointerRange = nil
        case .skipBackward, .skipForward:
            let step = NavigationDistance.skip.frames(visible: visibleRange.count, rate: clip.sampleRate, defaults: defaults)
            seek(to: command == .skipForward ? position + min(end - position, step) : max(0, position - step), input: seekInput)
        case .insertSilence: navigation.dialog = .silence
        case .findAudio: navigation.dialog = .findAudio
        case .autoCue: navigation.dialog = .autoCues
        case .editCue: navigation.dialog = .cue(position)
        case .renameLastMarker:
            if let marker = navigation.lastAddedMarker, canUseMarker(at: marker) { navigation.dialog = .renameLastMarker(marker) }
        case .previousMarker, .nextMarker:
            if let marker = adjacentMarker(to: position, forward: command == .nextMarker) { goToMarker(at: marker) }
        case .auditionAroundMarker:
            if let marker = nearestMarker(to: position, within: clip.frameCount) { auditionAroundMarker(at: marker) }
        case .cycleWaveformMark: chooseMark(near: position)
        case .browseWaveformMarkers: navigation.dialog = .waveformMarkers
        case .selectBetweenMarkers: navigation.dialog = .markerSelection
        case .trimBeginning: trimMarkers(beginning: true, end: false, name: command.title)
        case .trimEnd: trimMarkers(beginning: false, end: true, name: command.title)
        case .blendMarker: halt(); navigation.dialog = .blend
        case .trimSilence: EffectWindows.show(.catalog(.trimSilence), editor: self)
        case .crossfadeClipboard:
            if Self.clipboard != nil, !selection.isEmpty { navigation.dialog = .crossfade }
        case .goToTime: navigation.dialog = .position
        case .setSelection: navigation.dialog = .selection
        case .saveNamedRange: navigation.dialog = .nameRange(selection)
        case .browseNamedRanges: navigation.dialog = .namedRanges
        case .selectionEnds: navigation.dialog = .selectionEnds
        case .specifyZoom: navigation.dialog = .zoom
        case .selectView: select(visibleRange)
        case .storeSelection: navigation.storedSelection = selection
        case .recallSelection:
            if let range = navigation.storedSelection { select(range) }
        case .previousSelection:
            if let range = navigation.previousSelection { select(range) }
        case .pageBackward: seek(to: max(0, position - visibleRange.count), input: seekInput)
        case .pageForward: seek(to: min(end, position + visibleRange.count), input: seekInput)
        // Scrolling changes only the viewport. Page commands above seek the playhead by the current
        // viewport length.
        case .scrollBackward, .scrollForward:
            let delta = max(1, visibleRange.count / 2)
            let movement = command == .scrollBackward ? -min(visibleRange.lowerBound, delta) : min(end - visibleRange.upperBound, delta)
            setViewportByUser((visibleRange.lowerBound + movement)..<(visibleRange.upperBound + movement))
        case .startToBeginning: select(0..<finish)
        case .startToFinish: select(finish..<finish)
        case .finishToStart: select(start..<start)
        case .finishToEnd: select(start..<end)
        case .cueAtStart, .cueAtFinish:
            let frame = command == .cueAtStart ? start : finish
            addMarker(at: frame)
        case .zoomTenToOne: zoom(length: max(1, navigation.waveformPixels / 10))
        case .zoomOneToOne: zoom(length: navigation.waveformPixels)
        case .zoomOneSecond: zoom(seconds: 1)
        case .zoomTenSeconds: zoom(seconds: 10)
        case .zoomOneMinute: zoom(seconds: 60)
        case .zoomOneHour: zoom(seconds: 3_600)
        case .userZoom: zoom(seconds: defaults.object(forKey: "customZoomSeconds") as? Double ?? 5)
        case .previousZoom: restorePreviousZoom()
        case .verticalZoomAll: changeAmplitude(to: 1)
        case .verticalZoomIn: changeAmplitude(to: navigation.amplitudeScale * 2)
        case .verticalZoomOut: changeAmplitude(to: navigation.amplitudeScale / 2)
        case .preserveSpeechPitch:
            navigation.preserveSpeechPitch.toggle()
            if navigation.preserveSpeechPitch {
                navigation.normalRate = min(2, max(0.5, navigation.normalRate))
            }
            if speechState == .playing, !isPlayingSlowly { resumePlayback(rate: navigation.normalRate) }
            speech.speak(navigation.preserveSpeechPitch ? "Preserve speech pitch on." : "Preserve speech pitch off.")
        case .speedSlower, .speedNormal, .speedFaster:
            let current = navigation.normalRate
            let limits = navigation.preserveSpeechPitch ? 0.5...2 : 0.125...16
            let next = command == .speedSlower ? current / 1.25 : current * 1.25
            navigation.normalRate = command == .speedNormal ? 1 : min(limits.upperBound, max(limits.lowerBound, next))
            if speechState == .playing, !isPlayingSlowly { resumePlayback(rate: navigation.normalRate) }
        default: return false
        }
        return true
    }

    var previewRange: Range<Int>? {
        // Discard a preview range after waveform edits so old frame coordinates cannot reach a
        // different passage.
        guard let mark = navigation.pointerRange, mark.revision == waveformRevision else { return nil }
        return mark.frames
    }

    func setPreviewRange(_ range: Range<Int>) {
        navigation.pointerRange = (range.clamped(to: 0..<clip.frameCount), waveformRevision)
    }


    var markerPreviewFrames: Int {
        max(1, Int(clip.sampleRate * TransportPreferences.seconds("markerPreviewSeconds", fallback: 3, defaults: defaults)))
    }

    func previewCut() {
        let start = selection.lowerBound, finish = selection.upperBound
        let context = TransportPreferences.cutPreviewFrames(rate: clip.sampleRate, defaults: defaults)
        let before = (start - min(start, context.before))..<start
        let after = finish..<(finish + min(clip.frameCount - finish, context.after))
        do {
            if defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true {
                let join = try PlaybackSequence([before, after])
                guard let first = join.ranges.first, let last = join.ranges.last else { return }
                play(rate: navigation.normalRate, from: first.lowerBound, until: last.upperBound, sequence: join)
            } else {
                // Silence uses an unbacked piece. Both surrounding intervals share their original PCM.
                let gap = try AudioClip.silence(frames: selection.count, sampleRate: clip.sampleRate, channels: clip.channelCount)
                let muted = try clip.replacing(selection, with: gap)
                play(rate: navigation.normalRate, from: before.lowerBound, until: after.upperBound, source: muted)
            }
        } catch { present(error) }
    }

    func playbackSequence(for command: EditorCommand) throws -> PlaybackSequence {
        let passes = TransportPreferences.repetitions(command, defaults: defaults)
        let region = PlaybackRegion.configured(for: command, defaults: defaults)
        let pause = PlaybackRules(defaults).pauseFrames(rate: clip.sampleRate)
        if region == .introLoopEnd {
            return try .repeating([selection], count: passes, pauseFrames: pause,
                                  intro: 0..<selection.lowerBound, tail: selection.upperBound..<clip.frameCount)
        }

        let ranges: [Range<Int>]
        switch region {
        case .unselected:
            let audition = visibleRange != selection && visibleRange.lowerBound <= selection.lowerBound && visibleRange.upperBound >= selection.upperBound ? visibleRange : 0..<clip.frameCount
            ranges = [audition.lowerBound..<selection.lowerBound, selection.upperBound..<audition.upperBound]
        case .loopPoint:
            let window = min(selection.count, markerPreviewFrames)
            ranges = [(selection.upperBound - window)..<selection.upperBound, selection.lowerBound..<(selection.lowerBound + window)]
        default: ranges = [playbackRange(for: command)]
        }
        return try .repeating(ranges, count: passes, pauseFrames: pause)
    }

    func playbackRange(for command: EditorCommand) -> Range<Int> {
        switch PlaybackRegion.configured(for: command, defaults: defaults) {
        case .all, .introLoopEnd: 0..<clip.frameCount
        case .unselected: selection.count == clip.frameCount ? 0..<0 : 0..<clip.frameCount
        case .beforeStart: max(0, selection.lowerBound - markerPreviewFrames)..<selection.lowerBound
        case .beforeFinish: max(0, selection.upperBound - markerPreviewFrames)..<selection.upperBound
        case .selection, .loopPoint: selection
        case .continueToEnd: position..<clip.frameCount
        case .continueToFinish: (position >= selection.upperBound ? selection.lowerBound : position)..<selection.upperBound
        case .visible: visibleRange
        case .viewToEnd: visibleRange.lowerBound..<clip.frameCount
        case .fromFinish: selection.upperBound..<clip.frameCount
        }
    }

    func zoom(seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        let frames = seconds * clip.sampleRate
        zoom(length: frames >= Double(clip.frameCount) ? clip.frameCount : max(1, Int(frames.rounded())))
    }
}

enum PlaybackRegion: String, CaseIterable {
    case all = "Entire file"
    case introLoopEnd = "Intro, loop selection, end"
    case unselected = "Unselected audio"
    case loopPoint = "Loop point (audition the join)"
    case beforeStart = "Up to selection start"
    case beforeFinish = "Up to selection finish"
    case selection = "Selection"
    case continueToEnd = "Continue to end"
    case continueToFinish = "Continue to finish"
    case visible = "Visible range"
    case viewToEnd = "View to end"
    case fromFinish = "From selection finish"

    static func configured(for command: EditorCommand, defaults: UserDefaults = .standard) -> Self {
        let fallback: Self = command == .playOne ? .all : (command == .playTwo ? .selection : .continueToEnd)
        return defaults.string(forKey: command.rawValue + "Region").flatMap(Self.init(rawValue:)) ?? fallback
    }
}

extension EditorSession {
    func insertSilence(seconds: Double) {
        guard !isBusy, seconds.isFinite, seconds > 0, seconds <= 86_400 else { return }
        guard let frames = Int(exactly: (seconds * clip.sampleRate).rounded()) else { return }
        insertSilence(frames: frames)
    }

    // Selection-based insertion already has exact frame coordinates, even
    // for ranges longer than the duration field accepts.
    func insertSilence(frames: Int) {
        guard !isBusy, frames > 0, frames <= Int.max - clip.frameCount else { return }
        do {
            let silence = try AudioClip.silence(frames: frames, sampleRate: clip.sampleRate, channels: clip.channelCount)
            let result = try clip.replacing(position..<position, with: silence)
            change(to: result, playhead: position, selected: position..<(position + frames), name: "Insert Silence", family: .insert)
        } catch { present(error) }
    }

    func findPassages(threshold: Double, quiet: Double, addCues: Bool) {
        guard quiet.isFinite, (0...3600).contains(quiet) else { return }
        let source = clip, channels = selectedChannels
        let range = addCues ? selection : position..<clip.frameCount
        let silence = max(1, Int((quiet * clip.sampleRate).rounded()))
        let continuing = !addCues && navigation.lastMatch?.revision == waveformRevision && navigation.lastMatch?.frame == position
        runSelectionJob { [weak self] in
            let matches = try await SoundSearch.passages(in: source, range: range, channels: channels,
                                                        thresholdDB: threshold, quietFrames: silence, firstOnly: !addCues, skipInitialPassage: continuing)
            try Task.checkCancellation()
            guard let self else { return }
            if let first = matches.first {
                if addCues { setCues(Array(Set(cues + matches)).sorted()) }
                else { navigation.lastMatch = (waveformRevision, first); seek(to: first) }
            } else {
                navigation.searchNotice = "No audio reached the threshold in the search range."
            }
        }
    }

    func markerFrame(_ frame: Int) -> Int {
        guard defaults.bool(forKey: "snapMarkersToZero"), let channel = zeroCrossingChannel else { return frame }
        return SoundSearch.zeroCrossing(in: clip, near: frame, channel: channel, milliseconds: zeroCrossingMilliseconds)
    }

    var zeroCrossingChannel: Int? {
        let reference = defaults.integer(forKey: "snapReference")
        if reference > 0, reference <= clip.channelCount { return reference - 1 }
        return selectedChannels.first
    }

    var zeroCrossingMilliseconds: Double {
        defaults.object(forKey: "snapSearchMS") as? Double ?? 10
    }
}
