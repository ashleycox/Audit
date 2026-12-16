import Foundation

extension TimelineSession {
    func canPerform(_ command: EditorCommand, at frame: Int? = nil) -> Bool {
        // Ask the view-specific command handler first. A non-nil result is authoritative, even when
        // the command is disabled.
        if let enabled = canPerformTimelineViewCommand(command) { return enabled }
        if command == .selectOnlyFocusedTrack || command == .toggleFocusedTrack {
            return preferredTimelineLane.map { canPerformTrackMenuCommand(command, trackID: $0) } == true
        }
        if command == .splitAtPlayhead { return canSplit(at: frame ?? currentPosition(), on: selectedTracks) }
        if command == .toggleInspector || command == .selectionDetails { return true }
        if command == .showTrackStatus { return !project.tracks.isEmpty }
        if command == .toggleSelectionControls || command == .toggleTransportControls || command == .restoreVisibleControls { return true }
        if command == .audioClipboards { return editingAvailable && !captureStarting }
        if command == .compareEdit { return showsEditComparison || SelectionEndsTarget.project(self).canCompareCurrentSelection }
        if command == .stop, EditAuditions.shared.isActive(for: self) { return true }
        if command == .browseClipsAndCues { return canOpenBrowser }
        if AnalysisWindows.commands.contains(command), let analysisDocument {
            return AnalysisWindows.can(command, document: analysisDocument)
        }
        if command == .readEditTarget { return !selectedTracks.isEmpty }
        if command == .readTrack { return selectedTrack != nil || (recording && firstRecordingTrack != nil) }
        if command == .readLevels {
            // The previous playback meters are stale while input capture
            // is opening. Read Track remains available for the route names.
            guard !captureStarting else { return false }
            return recording || checkingInputs ? recordingReadTargets.contains { trackLevels[$0.id] != nil } : editingAvailable && duration > 0
        }
        if captureStarting { return command == .stop || command == .stopRecording }
        if checkingInputs, command == .record { return recordingPlan.canRecord }
        if recording || checkingInputs { return [.record, .stop, .stopRecording, .readPosition].contains(command) }
        // Conversion and offline effects can now run during ordinary play.
        // Stopping the transport must leave the edit in progress.
        if busy, command == .stop || command == .pause {
            return playing || status == "Preparing playback"
        }
        if command == .exportTracks { return canExportSelectedTracks }
        if command == .exportSound {
            guard !busy, duration > 0, documentAllowsEdits() else { return false }
            let source = ExportSource.timeline(project, selectedTracks)
            return source.scopes.contains(where: source.canChooseRange(in:))
        }
        if !project.missingMedia.isEmpty, !busy, documentAllowsEdits() {
            if [.previousTrack, .nextTrack, .extendTrackUp, .extendTrackDown, .selectAllTracks, .selectFolderTracks].contains(command) {
                return canPerformTrackCommand(command) == true
            }
            if [.setSelection, .goToTime, .markStart, .markFinish, .readStart, .readFinish, .readLength, .readPosition].contains(command) {
                return duration > 0
            }
        }
        guard editingAvailable else { return false }
        if let navigation = CueNavigation(command) {
            return navigation.selection(from: selection, duration: duration, sortedCues: cueIndex.frames) != nil
        }
        if command.masterGainDB != nil { return editingAvailable }
        if let enabled = canPerformTrackCommand(command) { return enabled }
        if let enabled = canProcessPassage(command) { return enabled }
        let hasAudio = duration > 0
        let hasRange = !selection.isEmpty
        if command.timeSeek != nil || command == .skipBackward || command == .skipForward { return hasAudio }
        if command.edgeDistance != nil { return hasAudio && command.nudged(selection, by: 1, limit: duration) != selection }
        switch command {
        case .saveNamedRange: return !captureStarting && hasRange && selection.lowerBound >= 0 && selection.upperBound <= duration
        case .browseNamedRanges: return !captureStarting && !project.namedRanges.isEmpty
        case .previousClip, .nextClip, .readClipAtPlayhead, .selectClipRange:
            return clipNavigation(command, at: currentPosition()) != nil
        case .clipSettings: return clipSettingsTarget(at: currentPosition()) != nil
        case .alignClipStartToPlayhead: return clipAlignmentTarget(at: currentPosition()) != nil
        case .moveClipToTrack: return selectedClipForTrackMove() != nil
        case .effectsRack, .alignRecording, .restoreSpeed: return ClipEditTarget(self, at: frame ?? currentPosition()) != nil
        case .exportTimeline: return hasAudio && !captureStarting
        case .linkTrackMoves: return canGroupSelection
        case .unlinkTrackMoves: return canUngroupSelection
        case .checkProjectPlugins: return !project.pluginDescriptors.isEmpty
        case .projectSettings: return preferences != nil
        case .importAudioIntoTrack: return audioImportTrack() != nil
        case .crossfadeAtCut: return crossfadeTarget(at: currentPosition()) != nil
        case .manageTakes:
            guard let compTrack else { return false }
            return !project.takes(for: compTrack.id).isEmpty
        case .recordTake:
            return canCheckArmedInputs && !project.tracks.contains { $0.armed && $0.takeLane != nil }
        case .setupRecording, .record: return canSetUpRecording
        case .readStart, .readFinish, .readLength, .readPosition, .editMasterChain: return true
        case .resetMeterPeaks: return !playbackPeakHold.isEmpty
        case .editPluginChain: return selectedTracks.count == 1 && selectedTrack?.locked == false
        case .undo: return undoManager?.canUndo == true
        case .redo: return undoManager?.canRedo == true
        case .previewCut, .previewCutAllTracks:
            guard hasRange, selection.count < duration else { return false }
            let all = command == .previewCutAllTracks
            guard canPerform(all ? .deleteAllTracks : .deleteSelection) else { return false }
            if selection.upperBound < duration || !closesGapAfterDelete { return true }
            // A selection ending at the project boundary can remove the only clip,
            // even when the selection starts after an initial gap.
            return project.tracks.contains { track in
                if !all && !selectedTracks.contains(track.id) { return track.duration > 0 }
                return track.retainedEnd > 0 || track.regions.contains { $0.start < selection.lowerBound }
            }
        case .measureCut, .measureCutAllTracks:
            return canPerform(command == .measureCut ? .previewCut : .previewCutAllTracks)
        case .cut, .deleteSelection, .copy, .cutAllTracks, .deleteAllTracks, .mute, .trim:
            guard hasRange else { return false }
            let all = command == .cutAllTracks || command == .deleteAllTracks
            guard all || passageChannel == .both else { return false }
            let targets = all ? project.tracks : project.tracks.filter { selectedTracks.contains($0.id) }
            return !targets.isEmpty && (command == .copy || targets.allSatisfy { !$0.locked })
        case .paste: return canPaste
        case .playSelection, .zoomSelection: return hasRange
        case .selectionEnds: return hasAudio && hasRange
        case .previewStart: return selection.lowerBound > 0
        case .previewFinish: return selection.upperBound > 0
        case .playFromFinish: return selection.upperBound < duration
        case .playSlowForward: return (frame ?? currentPosition()) < duration
        case .playSlowBackward: return (frame ?? currentPosition()) > 0
        case .playBeforePlayhead: return hasAudio && (frame ?? currentPosition()) > 0
        case .playAfterPlayhead: return (frame ?? currentPosition()) < duration
        case .playAroundPlayhead: return hasAudio
        case .play, .playPause, .rewind, .fastForward, .seekBackward, .seekForward,
             .jumpToStart, .jumpToFinish, .jumpToBeginning, .jumpToEnd, .markStart, .markFinish,
             .selectAll, .zoomIn, .zoomOut, .zoomAll, .setSelection, .goToTime:
            return hasAudio
        case .pause: return hasAudio && status != "Paused"
        case .stop: return status != "Stopped"
        case .stopAndReturn: return playbackOrigin != nil
        default: return false
        }
    }
}
