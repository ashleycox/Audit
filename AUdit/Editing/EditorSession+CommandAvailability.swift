import Foundation

extension EditorSession {
    func canPerform(_ command: EditorCommand) -> Bool {
        canPerform(command, at: nil)
    }

    func canPerform(_ command: EditorCommand, at frame: Int?) -> Bool {
        if AnalysisWindows.commands.contains(command), let analysisDocument {
            return AnalysisWindows.can(command, document: analysisDocument)
        }
        if command == .toggleInspector || command == .selectionDetails { return true }
        if command == .toggleSelectionControls || command == .toggleTransportControls || command == .restoreVisibleControls { return true }
        if command == .compareEdit { return showsEditComparison || SelectionEndsTarget.waveform(self).canCompareCurrentSelection }
        // Stop stays reachable when a separate edit audition owns playback, regardless of the
        // primary transport's state.
        if command == .stop, EditAuditions.shared.isActive(for: self) { return true }
        // While dictating, route availability through the dictation workflow so shortcut and menu
        // invocations agree on the allowed commands.
        if dictation.active { return dictation.canPerform(command) }
        if command == .cancelProcessing { return processing }
        if command == .stopAndReturn { return playbackOrigin != nil }
        if isBusy {
            switch command {
            case .stop, .pause: return speechState == .playing || speechState == .winding
            case .readPosition, .readStart, .readFinish, .readLength, .readChannels, .readEditTarget: return true
            default: return false
            }
        }
        if command == .audioClipboards { return projectTarget == nil }
        let hasAudio = clip.frameCount > 0
        let hasRange = !selection.isEmpty
        if command.timeSeek != nil { return hasAudio }
        if command.edgeDistance != nil { return hasAudio && command.nudged(selection, by: 1, limit: clip.frameCount) != selection }

        if let navigation = CueNavigation(command) {
            return navigation.selection(from: selection, duration: clip.frameCount, sortedCues: cues) != nil
        }
        if let generator = GeneratorAction(command) { return !generator.replacesSelection || hasRange }
        if let effect = command.effectDefinition { return hasRange && effect.supports(channels: selectedChannels.count) }
        switch command {
        case .pause: return hasAudio && transportLabel != "Paused"
        case .stop: return hasAudio && transportLabel != "Stopped"
        case .effectsRack, .alignRecording, .restoreSpeed, .sampleEditor: return hasAudio && projectTarget == nil
        case .findAudio: return position < clip.frameCount
        case .autoCue: return hasRange
        case .toggleSpectrogram: return hasAudio || navigation.showSpectrogram
        case .inspectSpectrogram: return hasAudio && navigation.showSpectrogram
        case .chooseSpectrogramChannel: return hasAudio && navigation.showSpectrogram && clip.channelCount > 1
        case .increaseSpectrogramHeight, .decreaseSpectrogramHeight:
            guard hasAudio, navigation.showSpectrogram, let layout = navigation.spectrogramLayout else { return false }
            let height = layout.height(for: navigation.spectrogramHeight)
            return command == .increaseSpectrogramHeight ? height < layout.maximum : height > layout.minimum
        case .resetSpectrogramHeight: return hasAudio && navigation.showSpectrogram && navigation.spectrogramHeight != nil
        case .setSpectralSelection: return hasAudio && navigation.showSpectrogram
        case .clearSpectralSelection: return navigation.showSpectrogram && spectralSelection != nil
        case .attenuateSpectralSelection: return navigation.showSpectrogram && projectTarget == nil && (spectralSelection?.frames.count ?? 0) > 2
        case .cycleWaveformMark: return hasAudio && !moving
        case .browseWaveformMarkers: return hasAudio && !cues.isEmpty
        case .selectBetweenMarkers: return hasAudio && cues.count >= 2
        case .renameLastMarker: return navigation.lastAddedMarker.map(canUseMarker) == true
        case .previousMarker, .nextMarker:
            return adjacentMarker(to: frame ?? audiblePosition, forward: command == .nextMarker) != nil
        case .auditionAroundMarker: return hasAudio && !cues.isEmpty
        case .skipBackward, .skipForward, .readLevels: return hasAudio
        case .resetMeterPeaks: return hasAudio && !meter.held.isEmpty
        case .generateTextToSpeech, .insertSilence, .record, .recordDictation, .dictationInput, .readPosition, .readStart, .readFinish, .readLength, .readChannels, .readEditTarget:
            return true
        case .undo: return undoManager?.canUndo == true
        case .redo: return undoManager?.canRedo == true
        case .trimBeginning: return selection.lowerBound > 0
        case .trimEnd: return selection.upperBound < clip.frameCount
        case .blendMarker: return [.start, .finish].contains { (marker: BlendMarker) in marker.limit(in: selection, length: clip.frameCount) > 0 }
        case .cut, .copy, .copySelectionToFile, .deleteSelection, .trim, .mute, .playSelection, .zoomSelection, .exportSelection,
             .recordSelection, .editEffectChain, .editPluginChain, .applySelectionPlugins, .copyNoiseProfile, .changeVolume, .normalize, .noiseReduction, .trimSilence:
            return hasRange
        case .paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .pasteNew, .mixClipboard, .overwriteClipboard, .replaceClipboard:
            return (Self.clipboard?.frameCount ?? 0) > 0
        case .crossfadeClipboard: return hasRange && (Self.clipboard?.frameCount ?? 0) > 0
        case .editLeftChannel, .editRightChannel: return hasAudio && clip.channelCount == 2
        case .toggleLeft, .toggleRight:
            let channel = command == .toggleLeft ? 0 : 1
            return channel < clip.channelCount && selectedChannels != [channel]
        case .previousZoom: return navigation.previousZoom != nil
        case .previousSelection: return navigation.previousSelection != nil
        case .saveNamedRange: return hasRange
        case .browseNamedRanges: return !namedRanges.isEmpty
        case .recallSelection: return navigation.storedSelection != nil
        case .playFromPointer: return hasAudio && navigation.pointerFrame != nil
        case .playPointerRange, .zoomPointerRange:
            return previewRange?.isEmpty == false
        case .setPreviewRange, .togglePreviewRangeTool, .markPreviewStart, .markPreviewFinish: return hasAudio
        case .clearPreviewRange: return previewRange != nil
        case .previewCut, .measureCut: return hasRange && selection.count < clip.frameCount
        case .selectionEnds: return hasAudio && hasRange
        case .snapStartToZeroCrossing, .snapFinishToZeroCrossing, .snapBothBracketsToZeroCrossings: return hasAudio
        case .previewStart: return selection.lowerBound > 0
        case .previewFinish: return selection.upperBound > 0
        case .playFromFinish: return selection.upperBound < clip.frameCount
        case .playSlowForward: return (frame ?? audiblePosition) < clip.frameCount
        case .playSlowBackward: return (frame ?? audiblePosition) > 0
        case .playBeforePlayhead: return hasAudio && (frame ?? audiblePosition) > 0
        case .playAfterPlayhead: return (frame ?? audiblePosition) < clip.frameCount
        case .playAroundPlayhead: return hasAudio
        case .playOne, .playTwo, .playThree:
            return !playbackRange(for: command).isEmpty
        case .play, .playPause, .rewind, .fastForward, .seekBackward, .seekForward, .markStart, .markFinish,
             .jumpToStart, .jumpToFinish, .jumpToBeginning, .jumpToEnd, .selectAll, .zoomIn, .zoomOut, .zoomAll, .addCue, .exportSound:
            return hasAudio
        default:
            return hasAudio && EditorCommand.additionalNavigationCommands.contains(command)
        }
    }
}
