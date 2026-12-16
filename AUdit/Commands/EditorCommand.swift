import Foundation

enum EditorCommand: String, CaseIterable, Identifiable, Codable, Sendable {
    // Only for migrating saved layouts and command history. Keeping this
    // outside the cases prevents it appearing in menus or shortcut search.
    static let retiredPracticeID = "shortcutPractice"

    // These used to be native menu-only targets. Preserve their serialized
    // ShortcutTarget(kind: "menu", ..., action: "Choose") identifiers so
    // old bindings work without modifying any saved or imported layout.
    case mixAutomation = "menu/RWRpdCDigLogVHJhY2tz/TWl4IEF1dG9tYXRpb27igKY=/Q2hvb3Nl"
    case timecodeReference = "menu/Vmlldw==/VGltZWNvZGUgYW5kIFZpZGVvIFJlZmVyZW5jZeKApg==/Q2hvb3Nl"
    case readSMPTE = "menu/Vmlldw==/UmVhZCBTTVBURSBUaW1lY29kZQ==/Q2hvb3Nl"
    case floatEditorWindow = "menu/V2luZG93/RmxvYXQgRWRpdG9yIFdpbmRvdw==/Q2hvb3Nl"
    case commandMacros = "menu/RWRpdCDigLogTWFjcm9z/Q29tbWFuZCBNYWNyb3PigKY=/Q2hvb3Nl"

    case toggleInspector, selectionDetails, showTrackStatus, toggleMixer, toggleProjectOverview, toggleAutomationLane
    case addDefaultTrack, linkTrackMoves, unlinkTrackMoves, setupRecording, checkProjectPlugins
    case masterGainMinus12, masterGainMinus6, masterGainMinus3, masterGainZero, masterGainPlus3, masterGainPlus6
    case analysisSettings, generatorSettings, effectSettings
    case newTrackSubfolder, renameTrackFolder, moveTrackFolder
    case addMonoTrack, addStereoTrack, importReplace, importCreate
    case previousClip, nextClip, readClipAtPlayhead, selectClipRange, clipSettings, alignClipStartToPlayhead, crossfadeAtCut
    case browseClipsAndCues, audioClipboards, recordTake, manageTakes
    case shareSelection, shareProjectMix, shareProjectArchive, revealDocument
    case saveProjectAs, exportTracks, previousTrack, nextTrack
    case extendTrackUp, extendTrackDown, toggleFocusedTrack, selectAllTracks
    case selectOnlyFocusedTrack, splitAtPlayhead
    case readEditTarget, newTrackFolder, moveTracksToFolder, selectFolderTracks
    case renameTrack, muteTracks, soloTracks, armTracks
    case trackSettings, combineTracks, restoreCombinedTracks, convertTrackToMono
    case convertTrackToStereo, splitTrackToMono, splitTrackToStereo, moveSelectionCloseGap
    case moveSelectionLeaveSilence, editLeftChannel, editRightChannel, applySelectionPlugins
    case copyNoiseProfile, trackEffects
    case expressionEvaluator, speechConverter, transcribeAudio, openURL, fileInformation, saveAllDocuments, openRecentDocument, clearRecentDocuments
    case measureSpeed
    case closeAllDocuments, cascadeDocuments, tileDocumentsHorizontally, tileDocumentsVertically
    case analyseTranscript, analyseSpeechActivity, analyseSounds, analyseQuality, analysePlaybackReview, analyseMusic, analyseLoudness
    case toggleAnalysisPane, focusAnalysisPane, focusAudioEditor, openAnalysisCaptions, findSimilarSelection, browseAnalysis, nextFinding, previousFinding, auditionFinding, stopFindingAudition, auditionNextFinding, addCueAtPosition, setStartAtFinding, setFinishAtFinding, cueSectionBoundaries, moveToFinding, selectFinding, addFindingCue, nextDownbeat, nextMusicSection, nextVocalEntry, selectFourBars, loopMusicalPhrase, nextSignificantChange, describeAnalysisSelection, compareAnalysisChannels, spatialAudioMix, readPluginDisplay
    case cancelProcessing
    case playbackOutput
    case resetMeterPeaks
    case generateTone, generateNoise, generateTextToSpeech, replaceSelectionWithTone, replaceSelectionWithNoise
    case seekBackwardTenthSecond, seekForwardTenthSecond, seekBackwardOneSecond, seekForwardOneSecond
    case seekBackwardTenSeconds, seekForwardTenSeconds, seekBackwardOneMinute, seekForwardOneMinute
    case seekBackwardTenMinutes, seekForwardTenMinutes, seekBackwardOneHour, seekForwardOneHour
    case insertSilence, findAudio, autoCue, skipBackward, skipForward, readLevels, readTrack, showShortcuts, customizeToolbar
    case waveFadeIn, waveFadeOut, waveInvert, waveReverse, waveOffset
    case waveLowpass, waveHighpass, waveGate, waveCompressor, waveEcho
    case waveReverb, wavePan, waveReduceVocals, processorDynamics, processorMultiband
    case processorMultichannel, processorStereoCenter, processorFrequencyBlend, processorVoiceOver, processorPlaybackRate
    case processorDoppler, processorAutoGain, processorShapeVolume, processorMaxMatch, processorSpectrum
    case processorInterpolate, processorOffset, processorSmoother, processorMatchVolume, processorLoudness
    case processorEqualizer, processorParametric, processorBandpass, processorBandstop, processorCompression
    case processorChannelMixer, processorFlanger, processorCensor, processorMechanize, processorPopClick
    case adaptiveDenoise, humRemoval, reduceReverb, mouthClicks, restoreGaps
    case processorSilenceReduction, processorPitch, processorTime, processorResample
    case exportSound, exportSelection, editEffectChain, editPluginChain, editMasterChain, batchFiles, batchSplitFiles, mergeFiles, albumAssembly, compareFiles, soundStatistics, splitCues, readCD
    case allChannels, selectChannels, toggleLeft, toggleRight, editCue, previousCueRange, trimSilence, crossfadeClipboard
    case bringRelatedWindows, returnToDocument, arrangeRelatedWindows
    case nextEditorArea, previousEditorArea, returnToEditorControl
    case openHelp, donate, showControl, switchControl, nextSoundWindow, recordSelection, recordDictation, dictationInput, pauseRecording, stopRecording
    case checkForUpdates, toggleAutomaticUpdates
    case quickRecord, openLatestTake, showQuickRecording, manageQuickRecordingPresets
    case playOne, playTwo, playThree, playFromPointer, playPointerRange, zoomPointerRange
    case setPreviewRange, markPreviewStart, markPreviewFinish, clearPreviewRange
    case selectionEnds, toggleFindingsLane, markFindingToReview, keepFinding, markFindingRepaired, repairClipping
    case shortcutHelp, assignFocusedShortcut
    case showEditStatus, showActivity, runCommand, measureCut, measureCutAllTracks
    case compareEdit, toggleSelectionControls, toggleTransportControls, togglePreviewRangeTool, restoreVisibleControls
    case toggleTimelineTrackHeaders, increaseTimelineTrackHeight, decreaseTimelineTrackHeight, resetTimelineTrackHeight
    case configureTimelineTrackHeaders
    case importTimeline, exportTimeline
    case effectsRack, projectSettings, sampleEditor, alignRecording, restoreSpeed
    case toggleTimelineRulerScrub, moveClipToTrack, importAudioIntoTrack
    case stageMarkedCut, stageMarkedGain, stageNamedCuts, stageNamedGain
    case chooseStagedRoomTone, stageFindingCut, stageFindingRoomTone, stageFindingRepair, repairCentre, reviewStagedEdits
    case newSound, newProject, openDocument, saveDocument, saveAs, closeDocument, showSettings
    case playPause, play, pause, stop, stopAndReturn, rewind, fastForward, seekBackward, seekForward
    case playSlowForward, playSlowBackward, playBeforePlayhead, playAfterPlayhead, playAroundPlayhead
    case markStart, markFinish, jumpToStart, jumpToFinish, jumpToBeginning, jumpToEnd
    case playSelection, previewCut, previewCutAllTracks, previewStart, previewFinish, playFromFinish, selectAll
    case cut, copy, paste, deleteSelection, cutAllTracks, deleteAllTracks, trim, mute, undo, redo, browseUndoHistory
    case zoomIn, zoomOut, zoomAll, zoomSelection, changeVolume, normalize, noiseReduction
    case toggleSpectrogram, inspectSpectrogram
    case chooseSpectrogramChannel, increaseSpectrogramHeight, decreaseSpectrogramHeight, resetSpectrogramHeight
    case setSpectralSelection, clearSpectralSelection, attenuateSpectralSelection
    case record, addCue, readPosition, readStart, readFinish, readLength, readChannels

    case trimBeginning, trimEnd, blendMarker, copySelectionToFile
    case pasteFileStart, pasteFileEnd, pasteFinish, pasteNew, mixClipboard
    case overwriteClipboard, replaceClipboard, goToTime, setSelection, selectView
    case previousSelection, storeSelection, recallSelection, pageBackward, pageForward
    case coarseStartEarlier, coarseStartLater, coarseFinishEarlier, coarseFinishLater
    case scrollBackward, scrollForward, nudgeStartEarlier, nudgeStartLater, nudgeFinishEarlier
    case nudgeFinishLater, startToBeginning, startToFinish, finishToStart, finishToEnd
    case snapStartToZeroCrossing, snapFinishToZeroCrossing, snapBothBracketsToZeroCrossings
    case cueAtStart, cueAtFinish, startToNextCue, startToPreviousCue, finishToNextCue
    case finishToPreviousCue, nextCueRange, zoomTenToOne, zoomOneToOne, zoomOneSecond
    case zoomTenSeconds, zoomOneMinute, zoomOneHour, previousZoom, specifyZoom
    case userZoom, verticalZoomIn, verticalZoomOut, verticalZoomAll, speedSlower
    case speedNormal, speedFaster, preserveSpeechPitch
    case browseWaveformMarkers, selectBetweenMarkers, cycleWaveformMark
    case previousMarker, nextMarker, renameLastMarker, auditionAroundMarker
    case saveNamedRange, browseNamedRanges

    // Keep the enum identity available to SwiftUI collections. Raw values remain the stored
    // names for bindings.
    var id: Self { self }

    /// Both identifiers have always shared the same export dialog. Keep
    /// the old shortcut usable while presenting a single visible action.
    var menuCommand: Self { self == .copySelectionToFile ? .exportSelection : self }

    var isUpdateCommand: Bool { self == .checkForUpdates || self == .toggleAutomaticUpdates }

    // Raw values are used in saved shortcut presets. Change visible wording here and keep
    // the existing raw value when an action is renamed.
    var title: String {
        switch self {
        case .toggleInspector: "Inspector"
        case .selectionDetails: "Selection Details"
        case .showTrackStatus: "Track Status"
        case .toggleMixer: "Mixer"
        case .toggleProjectOverview: "Project Overview"
        case .toggleAutomationLane: "Automation Lane"
        case .addDefaultTrack: "Add Track"
        case .linkTrackMoves: "Link Track Moves"
        case .unlinkTrackMoves: "Unlink Track Moves"
        case .setupRecording: "Set Up Recording…"
        case .masterGainMinus12: "Master Gain -12 dB"
        case .masterGainMinus6: "Master Gain -6 dB"
        case .masterGainMinus3: "Master Gain -3 dB"
        case .masterGainZero: "Master Gain 0 dB"
        case .masterGainPlus3: "Master Gain 3 dB"
        case .masterGainPlus6: "Master Gain 6 dB"
        case .analysisSettings: "Analysis Settings…"
        case .generatorSettings: "Generator Settings…"
        case .effectSettings: "Effect Settings…"
        case .checkProjectPlugins: "Recheck Project Plug-ins"
        case .mixAutomation: "Mix Automation…"
        case .timecodeReference: "Timecode and Video Reference…"
        case .readSMPTE: "Read SMPTE Timecode"
        case .floatEditorWindow: "Float Editor Window"
        case .commandMacros: "Command Macros…"
        case .newTrackSubfolder: "New Subfolder…"
        case .renameTrackFolder: "Rename Folder…"
        case .moveTrackFolder: "Move Folder…"
        case .addMonoTrack: "Mono Track"
        case .addStereoTrack: "Stereo Track"
        case .importReplace: "Import and Replace…"
        case .importCreate: "Import and Create…"
        case .shareSelection: "Share Selection…"
        case .shareProjectMix: "Share Project Mix…"
        case .shareProjectArchive: "Share Project Archive…"
        case .revealDocument: "Show Document in Finder"
        case .saveProjectAs: "Save Project As…"
        case .exportTracks: "Export Selected Tracks…"
        case .previousClip: "Previous Clip"
        case .nextClip: "Next Clip"
        case .readClipAtPlayhead: "Read Clip at Playhead"
        case .selectClipRange: "Select Clip Range"
        case .clipSettings: "Clip Settings…"
        case .alignClipStartToPlayhead: "Align Clip Start to Playhead"
        case .recordTake: "Record New Take"
        case .manageTakes: "Takes and Comping…"
        case .audioClipboards: "Audio Clipboards…"
        case .browseClipsAndCues: "Clips & Markers…"
        case .crossfadeAtCut: "Crossfade at Cut…"
        case .previousTrack: "Select Previous Track"
        case .nextTrack: "Select Next Track"
        case .extendTrackUp: "Extend Track Selection Up"
        case .extendTrackDown: "Extend Track Selection Down"
        case .toggleFocusedTrack: "Toggle Focused Track Selection"
        case .selectOnlyFocusedTrack: "Select Only Focused Track"
        case .splitAtPlayhead: "Split at Playhead"
        case .selectAllTracks: "Select All Tracks"
        case .readEditTarget: "Read Edit Target"
        case .newTrackFolder: "Move to New Folder…"
        case .moveTracksToFolder: "Move Tracks to Folder…"
        case .selectFolderTracks: "Select Tracks in Folder"
        case .renameTrack: "Rename Track…"
        case .muteTracks: "Mute or Unmute Selected Tracks"
        case .soloTracks: "Solo or Unsolo Selected Tracks"
        case .armTracks: "Arm or Disarm Selected Tracks"
        case .trackSettings: "Track Settings…"
        case .combineTracks: "Combine Selected Tracks"
        case .restoreCombinedTracks: "Restore Combined Tracks"
        case .convertTrackToMono: "Mix Stereo to Mono…"
        case .convertTrackToStereo: "Make Stereo from Mono"
        case .splitTrackToMono: "Split Channels into Two Mono Tracks"
        case .splitTrackToStereo: "Split Channels into Two Stereo Tracks"
        case .moveSelectionCloseGap: "Move Selection to New Track and Close Gap"
        case .moveSelectionLeaveSilence: "Move Selection to New Track and Leave Silence"
        case .editLeftChannel: "Left Only"
        case .editRightChannel: "Right Only"
        case .applySelectionPlugins: "Apply Plug-ins to Selection…"
        case .copyNoiseProfile: "Copy Noise Profile"
        case .trackEffects: "Track Effects…"
        case .expressionEvaluator: "Expression Evaluator…"
        case .measureSpeed: "Speed and Wow & Flutter…"
        case .speechConverter: "Speech Converter…"
        case .transcribeAudio: "Transcribe Audio…"
        case .openURL: "Open URL…"
        case .fileInformation: "File Information…"
        case .saveAllDocuments: "Save All"
        case .openRecentDocument: "Open Recent…"
        case .clearRecentDocuments: "Clear Recent Documents"
        case .generateTone: "Generate Tone…"
        case .generateNoise: "Generate Noise…"
        case .generateTextToSpeech: "Generate Text to Speech…"
        case .replaceSelectionWithTone: "Selection with Tone…"
        case .replaceSelectionWithNoise: "Selection with Noise…"
        case .seekBackwardTenthSecond, .seekForwardTenthSecond, .seekBackwardOneSecond, .seekForwardOneSecond,
             .seekBackwardTenSeconds, .seekForwardTenSeconds, .seekBackwardOneMinute, .seekForwardOneMinute,
             .seekBackwardTenMinutes, .seekForwardTenMinutes, .seekBackwardOneHour, .seekForwardOneHour:
            timeSeek.map { ($0.forward == self ? "Seek Forward " : "Seek Backward ") + $0.durationTitle } ?? rawValue
        case .insertSilence: "Insert Silence…"
        case .findAudio: "Find Audio…"
        case .autoCue: "Auto Mark…"
        case .skipBackward: "Skip Backward"
        case .skipForward: "Skip Forward"
        case .readLevels: "Read Channel Levels"
        case .readTrack: "Read Selected Tracks"
        case .showShortcuts: "Keyboard Shortcuts…"
        case .customizeToolbar: "Customise Toolbar…"
        case .trimBeginning: "Trim Beginning"
        case .trimEnd: "Trim End"
        case .blendMarker: "Blend at Bracket…"
        case .copySelectionToFile: "Copy Selection to File…"
        case .analyseTranscript: AnalysisMethod.transcript.rawValue
        case .analyseSpeechActivity: AnalysisMethod.speech.rawValue
        case .analyseSounds: AnalysisMethod.sounds.rawValue
        case .analyseQuality: AnalysisMethod.quality.rawValue
        case .analysePlaybackReview: AnalysisMethod.review.rawValue
        case .analyseMusic: AnalysisMethod.music.rawValue
        case .analyseLoudness: AnalysisMethod.loudness.rawValue
        case .toggleAnalysisPane: "Show Analysis Pane"
        case .focusAnalysisPane: "Focus Analysis Pane"
        case .focusAudioEditor: "Return to Audio Editor"
        case .openAnalysisCaptions: "Timed Captions…"
        case .findSimilarSelection: "Find Sounds Like Selection"
        case .browseAnalysis: "Open Analysis Window…"
        case .auditionNextFinding: "Audition Next Finding"
        case .addCueAtPosition: "Add Marker Here"
        case .setStartAtFinding: "Set Start at Finding"
        case .setFinishAtFinding: "Set Finish at Finding"
        case .cueSectionBoundaries: "Add Markers at Section Boundaries"
        case .nextFinding: "Next Finding"
        case .previousFinding: "Previous Finding"
        case .auditionFinding: "Audition Finding"
        case .stopFindingAudition: "Stop Finding Audition"
        case .moveToFinding: "Move Playhead to Finding"
        case .selectFinding: "Select Finding Range"
        case .addFindingCue: "Add Marker at Finding"
        case .nextDownbeat: "Next Downbeat"
        case .nextMusicSection: "Next Musical Section"
        case .nextVocalEntry: "Next Vocal Entry"
        case .selectFourBars: "Select Four Bars"
        case .loopMusicalPhrase: "Loop This Musical Phrase"
        case .nextSignificantChange: "Next Significant Level Change"
        case .describeAnalysisSelection: "Describe Selection…"
        case .compareAnalysisChannels: "Compare Channels…"
        case .spatialAudioMix: "Spatial Audio Mix…"
        case .readPluginDisplay: "Read Plug-in Display"
        case .cancelProcessing: "Cancel Audio Processing"
        case .playbackOutput: "Playback Output…"
        case .resetMeterPeaks: "Reset Peak Hold"
        case .pasteFileStart: "Paste at File Beginning"
        case .pasteFileEnd: "Paste at File End"
        case .pasteFinish: "Paste at Selection Finish"
        case .pasteNew: "Paste into New Sound"
        case .mixClipboard: "Mix Clipboard"
        case .overwriteClipboard: "Overwrite with Clipboard"
        case .replaceClipboard: "Replace with Clipboard"
        case .goToTime: "Go to Position…"
        case .setSelection: "Set Selection…"
        case .selectionEnds: "Selection Ends…"
        case .compareEdit: "Compare Edit…"
        case .restoreVisibleControls: "Restore Visible Controls"
        case .toggleSelectionControls: "Selection Playback Controls"
        case .toggleTransportControls: "Transport Controls"
        case .togglePreviewRangeTool: "Draw Preview Range"
        case .toggleTimelineTrackHeaders: "Show Track Headers"
        case .configureTimelineTrackHeaders: "Track Header Controls…"
        case .increaseTimelineTrackHeight: "Increase Track Height"
        case .decreaseTimelineTrackHeight: "Decrease Track Height"
        case .resetTimelineTrackHeight: "Reset Track Height"
        case .toggleTimelineRulerScrub: "Scrub Audio with the Ruler"
        case .moveClipToTrack: "Move Clip to Track…"
        case .alignRecording: "Align Recording…"
        case .restoreSpeed: "Restore Speed…"
        case .importTimeline: "Import Timeline…"
        case .exportTimeline: "Export Timeline…"
        case .effectsRack: "Effects Rack…"
        case .sampleEditor: "Sample Editor…"
        case .projectSettings: "Project Settings…"
        case .importAudioIntoTrack: "Import Audio into Track…"
        case .chooseStagedRoomTone: "Use Finding as Room Tone"
        case .stageMarkedCut: "Stage Cut from Selection"
        case .stageMarkedGain: "Stage Gain from Selection"
        case .stageNamedCuts: "Stage Cuts from Named Ranges"
        case .stageNamedGain: "Stage Gain from Named Ranges"
        case .stageFindingCut: "Stage Cut"
        case .stageFindingRoomTone: "Stage Room Tone Replacement"
        case .stageFindingRepair: "Stage Clipping Repair"
        case .repairCentre: "Repair Centre…"
        case .reviewStagedEdits: "Review Staged Edits…"
        case .toggleFindingsLane: "Show Findings Lanes"
        case .markFindingToReview: "Mark Finding for Review"
        case .keepFinding: "Keep Finding"
        case .markFindingRepaired: "Mark Finding Repaired"
        case .repairClipping: "Repair Clipping…"
        case .selectView: "Select Visible Range"
        case .previousSelection: "Previous Selection"
        case .storeSelection: "Store Selection Range"
        case .recallSelection: "Recall Selection Range"
        case .pageBackward: "Seek One Page Backward"
        case .pageForward: "Seek One Page Forward"
        case .scrollBackward: "Scroll View Backward"
        case .scrollForward: "Scroll View Forward"
        case .coarseStartEarlier: "Nudge Start Earlier by Coarse Step"
        case .coarseStartLater: "Nudge Start Later by Coarse Step"
        case .coarseFinishEarlier: "Nudge Finish Earlier by Coarse Step"
        case .coarseFinishLater: "Nudge Finish Later by Coarse Step"
        case .nudgeStartEarlier: "Nudge Start Earlier"
        case .nudgeStartLater: "Nudge Start Later"
        case .nudgeFinishEarlier: "Nudge Finish Earlier"
        case .nudgeFinishLater: "Nudge Finish Later"
        case .snapStartToZeroCrossing: "Snap Start to Zero Crossing"
        case .snapFinishToZeroCrossing: "Snap Finish to Zero Crossing"
        case .snapBothBracketsToZeroCrossings: "Snap Both Brackets to Zero Crossings"
        case .startToBeginning: "Move Start to Beginning"
        case .startToFinish: "Move Start to Finish"
        case .finishToStart: "Move Finish to Start"
        case .finishToEnd: "Move Finish to End"
        case .cueAtStart: "Add Marker at Selection Start"
        case .cueAtFinish: "Add Marker at Selection Finish"
        case .startToNextCue: "Move Start to Next Marker"
        case .startToPreviousCue: "Move Start to Previous Marker"
        case .finishToNextCue: "Move Finish to Next Marker"
        case .finishToPreviousCue: "Move Finish to Previous Marker"
        case .nextCueRange: "Select Next Marker Interval"
        case .zoomTenToOne: "Zoom 10:1"
        case .zoomOneToOne: "Zoom 1:1"
        case .zoomOneSecond: "Show One Second"
        case .zoomTenSeconds: "Show Ten Seconds"
        case .zoomOneMinute: "Show One Minute"
        case .zoomOneHour: "Show One Hour"
        case .previousZoom: "Previous Zoom"
        case .specifyZoom: "Specify Zoom…"
        case .userZoom: "Recall Custom Zoom"
        case .verticalZoomIn: "Increase Amplitude Scale"
        case .verticalZoomOut: "Decrease Amplitude Scale"
        case .verticalZoomAll: "Reset Amplitude Scale"
        case .speedSlower: "Decrease Playback Speed"
        case .preserveSpeechPitch: "Preserve Speech Pitch"
        case .speedNormal: "Normal Playback Speed"
        case .speedFaster: "Increase Playback Speed"
        case .allChannels: "Select All Channels"
        case .selectChannels: "Select Channels…"
        case .toggleLeft: "Toggle Left Channel"
        case .toggleRight: "Toggle Right Channel"
        case .editCue: "Add or Move Marker…"
        case .previousCueRange: "Select Previous Marker Interval"
        case .trimSilence: "Trim Silence…"
        case .exportSound: "Export Audio…"
        case .exportSelection: "Save Selection As…"
        case .editEffectChain: "Effect Chain Editor…"
        case .editPluginChain: "Plug-in Chain…"
        case .editMasterChain: "Master Plug-in Chain…"
        case .batchFiles: "Batch Processing…"
        case .batchSplitFiles: "Batch Split Audio…"
        case .mergeFiles: "File Merger…"
        case .albumAssembly: "Album and Transfer…"
        case .compareFiles: "Compare Files…"
        case .soundStatistics: "Amplitude Statistics…"
        case .splitCues: "Split at Markers…"
        case .readCD: "Read Audio CD Tracks…"
        case .waveFadeIn,
             .waveFadeOut,
             .waveInvert,
             .waveReverse,
             .waveOffset,
             .waveLowpass,
             .waveHighpass,
             .waveGate,
             .waveCompressor,
             .waveEcho,
             .waveReverb,
             .wavePan,
             .waveReduceVocals,
             .processorDynamics,
             .processorMultiband,
             .processorMultichannel,
             .processorStereoCenter,
             .processorFrequencyBlend,
             .processorVoiceOver,
             .processorPlaybackRate,
             .processorDoppler,
             .processorAutoGain,
             .processorShapeVolume,
             .processorMaxMatch,
             .processorSpectrum,
             .processorInterpolate,
             .processorOffset,
             .processorSmoother,
             .processorMatchVolume,
             .processorLoudness,
             .processorEqualizer,
             .processorParametric,
             .processorBandpass,
             .processorBandstop,
             .processorCompression,
             .processorChannelMixer,
             .processorFlanger,
             .processorCensor,
             .processorMechanize,
             .adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps,
             .processorPopClick,
             .processorSilenceReduction,
             .processorPitch,
             .processorTime,
             .processorResample:
            (effectDefinition?.title ?? rawValue) + "…"
        case .crossfadeClipboard: "Crossfade Clipboard…"
        case .recordSelection: "Record in Selection…"
        case .recordDictation: "Record Dictation"
        case .dictationInput: "Dictation Input…"
        case .pauseRecording: "Pause or Resume Recording"
        case .stopRecording: "Stop Recording"
        case .quickRecord: "Quick Record"
        case .openLatestTake: "Open Latest Take"
        case .showQuickRecording: "Quick Recording…"
        case .manageQuickRecordingPresets: "Recording Presets…"
        case .bringRelatedWindows: "Bring Related Windows Forward"
        case .returnToDocument: "Return to Document"
        case .arrangeRelatedWindows: "Arrange Related Windows on This Screen"
        case .nextEditorArea: "Focus Next Editor Area"
        case .previousEditorArea: "Focus Previous Editor Area"
        case .returnToEditorControl: "Return to Starting Control"
        case .switchControl: "Switch Between Waveform and Control"
        case .nextSoundWindow: "Next Sound Document"
        case .openHelp: "AUdit Help"
        case .donate: "Donate to AUdit"
        case .checkForUpdates: "Check for Updates…"
        case .toggleAutomaticUpdates: "Automatically Check for Updates"
        case .showControl: "Control Window"
        case .playOne: "Play 1"
        case .playTwo: "Play 2"
        case .playThree: "Play 3"
        case .playFromPointer: "Play from Pointer"
        case .playPointerRange: "Play Preview Range"
        case .zoomPointerRange: "Zoom to Preview Range"
        case .toggleSpectrogram: "Show Spectrogram"
        case .inspectSpectrogram: "Inspect Spectrogram…"
        case .chooseSpectrogramChannel: "Spectrogram Channel…"
        case .increaseSpectrogramHeight: "Increase Spectrogram Height"
        case .decreaseSpectrogramHeight: "Decrease Spectrogram Height"
        case .resetSpectrogramHeight: "Reset Spectrogram Height"
        case .setSpectralSelection: "Set Spectral Selection…"
        case .clearSpectralSelection: "Clear Spectral Selection"
        case .attenuateSpectralSelection: "Attenuate Spectral Selection…"
        case .setPreviewRange: "Set Preview Range…"
        case .markPreviewStart: "Set Preview Start"
        case .markPreviewFinish: "Set Preview Finish"
        case .clearPreviewRange: "Clear Preview Range"
        case .showEditStatus: "Show Edit Status"
        case .showActivity: "Activity"
        case .shortcutHelp: "Shortcut Help"
        case .assignFocusedShortcut: "Assign Shortcut to Focused Control…"
        case .runCommand: "Run Command…"
        case .measureCut: "Measure Preview Cut…"
        case .measureCutAllTracks: "Measure Preview Cut in All Tracks…"
        case .newSound: "New Sound"
        case .newProject: "New Project"
        case .openDocument: "Open…"
        case .saveDocument: "Save"
        case .saveAs: "Save As…"
        case .closeAllDocuments: "Close All Documents"
        case .cascadeDocuments: "Cascade Document Windows"
        case .tileDocumentsHorizontally: "Tile Document Windows Horizontally"
        case .tileDocumentsVertically: "Tile Document Windows Vertically"
        case .closeDocument: "Close Window"
        case .showSettings: "Settings…"
        case .playPause: "Play or Pause"
        case .play: "Play"
        case .pause: "Pause"
        case .stop: "Stop"
        case .stopAndReturn: "Stop and Return"
        case .rewind: "Rewind"
        case .fastForward: "Fast Forward"
        case .playSlowForward: "Slow Playback Forward"
        case .playSlowBackward: "Slow Playback Backward"
        case .seekBackward: "Seek Backward"
        case .seekForward: "Seek Forward"
        case .markStart: "Set Selection Start"
        case .markFinish: "Set Selection Finish"
        case .jumpToStart: "Go to Selection Start"
        case .jumpToFinish: "Go to Selection Finish"
        case .jumpToBeginning: "Go to Beginning"
        case .jumpToEnd: "Go to End"
        case .playSelection: "Play Selection"
        case .playBeforePlayhead: "Play One Second Before Playhead"
        case .playAfterPlayhead: "Play One Second After Playhead"
        case .playAroundPlayhead: "Audition Around Playhead"
        case .previewCut: "Preview Cut"
        case .previewCutAllTracks: "Preview Cut in All Tracks"
        case .previewStart: "Preview Before Start"
        case .previewFinish: "Preview Before Finish"
        case .playFromFinish: "Play from Selection Finish"
        case .selectAll: "Select All"
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .deleteSelection: "Delete Selection"
        case .cutAllTracks: "Cut in All Tracks"
        case .deleteAllTracks: "Delete in All Tracks"
        case .trim: "Trim to Selection"
        case .mute: "Selection with Silence"
        case .undo: "Undo"
        case .redo: "Redo"
        case .browseUndoHistory: "Undo History…"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .zoomAll: "Show Entire File"
        case .zoomSelection: "Zoom to Selection"
        case .changeVolume: "Change Volume…"
        case .normalize: "Peak Normalise…"
        case .noiseReduction: "Noise Reduction…"
        case .record: "Record…"
        case .addCue: "Add Marker at Playhead"
        case .readChannels: "Read Selected Channels"
        case .readPosition: "Read Playhead"
        case .readStart: "Read Selection Start"
        case .readFinish: "Read Selection Finish"
        case .readLength: "Read Selection Length"
        case .cycleWaveformMark: "Cycle Waveform Marks"
        case .browseWaveformMarkers: "Markers…"
        case .selectBetweenMarkers: "Select Between Markers…"
        case .previousMarker: "Go to Previous Marker"
        case .nextMarker: "Go to Next Marker"
        case .renameLastMarker: "Rename Last Marker…"
        case .auditionAroundMarker: "Audition Around Marker"
        case .saveNamedRange: "Save Named Range…"
        case .browseNamedRanges: "Named Ranges…"
        }
    }

    // Restrict key repeat to actions intended to run on successive key-downs.
    var allowsRepeat: Bool {
        switch self {
        case .seekBackward, .seekForward, .zoomIn, .zoomOut, .nudgeStartEarlier, .nudgeStartLater, .nudgeFinishEarlier, .nudgeFinishLater, .coarseStartEarlier, .coarseStartLater, .coarseFinishEarlier, .coarseFinishLater, .pageBackward, .pageForward, .scrollBackward, .scrollForward: true
        default: timeSeek != nil
        }
    }
}


extension EditorCommand {
    /// These values also identify the former project strip menu actions.
    static let masterGainCommands: [Self] = [.masterGainMinus12, .masterGainMinus6, .masterGainMinus3, .masterGainZero, .masterGainPlus3, .masterGainPlus6]

    var masterGainDB: Double? {
        switch self {
        case .masterGainMinus12: -12
        case .masterGainMinus6: -6
        case .masterGainMinus3: -3
        case .masterGainZero: 0
        case .masterGainPlus3: 3
        case .masterGainPlus6: 6
        default: nil
        }
    }
}
