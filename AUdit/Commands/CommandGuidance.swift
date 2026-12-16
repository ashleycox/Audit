import AppKit

/// Validation stays with the actual dispatch target. These explanations run
/// only for a failed validation, on demand, without opening windows, loading
/// a model or moving the playhead. Give the first actionable prerequisite.
@MainActor enum CommandGuidance {
    static let select = "Mark a passage with [ and ] in the editor."
    static let audio = "Open, paste or record some audio first."
    static let waveform = "Open the recording as a waveform and focus its editor."
    static let project = "Open a multitrack project and select a track."
    static let track = "Select a track in the project."
    static let both = "Choose All Channels for the selected tracks."
    static let clipboard = "Copy audio in AUdit first."
    static let shorter = "Leave some audio outside the marked passage."
    static let focus = "Return keyboard focus to the audio editor."

    static func reason(_ command: EditorCommand, document: NSDocument?, window: NSWindow?) -> String {
        if window?.attachedSheet != nil || window?.sheetParent != nil || NSApp.modalWindow != nil {
            return "Finish the open dialog first."
        }
        switch command {
        case .assignFocusedShortcut: return "Move keyboard focus to a button, list or editable control."
        case .saveAllDocuments: return "Change an open document or wait for saving to finish."
        case .openRecentDocument, .clearRecentDocuments: return "Open a file to add it to Recent Documents."
        case .checkForUpdates, .toggleAutomaticUpdates: return "Use a build with software updates enabled."
        case .nextSoundWindow: return "Open a second sound window."
        case .customizeToolbar: return "Focus a document window with a customisable toolbar."
        case .openLatestTake: return "Finish a Quick Recording and keep the resulting file available."
        case .stopRecording, .pauseRecording: return "Start a recording that supports this control."
        case .quickRecord, .manageQuickRecordingPresets, .showQuickRecording:
            return "Finish the current capture or close its setup dialog."
        case .readPluginDisplay: return "Focus a plug-in window with a readable display."
        case .spatialAudioMix: return "Use a Mac and system version that support spatial audio processing."
        case .revealDocument: return "Save the document to a local file first."
        default: break
        }
        if command == .setupRecording && document?.activeTimeline == nil {
            return "Open a project to set up its recording inputs."
        }
        guard let document else { return "Open a sound or project and focus its editor." }
        if !AnalysisWindows.commands.contains(command), command.soundTool == nil {
            if window?.firstResponder is NSTextView {
                if command == .undo { return "There are no text changes to undo. Focus the editor for audio undo." }
                if command == .redo { return "Undo a text change first. Focus the editor for audio redo." }
                return focus
            }
            if window?.windowController?.document == nil { return focus }
        }
        let source = AnalysisSource(document: document)
        if let session = source.timeline {
            if session.recording || session.captureStarting || session.checkingInputs {
                return "Stop recording or the input check first."
            }
            if session.busy { return "Wait for project processing to finish." }
            if !session.project.missingMedia.isEmpty { return "Relink the missing recordings in the project." }
        } else if let editor = source.waveform {
            if editor.dictation.active { return "Finish the current dictation recording." }
            if editor.isBusy { return "Wait for audio processing to finish or cancel it." }
        }
        if AnalysisWindows.commands.contains(command) {
            return AnalysisWindows.guidance(command, source: source, document: document)
        }
        switch command {
        case .undo: return "There is no earlier edit in this window."
        case .redo: return "Undo a change before using Redo."
        case .browseUndoHistory: return "Open the editor and make an edit to start an undo history."
        case .saveDocument, .saveAs, .saveProjectAs: return "Finish the current save or edit before saving again."
        case .cancelProcessing: return "Start a cancellable audio operation first."
        case .stop: return "Start playback or an audition first."
        case .stopAndReturn: return "Start playback from the position you want to return to."
        case .pause: return "Start or resume playback first."
        case .cycleWaveformMark: return "Stop playback in a waveform editor with audio first."
        case .previousZoom: return "Change the visible time range or amplitude scale first."
        case .browseNamedRanges: return "Mark a passage and save it as a named range."
        case .mixAutomation: return source.timeline == nil ? project : "Select one unlocked track in the project."
        case .timecodeReference, .readSMPTE, .readLevels, .albumAssembly: return audio
        default: break
        }
        if let session = source.timeline {
            if let message = timeline(command, session) { return message }
        } else if let editor = source.waveform {
            if let message = sound(command, editor) { return message }
        } else { return focus }
        if source.duration == 0 { return audio }
        if command.edgeDistance != nil {
            return "Move the bracket away from the edge or the other bracket before nudging in this direction."
        }
        if CueNavigation(command) != nil { return "Add a marker on the requested side of the bracket." }
        switch command {
        case .previewStart, .trimBeginning: return "Set the start bracket after the beginning of the sound."
        case .previewFinish: return "Set the finish bracket after the beginning of the sound."
        case .playFromFinish, .trimEnd: return "Set the finish bracket before the end of the sound."
        case .playBeforePlayhead, .playSlowBackward: return "Move the playhead past the beginning of the sound."
        case .playAfterPlayhead, .playSlowForward, .findAudio: return "Move the playhead before the end of the sound."
        case .previewCut, .measureCut, .previewCutAllTracks, .measureCutAllTracks, .compareEdit:
            return source.selection.isEmpty ? select : shorter
        case .cut, .copy, .deleteSelection, .trim, .mute, .selectionEnds, .saveNamedRange, .playSelection, .zoomSelection:
            return select
        default:
            // Commands exclusive to the opposite document type need a
            // change of editor even when a valid time range already exists.
            return source.timeline == nil ? project : waveform
        }
    }

    private static func sound(_ command: EditorCommand, _ editor: EditorSession) -> String? {
        if let effect = command.effectDefinition {
            if editor.selection.isEmpty { return select }
            let choices = (1...editor.clip.channelCount).filter { effect.supports(channels: $0) }
            return choices.isEmpty ? "Open a sound with a channel layout supported by this effect." :
                "Choose a supported number of channels in Edit channels. " + choices.map(String.init).joined(separator: ", ") + "."
        }
        switch command {
        case .armTracks:
            return "Choose an input in Tracks → Track Settings, or set an input for new tracks in Recording settings."
        case .paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .pasteNew, .mixClipboard, .overwriteClipboard, .replaceClipboard:
            return clipboard
        case .alignRecording, .restoreSpeed, .effectsRack, .sampleEditor:
            return editor.projectTarget == nil ? audio : "Finish editing the project passage first."
        case .crossfadeClipboard: return editor.selection.isEmpty ? select : clipboard
        case .selectBetweenMarkers: return "Add two distinct markers first."
        case .previousMarker: return "Add a marker before the playhead."
        case .nextMarker: return "Add a marker after the playhead."
        case .renameLastMarker: return "Add a marker to name it."
        case .browseWaveformMarkers, .auditionAroundMarker, .splitCues: return "Add a marker within the recording."
        case .previousSelection: return "Change the selection once to create a previous selection."
        case .recallSelection: return "Store a selection first."
        case .playFromPointer: return "Move the pointer over the waveform."
        case .playPointerRange, .zoomPointerRange, .clearPreviewRange: return "Set a separate preview range first."
        case .playOne, .playTwo, .playThree: return "Give the configured playback range a nonempty span."
        case .moveSelectionCloseGap, .moveSelectionLeaveSilence: return editor.selection.isEmpty ? select : "Select all waveform channels."
        case .editLeftChannel, .editRightChannel, .convertTrackToMono, .splitTrackToMono, .splitTrackToStereo:
            return "Open a stereo recording."
        case .toggleLeft, .toggleRight: return "Choose a sound with that channel and keep another channel selected."
        case .convertTrackToStereo: return "Open a mono recording."
        case .blendMarker: return "Leave audio on both sides of at least one bracket."
        case .toggleSpectrogram: return audio
        case .inspectSpectrogram, .chooseSpectrogramChannel, .increaseSpectrogramHeight, .decreaseSpectrogramHeight,
             .resetSpectrogramHeight, .setSpectralSelection, .clearSpectralSelection, .attenuateSpectralSelection:
            if editor.clip.frameCount == 0 { return audio }
            if !editor.navigation.showSpectrogram { return "Show the spectrogram in the waveform first." }
            switch command {
            case .chooseSpectrogramChannel: return "Open a sound with more than one channel."
            case .resetSpectrogramHeight: return "Change the spectrogram height first."
            case .increaseSpectrogramHeight, .decreaseSpectrogramHeight:
                return "The spectrogram has reached its size limit. Resize the window or move the divider."
            case .attenuateSpectralSelection where editor.projectTarget != nil: return waveform
            default: return "Mark a frequency band spanning at least three sample frames."
            }
        case .copySelectionToFile, .exportSelection, .shareSelection, .recordSelection, .editEffectChain, .editPluginChain,
             .applySelectionPlugins, .copyNoiseProfile, .changeVolume, .normalize, .noiseReduction, .trimSilence,
             .replaceSelectionWithTone, .replaceSelectionWithNoise, .autoCue: return select
        default: return nil
        }
    }

    private static func timeline(_ command: EditorCommand, _ session: TimelineSession) -> String? {
        let selected = session.project.tracks.filter { session.selectedTracks.contains($0.id) }
        let all = [.cutAllTracks, .deleteAllTracks, .previewCutAllTracks, .measureCutAllTracks].contains(command)
        let targets = all ? session.project.tracks : selected
        let locked = targets.first(where: \.locked)
        let one = "Select exactly one track."
        let overlap = "Mark a passage that overlaps a clip on the selected track."
        let channels = session.passageChannel == .both
        switch command {
        case .effectsRack, .alignRecording, .restoreSpeed:
            switch ClipEditTarget.resolve(session, at: session.currentPosition()) {
            case .unavailable(let reason): return reason
            case .ready: return focus
            }
        case .manageTakes:
            return session.selectedTracks.count == 1 ? "Record a new take or select a track with takes." : "Select one comp track or take lane."
        case .setupRecording, .record: return focus
        case .recordTake:
            if session.project.tracks.contains(where: { $0.armed && $0.takeLane != nil }) {
                return "Disarm the take lanes and arm their recording tracks instead."
            }
            return session.recordingPlan.problem ?? "Arm at least one track for recording."
        case .previousTrack, .extendTrackUp: return "Choose a track with another track above it."
        case .nextTrack, .extendTrackDown: return "Choose a track with another track below it."
        case .toggleTimelineTrackHeaders, .configureTimelineTrackHeaders, .increaseTimelineTrackHeight,
             .decreaseTimelineTrackHeight, .resetTimelineTrackHeight:
            if session.project.tracks.count < 2 { return "Add a second track first." }
            if command == .resetTimelineTrackHeight { return "Select a track with a custom height." }
            return "Focus a track whose height can change in that direction."
        case .toggleTimelineRulerScrub: return "Add audio to the timeline and stop transport activity."
        case .scrollBackward, .scrollForward: return "Zoom in and leave some time beyond the visible edge."
        case .readTrack, .readEditTarget, .trackSettings, .selectOnlyFocusedTrack, .toggleFocusedTrack, .allChannels:
            return track
        case .newTrackSubfolder, .moveTrackFolder, .renameTrackFolder, .selectFolderTracks:
            return "Select an existing track folder."
        case .moveTracksToFolder where session.project.folders.isEmpty: return "Create a track folder first."
        case .editLeftChannel, .editRightChannel: return "Select only stereo tracks."
        case .exportTracks, .shareProjectMix, .exportSound: return "Choose tracks with available audio and resolve unavailable inserts before export."
        case .shareSelection: return session.selection.isEmpty ? select : "Select a track with audio in the marked range."
        case .selectAllTracks, .browseClipsAndCues: return "Add a track or import a recording first."
        case .previousClip, .nextClip: return "Select a track with another clip in that direction."
        case .readClipAtPlayhead, .selectClipRange: return "Put the playhead inside a clip on the focused track."
        case .resetMeterPeaks: return "Play audio to register a held peak."
        case .cut, .copy, .deleteSelection, .cutAllTracks, .deleteAllTracks, .previewCutAllTracks, .measureCutAllTracks,
             .previewCut, .measureCut, .compareEdit, .trim, .mute, .moveSelectionCloseGap, .moveSelectionLeaveSilence:
            if session.selection.isEmpty { return select }
            if !channels && !all && command != .copy && command != .mute { return both }
            if targets.isEmpty { return track }
            if command != .copy, let locked { return unlock(locked, names: session.trackNames) }
            if command == .moveSelectionCloseGap || command == .moveSelectionLeaveSilence {
                return selected.count == 1 ? overlap : one
            }
            return command == .copy || command == .mute ? overlap : shorter
        case .paste:
            if !channels { return both }
            if selected.isEmpty && !session.project.tracks.isEmpty { return track }
            if let locked { return unlock(locked, names: session.trackNames) }
            if let contents = AudioClipboard.shared.reference.timeline, contents.rate != session.rate {
                return "Copy from a project at \(session.rate.formatted()) Hz or paste a waveform."
            }
            return clipboard
        case .renameTrack, .trackEffects, .editPluginChain, .clipSettings, .crossfadeAtCut, .alignClipStartToPlayhead,
             .moveClipToTrack, .importReplace, .importAudioIntoTrack, .splitTrackToMono, .splitTrackToStereo,
             .convertTrackToMono, .convertTrackToStereo, .restoreCombinedTracks:
            if selected.count != 1 { return one }
            if let locked { return unlock(locked, names: session.trackNames) }
            if [.splitTrackToMono, .splitTrackToStereo, .restoreCombinedTracks].contains(command),
               !session.project.busIDs.isDisjoint(with: session.selectedTracks) {
                return "Redirect the tracks feeding this bus in Mix Automation first."
            }
            switch command {
            case .crossfadeAtCut: return "Place the playhead at a cut between two clips with spare source audio."
            case .moveClipToTrack: return "Select a clip and provide a second unlocked track."
            case .convertTrackToStereo: return "Select a mono track."
            case .splitTrackToMono, .splitTrackToStereo, .convertTrackToMono: return "Select a stereo track with audio."
            case .restoreCombinedTracks: return "Select a combined track with its source tracks saved."
            default: return "Select a clip on an unlocked track."
            }
        case .splitAtPlayhead, .combineTracks, .armTracks, .muteTracks, .soloTracks, .newTrackFolder, .moveTracksToFolder:
            if let locked { return unlock(locked, names: session.trackNames) }
            if command == .armTracks, let missing = selected.first(where: {
                !session.hasRecordingInput($0, available: session.availableInputs)
            }) {
                return "Choose an input for " + session.trackNames[missing] + " in Set Up Recording."
            }
            if command == .combineTracks, !session.project.routesContained(in: session.selectedTracks) {
                return "Select each bus and all tracks feeding it before combining."
            }
            if command == .combineTracks { return "Select at least two tracks including one audible clip." }
            if command == .splitAtPlayhead { return "Put the playhead inside a clip on a selected track." }
            return track
        default: break
        }
        if session.canProcessPassage(command) != nil {
            if selected.isEmpty { return track }
            if session.selection.isEmpty { return select }
            if command == .copyNoiseProfile && selected.count != 1 { return one }
            if let locked, command != .copyNoiseProfile { return unlock(locked, names: session.trackNames) }
            if command.effectDefinition?.changesFormat == true { return waveform }
            if !selected.contains(where: { $0.regions.contains { session.selection.overlaps($0.start..<$0.end) } }) { return overlap }
            return "Choose channels supported by the effect on every selected track."
        }
        return nil
    }

    static func unlock(_ track: TimelineTrack, names: TrackNames? = nil) -> String {
        "Unlock " + (names?[track] ?? track.name) + " in Track Settings before editing it."
    }
}
