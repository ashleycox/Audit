import AppKit
import AVFAudio

@MainActor
final class ApplicationMenus: NSObject, NSMenuItemValidation, NSMenuDelegate {
    // Validation contexts for another window never install a menu bar.
    private lazy var bar = NSMenu()
    private var macroTargets = Set<ShortcutTarget>()
    private var commandItems: [NSMenuItem] = []
    // Toolbar validation and Run Command repeatedly resolve the same
    // identifiers. Index the normal menu location once, separately from
    // the Option-key alternates that also receive shortcut updates.
    private var primaryItems: [EditorCommand: NSMenuItem] = [:]
    // Capture only native actions installed by this app. AppKit adds a
    // changing list of documents to Window, indexed separately by identity.
    private var nativeCommands: [NSMenuItem] = []
    private var nativeItems: [NativeMenuShortcut: NSMenuItem] = [:]
    var commandDefaults: UserDefaults { shortcuts.defaults }
    private let shortcuts: ShortcutStore
    private let softwareUpdater: (any UpdateControlling)?
    private let openExternalURL: (URL) -> Bool
    let keyWindow: () -> NSWindow?
    init(shortcuts: ShortcutStore = .shared, softwareUpdater: (any UpdateControlling)? = nil,
         openExternalURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
         keyWindow: @escaping () -> NSWindow? = { NSApp.keyWindow }) {
        self.shortcuts = shortcuts
        self.softwareUpdater = softwareUpdater
        self.openExternalURL = openExternalURL
        self.keyWindow = keyWindow
        super.init()
    }
    var document: NSDocument? { keyWindow()?.windowController?.document as? NSDocument ?? ApplicationActions.current }
    private var analysisDocument: NSDocument? { AnalysisWindows.target(document, in: keyWindow()) }
    private var historyDocument: NSDocument? { UndoHistoryWindows.target(in: keyWindow()) }
    private var editor: EditorSession? { (document as? SoundDocument)?.session }
    private var timeline: TimelineSession? { document?.activeTimeline }
    private var text: NSTextView? { keyWindow()?.firstResponder as? NSTextView }
    private var canCheckForUpdates: Bool {
        // Sparkle presents its own windows. Wait for any current modal review to finish.
        let window = keyWindow()
        return softwareUpdater?.canCheckForUpdates == true && window?.attachedSheet == nil
            && window?.sheetParent == nil && NSApp.modalWindow == nil
    }

    func install() {
        ApplicationActions.auxiliaryMenus = self
        InterfaceShortcuts.shared.register(UndoHistoryWindows.shortcutTargets)
        InterfaceShortcuts.shared.register(RecordingMenuController.shortcutTargets)
        InterfaceShortcuts.shared.register(BatchSplitShortcuts.targets)
        InterfaceShortcuts.shared.register(SpeedMeasurementShortcuts.targets)
        InterfaceShortcuts.shared.register(BatchSplitPresetControls.shortcutTargets)
        InterfaceShortcuts.shared.register(AlbumView.shortcutTargets)
        InterfaceShortcuts.shared.register(CompressedEditView.targets.union([CompressedEditView.openTarget]))
        InterfaceShortcuts.shared.register(AnalysisBrowser.editingTargets)
        InterfaceShortcuts.shared.register(CommandPaletteView.targets)
        InterfaceShortcuts.shared.register(NewDocumentView.targets)
        InterfaceShortcuts.shared.register(PrepareShareView.shortcutTargets)
        InterfaceShortcuts.shared.register(SpectrogramInspector.shortcutTargets)
        InterfaceShortcuts.shared.register(SpectrogramChannelSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(SpectralSelectionSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(SpectralAttenuationSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(ClipInspector.shortcutTargets)
        InterfaceShortcuts.shared.register(TimelineCrossfadeSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(TimelineBrowser.shortcutTargets)
        InterfaceShortcuts.shared.register(TrackHeaderControls.shortcutTargets)
        InterfaceShortcuts.shared.register(WaveformMarkerList.shortcutTargets)
        InterfaceShortcuts.shared.register(MarkerSelectionSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(NamedRangesView.shortcutTargets)
        InterfaceShortcuts.shared.register(NamedRangeNameSheet.shortcutTargets)
        InterfaceShortcuts.shared.register(BatchReviewView.targets)
        InterfaceShortcuts.shared.register(MacroReviewView.targets)
        InterfaceShortcuts.shared.register(EditTargetSheet.targets)
        InterfaceShortcuts.shared.register(MediaReviewView.targets)
        InterfaceShortcuts.shared.register(NavigationFields.rangeBoundsShortcutTargets)
        InterfaceShortcuts.shared.register(ExportRangeFields.namedRangeShortcutTargets)
        InterfaceShortcuts.shared.register(DeliveryVerificationShortcuts.targets)
        InterfaceShortcuts.shared.register(SelectionEndsView.shortcutTargets)
        InterfaceShortcuts.shared.register(EditComparisonView.shortcutTargets)
        InterfaceShortcuts.shared.register(StagedEditsView.shortcutTargets)
        InterfaceShortcuts.shared.register(EditingSheetShortcuts.targets)
        InterfaceShortcuts.shared.register(TrackShortcutCatalogue.targets)
        InterfaceShortcuts.shared.register(WaveformShortcutCatalogue.targets)
        InterfaceShortcuts.shared.register(RecordingShortcutCatalogue.targets)
        InterfaceShortcuts.shared.register(SettingsReviewShortcuts.targets)
        InterfaceShortcuts.shared.register(AnalysisFindingsView.shortcutTargets)
        InterfaceShortcuts.shared.register(AnalysisBrowser.measurementShortcutTargets)
        InterfaceShortcuts.shared.register(AnalysisClippingRepairView.shortcutTargets)
        let app = menu("AUdit")
        item("About AUdit", in: app, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        if softwareUpdater != nil { add([.checkForUpdates, .toggleAutomaticUpdates], to: app) }
        app.addItem(.separator())
        add([.showSettings, .runCommand], to: app)
        app.addItem(.separator())
        add([.showShortcuts, .assignFocusedShortcut, .shortcutHelp, .shortcutPractice], to: app)
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = app.addItem(withTitle: "Services", action: nil, keyEquivalent: ""); servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        nativeItem(.hide, in: app)
        nativeItem(.hideOthers, in: app)
        item("Show All", in: app, action: #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator()); nativeItem(.quit, in: app)

        let file = menu("File")
        add([.newSound, .newProject], to: submenu("New", in: file))
        add([.openDocument, .openURL, .openRecentDocument, .clearRecentDocuments], to: file)
        file.addItem(.separator())
        add([.closeDocument, .closeAllDocuments, .saveDocument, .saveAs, .saveProjectAs, .saveAllDocuments], to: file)
        file.addItem(.separator())
        let imports = submenu("Import", in: file)
        add([.importCreate, .importAudioIntoTrack, .importReplace, .importTimeline], to: imports)
        add([.exportSound, .exportSelection, .exportTracks, .exportTimeline], to: file)
        add([.shareSelection, .shareProjectMix, .shareProjectArchive], to: submenu("Share", in: file))
        file.addItem(.separator())
        add([.fileInformation, .projectSettings, .revealDocument], to: file)

        let edit = menu("Edit")
        add([.undo, .redo, .browseUndoHistory], to: edit); edit.addItem(.separator())
        command(.cut, in: edit)
        let alternateCut = command(.cutAllTracks, in: edit)
        alternateCut.isAlternate = true; alternateCut.keyEquivalentModifierMask = [.option, .command]
        add([.copy, .paste, .deleteSelection], to: edit)
        let alternateDelete = command(.deleteAllTracks, in: edit)
        alternateDelete.isAlternate = true; alternateDelete.keyEquivalentModifierMask = [.option]
        add([.selectAll, .trim], to: edit)
        edit.addItem(.separator())
        let selection = submenu("Selection", in: edit)
        add([.selectionDetails, .setSelection, .markStart, .markFinish, .selectionEnds, .selectBetweenMarkers, .saveNamedRange], to: selection)
        selection.addItem(.separator())
        add([.selectView, .previousSelection, .storeSelection, .recallSelection, .togglePreviewRangeTool], to: selection)
        selection.addItem(.separator())
        add([.setSpectralSelection, .clearSpectralSelection], to: selection)
        selection.addItem(.separator())
        add([.trimBeginning, .trimEnd, .blendMarker], to: selection)
        let adjust = submenu("Adjust Selection", in: edit)
        add(EditorCommand.snapBrackets, to: adjust)
        adjust.addItem(.separator())
        add([.nudgeStartEarlier, .nudgeStartLater, .coarseStartEarlier, .coarseStartLater, .startToBeginning, .startToFinish], to: adjust)
        adjust.addItem(.separator())
        add([.nudgeFinishEarlier, .nudgeFinishLater, .coarseFinishEarlier, .coarseFinishLater, .finishToStart, .finishToEnd], to: adjust)
        let channels = submenu("Channels", in: edit, previousPath: ["View", "Selection, Cues and Zoom"])
        add([.selectChannels, .allChannels, .editLeftChannel, .editRightChannel, .toggleLeft, .toggleRight], to: channels)
        let replace = submenu("Replace", in: edit)
        add([.mute, .replaceSelectionWithTone, .replaceSelectionWithNoise], to: replace)
        add([.compareEdit, .sampleEditor], to: edit)
        edit.addItem(.separator())
        command(.audioClipboards, in: edit)
        let clipboard = submenu("Clipboard Operations", in: edit)
        add([.pasteFileStart, .pasteFileEnd, .pasteFinish, .pasteNew], to: clipboard)
        clipboard.addItem(.separator())
        add([.mixClipboard, .crossfadeClipboard, .overwriteClipboard, .replaceClipboard], to: clipboard)
        let macros = submenu("Macros", in: edit)
        populateMacros(macros)
        let view = menu("View")
        add([.toggleInspector, .toggleMixer, .toggleProjectOverview, .toggleAutomationLane], to: view)
        view.addItem(.separator())
        command(.browseNamedRanges, in: view)
        let cues = submenu("Markers", in: view, previousPath: ["View", "Cues"])
        add([.browseWaveformMarkers, .cycleWaveformMark, .addCue, .editCue, .renameLastMarker, .cueAtStart, .cueAtFinish, .autoCue], to: cues)
        cues.addItem(.separator())
        add([.previousMarker, .nextMarker, .auditionAroundMarker], to: cues)
        cues.addItem(.separator())
        add([.previousCueRange, .nextCueRange, .startToPreviousCue, .startToNextCue,
             .finishToPreviousCue, .finishToNextCue], to: cues)
        let zoom = submenu("Zoom", in: view)
        add([.zoomIn, .zoomOut, .zoomAll, .zoomSelection, .zoomPointerRange, .previousZoom], to: zoom)
        zoom.addItem(.separator())
        add([.zoomTenToOne, .zoomOneToOne, .zoomOneSecond, .zoomTenSeconds, .zoomOneMinute, .zoomOneHour,
             .specifyZoom, .userZoom], to: zoom)
        zoom.addItem(.separator())
        add([.verticalZoomIn, .verticalZoomOut, .verticalZoomAll, .scrollBackward, .scrollForward], to: zoom)
        add([.increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight], to: zoom)
        view.addItem(.separator())
        add([.toggleSpectrogram, .inspectSpectrogram, .chooseSpectrogramChannel], to: view)
        let spectrogramHeight = submenu("Spectrogram Height", in: view)
        add([.increaseSpectrogramHeight, .decreaseSpectrogramHeight, .resetSpectrogramHeight], to: spectrogramHeight)
        view.addItem(.separator())
        add([.timecodeReference, .readSMPTE], to: view)
        InterfaceShortcuts.shared.register(TimecodeView.targets)
        view.addItem(.separator())
        add([.toggleSelectionControls, .toggleTransportControls, .toggleTimelineTrackHeaders,
             .configureTimelineTrackHeaders, .toggleTimelineRulerScrub, .restoreVisibleControls], to: view)
        add([.customizeToolbar, .resetMeterPeaks], to: view)

        let control = menu("Transport", previousTitle: "Control")
        add([.playPause, .play, .pause, .stop, .stopAndReturn, .playSelection, .previewCut], to: control)
        control.addItem(.separator())
        add([.record, .setupRecording, .pauseRecording, .stopRecording, .recordSelection, .recordDictation, .dictationInput, .recordTake, .manageTakes], to: control)
        add([.quickRecord, .openLatestTake, .showQuickRecording, .manageQuickRecordingPresets], to: submenu("Quick Recording", in: control, previousPath: ["Controls", "Quick Recording"]))
        control.addItem(.separator())
        add([.rewind, .fastForward, .playSlowBackward, .playSlowForward], to: control)
        let navigate = submenu("Navigate", in: control, previousPath: ["View", "Navigate"])
        add([.goToTime, .findAudio, .jumpToBeginning, .jumpToEnd, .jumpToStart, .jumpToFinish], to: navigate)
        navigate.addItem(.separator())
        add([.seekBackward, .seekForward, .pageBackward, .pageForward, .skipBackward, .skipForward], to: navigate)
        let backward = submenu("Seek Backward by Time", in: navigate, previousPath: ["Control", "Navigate", "Seek Backward by Time"])
        let forward = submenu("Seek Forward by Time", in: navigate, previousPath: ["Control", "Navigate", "Seek Forward by Time"])
        for interval in TimeSeek.intervals {
            command(interval.backward, in: backward).title = interval.durationTitle
            command(interval.forward, in: forward).title = interval.durationTitle
        }
        let playback = submenu("Playback Ranges", in: control, previousPath: ["Control", "Playback Ranges"])
        add([.playOne, .playTwo, .playThree, .playFromPointer, .playPointerRange,
             .playBeforePlayhead, .playAfterPlayhead, .playAroundPlayhead], to: playback)
        playback.addItem(.separator())
        add([.previewStart, .previewFinish, .playFromFinish, .measureCut], to: playback)
        playback.addItem(.separator())
        add([.setPreviewRange, .markPreviewStart, .markPreviewFinish, .clearPreviewRange], to: playback)
        add([.speedSlower, .speedNormal, .speedFaster, .preserveSpeechPitch], to: submenu("Playback Speed", in: control, previousPath: ["Control", "Playback Speed"]))
        control.addItem(.separator())
        add([.playbackOutput, .showControl, .cancelProcessing], to: control)

        // Keep existing shortcut identities even where a group has moved to another menu.
        let tracks = submenu("Tracks", in: bar, previousPath: ["Edit", "Tracks"])
        InterfaceShortcuts.shared.register(MixAutomationView.targets)
        add([.addDefaultTrack, .addMonoTrack, .addStereoTrack], to: tracks)
        tracks.addItem(.separator())
        add([.trackSettings, .renameTrack, .showTrackStatus, .muteTracks, .soloTracks, .armTracks], to: tracks)
        let clips = submenu("Clips", in: tracks, previousPath: ["Edit", "Tracks", "Clips"])
        add([.browseClipsAndCues, .previousClip, .nextClip, .selectClipRange], to: clips)
        clips.addItem(.separator())
        add([.clipSettings, .splitAtPlayhead, .alignClipStartToPlayhead, .crossfadeAtCut, .moveClipToTrack], to: clips)
        let trackSelection = submenu("Selection", in: tracks)
        add([.previousTrack, .nextTrack, .extendTrackUp, .extendTrackDown, .toggleFocusedTrack,
             .selectOnlyFocusedTrack, .selectAllTracks], to: trackSelection)
        let allTracks = submenu("All Tracks", in: tracks, previousPath: ["Edit", "All Tracks"])
        add([.previewCutAllTracks, .measureCutAllTracks, .cutAllTracks, .deleteAllTracks], to: allTracks)
        tracks.addItem(.separator())
        let folders = submenu("Folders", in: tracks, previousPath: ["Edit", "Tracks", "Folders"])
        add([.newTrackFolder, .newTrackSubfolder, .moveTracksToFolder, .selectFolderTracks, .renameTrackFolder, .moveTrackFolder], to: folders)
        add([.convertTrackToMono, .convertTrackToStereo, .splitTrackToMono, .splitTrackToStereo], to: submenu("Channels", in: tracks))
        add([.linkTrackMoves, .unlinkTrackMoves, .moveSelectionCloseGap, .moveSelectionLeaveSilence,
             .combineTracks, .restoreCombinedTracks], to: tracks)
        tracks.addItem(.separator())
        command(.mixAutomation, in: tracks)
        let master = submenu("Master Gain", in: tracks)
        for adjustment in EditorCommand.masterGainCommands {
            command(adjustment, in: master).title = String(Int(adjustment.masterGainDB ?? 0)) + " dB"
        }
        command(.checkProjectPlugins, in: tracks)

        let effect = menu("Effects", previousTitle: "Effect")
        add([.changeVolume, .normalize, .noiseReduction, .attenuateSpectralSelection], to: effect)
        command(.copyNoiseProfile, in: effect)
        effect.addItem(.separator())
        // Group by the sound change, regardless of which processor
        // implements it. Keep the identities of existing menu headings.
        for section in EffectMenuSection.all {
            let previous = section.previousTitle.map { ["Effect", $0] }
            add(section.commands, to: submenu(section.title, in: effect, previousPath: previous))
        }
        effect.addItem(.separator())
        add([.effectsRack, .editEffectChain, .editPluginChain, .applySelectionPlugins], to: effect)
        effect.addItem(.separator())
        add([.trackEffects, .editMasterChain, .readPluginDisplay], to: effect)

        command(.effectSettings, in: effect)

        let oldAnalysis = ["Tools", "Audio Analysis"]
        let analysis = submenu("Analysis", in: bar, previousPath: oldAnalysis)
        add([.toggleAnalysisPane, .focusAnalysisPane, .focusAudioEditor, .browseAnalysis, .openAnalysisCaptions], to: analysis)
        analysis.addItem(.separator())
        add(AnalysisMethod.quickCommands, to: submenu("Run Analysis", in: analysis))
        add([.describeAnalysisSelection, .findSimilarSelection], to: analysis)
        analysis.addItem(.separator())
        let findings = submenu("Findings", in: analysis, previousPath: oldAnalysis + ["Findings"])
        command(.toggleFindingsLane, in: findings)
        add([.markFindingToReview, .keepFinding, .markFindingRepaired], to: submenu("Review Status", in: findings))
        findings.addItem(.separator())
        add([.nextFinding, .previousFinding, .auditionFinding, .auditionNextFinding, .stopFindingAudition], to: findings)
        findings.addItem(.separator())
        add([.moveToFinding, .setStartAtFinding, .setFinishAtFinding, .selectFinding, .addFindingCue, .addCueAtPosition], to: findings)
        command(.repairCentre, in: findings)
        command(.repairClipping, in: findings)
        let stagedEdits = submenu("Staged Edits", in: analysis, previousPath: ["Analysis", "Findings", "Staged Edits"])
        command(.reviewStagedEdits, in: stagedEdits)
        stagedEdits.addItem(.separator())
        add([.stageMarkedCut, .stageMarkedGain, .stageNamedCuts, .stageNamedGain], to: stagedEdits)
        stagedEdits.addItem(.separator())
        add([.stageFindingCut, .stageFindingRoomTone, .stageFindingRepair, .chooseStagedRoomTone], to: stagedEdits)
        let music = submenu("Music", in: analysis, previousPath: oldAnalysis + ["Music"])
        add([.nextDownbeat, .nextMusicSection, .nextVocalEntry, .selectFourBars, .loopMusicalPhrase, .cueSectionBoundaries], to: music)
        let measurements = submenu("Measurements", in: analysis, previousPath: oldAnalysis + ["Measurements"])
        add([.compareAnalysisChannels, .nextSignificantChange], to: measurements)
        analysis.addItem(.separator())
        add([.soundStatistics, .measureSpeed, .alignRecording, .restoreSpeed, .transcribeAudio, .spatialAudioMix], to: analysis)
        analysis.addItem(.separator())
        command(.analysisSettings, in: analysis)

        let tool = menu("Tools", previousTitle: "Tool")
        let generate = submenu("Generate", in: tool, previousPath: ["Generate"])
        command(.generateTone, in: generate).title = "Tone…"
        command(.generateNoise, in: generate).title = "Noise…"
        command(.generateTextToSpeech, in: generate).title = "Text to Speech…"
        command(.insertSilence, in: generate)
        generate.addItem(.separator())
        command(.generatorSettings, in: generate)
        tool.addItem(.separator())
        SoundTools.configure { [weak self] in self?.editor }
        add([.batchFiles, .batchSplitFiles, .splitCues, .mergeFiles, .compareFiles, .albumAssembly, .readCD], to: tool)
        tool.addItem(.separator())
        add([.expressionEvaluator, .speechConverter], to: tool)
        tool.addItem(.separator())
        let read = submenu("Read Aloud", in: tool, previousPath: ["Tool", "Read Aloud"])
        add([.readPosition, .readStart, .readFinish, .readLength, .readChannels, .readLevels, .readTrack, .readClipAtPlayhead, .readEditTarget], to: read)

        // Keep the main headings under AppKit validation. Manually validating
        // their child groups lets disabled menus become available again as
        // soon as the selection changes, even with a custom key equivalent.
        for group in [imports, macros, selection, adjust, channels, replace, clipboard, cues, zoom,
                      spectrogramHeight, navigate, playback, tracks, effect, analysis, tool] {
            configureCommandMenu(group)
        }

        let window = menu("Window")
        add([.nextSoundWindow, .switchControl], to: window)
        add([.nextEditorArea, .previousEditorArea, .returnToEditorControl], to: window)
        window.addItem(.separator())
        command(.showEditStatus, in: window)
        command(.showActivity, in: window)
        window.addItem(.separator())
        add([.bringRelatedWindows, .returnToDocument, .arrangeRelatedWindows], to: window)
        window.addItem(.separator())
        add([.cascadeDocuments, .tileDocumentsHorizontally, .tileDocumentsVertically], to: window)
        window.addItem(.separator())
        nativeItem(.minimise, in: window)
        item("Zoom", in: window, action: #selector(NSWindow.performZoom(_:)))
        item("Move Tab to New Window", in: window, action: #selector(NSWindow.moveTabToNewWindow(_:)))
        item("Merge All Windows", in: window, action: #selector(NSWindow.mergeAllWindows(_:)))
        command(.floatEditorWindow, in: window)
        window.addItem(.separator()); NSApp.windowsMenu = window
        let help = menu("Help")
        command(.openHelp, in: help)
        help.addItem(.separator())
        command(.donate, in: help)
        NSApp.helpMenu = help; NSApp.mainMenu = bar
        HelpTags.apply(to: bar)
        updateEquivalents()
        NotificationCenter.default.addObserver(self, selector: #selector(updateEquivalents), name: .editorShortcutsChanged, object: nil)
    }

    private func configureCommandMenu(_ menu: NSMenu) {
        menu.autoenablesItems = false
        menu.delegate = self
        for child in menu.items.compactMap(\.submenu) { configureCommandMenu(child) }
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        _ = updateCommandAvailability(in: menu)
        HelpTags.apply(to: menu, timeline: timeline)
    }

    private func updateCommandAvailability(in menu: NSMenu) -> Bool {
        var hasAvailableCommand = false
        for item in menu.items where !item.isSeparatorItem {
            // AppKit reports disabled descendants while a submenu heading is disabled.
            // Compute availability from the document so the heading can become enabled again.
            let available = item.submenu.map(updateCommandAvailability(in:)) ?? validateMenuItem(item)
            item.isEnabled = available
            if available { hasAvailableCommand = true }
        }
        return hasAvailableCommand
    }

    private func menu(_ name: String, previousTitle: String? = nil) -> NSMenu {
        submenu(name, in: bar, previousPath: previousTitle.map { [$0] })
    }
    private func submenu(_ name: String, in menu: NSMenu, previousPath: [String]? = nil) -> NSMenu {
        let item = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
        let child = NSMenu(title: name)
        item.submenu = child
        if let previousPath, let oldName = previousPath.last {
            let oldContext = previousPath.count == 1 ? "Menu Bar" : previousPath.dropLast().joined(separator: " › ")
            let context = menu === bar ? "Menu Bar" : sequence(first: menu, next: { $0.supermenu })
                .prefix { $0 !== self.bar }.map(\.title).reversed().joined(separator: " › ")
            item.representedObject = ShortcutTarget(kind: "menu", context: oldContext, name: oldName, action: "Open Menu",
                                                    label: name, contextLabel: context)
        }
        return child
    }
    @discardableResult private func item(_ title: String, in menu: NSMenu, action: Selector, target: AnyObject? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = target
        if target == nil { nativeCommands.append(item) }
        return item
    }
    private func nativeItem(_ shortcut: NativeMenuShortcut, in menu: NSMenu) {
        // AppKit synthesizes Command-M for a miniaturize item initialized with an empty key.
        // Storing the explicit equivalent makes a later empty assignment take effect as well.
        let item = menu.addItem(withTitle: shortcut.rawValue, action: shortcut.selector, keyEquivalent: shortcut.factoryChord.menuKey)
        item.keyEquivalentModifierMask = shortcut.factoryChord.modifierFlags
        item.representedObject = shortcut
        nativeItems[shortcut] = item
        nativeCommands.append(item)
    }
    private func add(_ commands: [EditorCommand], to menu: NSMenu) { for cmd in commands { command(cmd, in: menu) } }
    @discardableResult private func command(_ cmd: EditorCommand, in menu: NSMenu) -> NSMenuItem {
        let result = item(cmd.title, in: menu, action: #selector(dispatch(_:)), target: self)
        // Keep the command identity independent of its current display title. Validation,
        // dispatch and shortcut updates all recover the command from this value.
        result.representedObject = cmd.rawValue
        commandItems.append(result)
        primaryItems[cmd] = result
        return result
    }

    @objc private func updateEquivalents() {
        for (native, item) in nativeItems {
            let target = native.target
            // AppKit dispatches the protected factory key itself. The event router handles alternate
            // assignments and checks text focus before dispatching a key used for typing or editing.
            let available = shortcuts.shortcuts(for: target).filter { $0.availableDuringTextEntry && !ShortcutStore.isReserved($0, for: target) }
            let chord = available.first { $0 == native.factoryChord } ?? available.first
            item.keyEquivalent = chord?.menuKey ?? ""
            item.keyEquivalentModifierMask = chord?.modifierFlags ?? []
        }
        for item in commandItems {
            guard let key = item.representedObject as? String, let cmd = EditorCommand(rawValue: key) else { continue }
            let equivalents = cmd.menuShortcuts(in: shortcuts).filter { $0.heldKey == nil }
            // AppKit shows the all-track alternate only when it is an Option variant of the
            // corresponding base key. An independent assignment remains available through
            // the shortcut router.
            if item.isAlternate {
                let base: EditorCommand = cmd == .cutAllTracks ? .cut : .deleteSelection
                let baseKeys = shortcuts.availableShortcuts(for: base).filter { $0.heldKey == nil }
                if let chord = equivalents.first(where: { alternate in
                    baseKeys.contains { alternate.key == $0.key && alternate.modifiers == $0.modifiers.union(.option) }
                }) {
                    item.isHidden = false
                    item.keyEquivalent = chord.menuKey
                    item.keyEquivalentModifierMask = chord.modifierFlags
                } else {
                    item.isHidden = true
                    item.keyEquivalent = ""
                }
            } else if let chord = equivalents.first(where: { !$0.modifiers.isEmpty }) {
                item.keyEquivalent = chord.menuKey; item.keyEquivalentModifierMask = chord.modifierFlags
            } else { item.keyEquivalent = "" }
        }
    }
    private func editSelector(for cmd: EditorCommand) -> Selector? {
        switch cmd {
        case .cut: #selector(NSText.cut(_:))
        case .copy: #selector(NSText.copy(_:))
        case .paste: #selector(NSText.paste(_:))
        case .selectAll: #selector(NSText.selectAll(_:))
        default: nil
        }
    }
    @objc private func dispatch(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let cmd = EditorCommand(rawValue: raw), validateMenuItem(item) else { return }
        // Only a matching key-down belongs to this invocation. A menu click can leave an
        // unrelated event as AppKit's current event.
        let inputEvent = NSApp.currentEvent.flatMap { $0.type == .keyDown && shortcuts.command(for: $0) == cmd ? $0 : nil }
        perform(cmd, from: item, inputEvent: inputEvent)
    }

    // Give native text editing and history stepping priority before document commands. The
    // same command identifier can have different behavior according to the active responder.
    private func perform(_ cmd: EditorCommand, from item: NSMenuItem, inputEvent: NSEvent?) {
        if let text {
            if let selector = editSelector(for: cmd) { NSApp.sendAction(selector, to: text, from: item); return }
            if cmd == .undo { text.undoManager?.undo(); return }
            if cmd == .redo { text.undoManager?.redo(); return }
        }
        // Keep AppKit text behaviour above. Held editor keys may seek,
        // scroll or nudge, but must never open multiple dialogs or toggle a
        // setting twice. Run Command supplies its originating window here.
        if inputEvent?.isARepeat == true && !cmd.allowsRepeat { return }
        switch cmd {
        case .timecodeReference, .readSMPTE: timecode(item, reading: cmd == .readSMPTE); return
        case .mixAutomation: automation(item); return
        case .commandMacros: editMacros(item); return
        case .floatEditorWindow:
            if let window = keyWindow() { window.level = window.level == .floating ? .normal : .floating }
            return
        case .analysisSettings, .generatorSettings, .effectSettings,
             .shortcutHelp, .assignFocusedShortcut, .shortcutPractice, .runCommand,
             .showEditStatus, .showActivity, .checkForUpdates, .toggleAutomaticUpdates:
            _ = handle(cmd)
            return
        default: break
        }
        if cmd.managesRelatedWindows {
            _ = RelatedDocumentWindows.shared.perform(cmd, from: keyWindow())
            return
        }
        if cmd.routesEditorFocus {
            _ = (keyWindow() as? DocumentWindow)?.focusRoute.perform(cmd)
            return
        }
        if cmd == .undo || cmd == .redo, let history = UndoHistoryWindows.browser(in: keyWindow()) {
            _ = history.step(cmd)
            return
        }
        if cmd == .toggleSelectionControls || cmd == .toggleTransportControls || cmd == .restoreVisibleControls {
            (editor.map(SelectionEndsTarget.waveform) ?? timeline.map(SelectionEndsTarget.project))?.toggleWindowControl(cmd)
            return
        }
        if ApplicationActions.run(cmd, from: self) { return }
        if let editor { editor.perform(cmd, inputEvent: inputEvent, applicationChecked: true) }
        else {
            // Timeline dispatch needs the key's event time on the audio host clock. Menu
            // clicks omit the timestamp and let the session determine the command position.
            let hostTime = inputEvent.map { AVAudioTime.hostTime(forSeconds: $0.timestamp) }
            _ = timeline?.perform(cmd, at: hostTime, inputEvent: inputEvent)
        }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let macro = item.representedObject as? EditMacro {
            guard let document = keyWindow()?.windowController?.document as? NSDocument,
                  text == nil, keyWindow()?.attachedSheet == nil, keyWindow()?.sheetParent == nil else { return false }
            return macro.canStart(in: AnalysisWindows.model(document))
        }
        if item.action == #selector(dispatch(_:)), let raw = item.representedObject as? String, let cmd = EditorCommand(rawValue: raw) {
            switch cmd {
            case .toggleAnalysisPane: item.title = cmd.title(in: analysisDocument)
            case .record, .addDefaultTrack, .saveDocument, .saveAs: item.title = cmd.title(in: document)
            case .saveProjectAs:
                // The project-only document has one writable format. Keep
                // both shortcut identifiers but show the operation once.
                item.isHidden = document is TimelineDocument
                item.allowsKeyEquivalentWhenHidden = true
            case .toggleInspector:
                let target = editor.map(SelectionEndsTarget.waveform) ?? timeline.map(SelectionEndsTarget.project)
                item.state = target?.windowControlIsVisible(cmd) == true ? .on : .off
            case .toggleMixer: item.state = timeline?.panels.mixer == nil ? .off : .on
            case .toggleProjectOverview: item.state = timeline?.panels.overview == true ? .on : .off
            case .toggleAutomationLane:
                item.state = timeline?.preferredTimelineLane.map { timeline?.panels.envelopes.contains($0) == true } == true ? .on : .off
            case .analysisSettings, .effectSettings, .generatorSettings:
                return NSApp.modalWindow == nil && keyWindow()?.attachedSheet == nil && keyWindow()?.sheetParent == nil
            default: break
            }
            if cmd.usesDocumentWindow {
                guard let window = keyWindow(), let owner = window.windowController?.document as? NSDocument,
                      window.attachedSheet == nil, window.sheetParent == nil else { return false }
                switch cmd {
                case .timecodeReference, .readSMPTE: return text == nil && AnalysisSource(document: owner).ready
                case .mixAutomation:
                    guard let timeline = owner.activeTimeline, timeline.editingAvailable,
                          timeline.selectedTracks.count == 1, let track = timeline.selectedTrack else { return false }
                    return !track.locked && text == nil
                case .floatEditorWindow: item.state = window.level == .floating ? .on : .off
                default: break
                }
                return true
            }
            if cmd == .toggleSelectionControls || cmd == .toggleTransportControls || cmd == .restoreVisibleControls {
                guard let target = editor.map(SelectionEndsTarget.waveform) ?? timeline.map(SelectionEndsTarget.project),
                      keyWindow()?.attachedSheet == nil else { return false }
                item.state = target.windowControlIsVisible(cmd) ? .on : .off
                return true
            }
            if cmd == .togglePreviewRangeTool { item.state = editor?.navigation.isPreviewRangeToolActive == true ? .on : .off }
            if cmd == .toggleTimelineTrackHeaders { item.state = timeline?.trackHeadersVisible == true ? .on : .off }
            if cmd == .toggleTimelineRulerScrub { item.state = timeline?.rulerScrubEnabled == true ? .on : .off }
            if cmd == .preserveSpeechPitch { item.state = editor?.navigation.preserveSpeechPitch == true ? .on : .off }
            if cmd == .toggleSpectrogram { item.state = editor?.navigation.showSpectrogram == true ? .on : .off }
            if cmd == .toggleFindingsLane { item.state = AnalysisWindows.findingsLaneModel(analysisDocument) == nil ? .off : .on }
            // An auxiliary analysis window can own a different document from the main editor
            // window. Ask the analysis controller to validate against its own target.
            if AnalysisWindows.commands.contains(cmd) {
                let enabled = AnalysisWindows.can(cmd, document: analysisDocument)
                if let review = cmd.findingReview { item.state = AnalysisWindows.findingReview(analysisDocument) == review ? .on : .off }
                return enabled
            }
            if cmd == .browseUndoHistory { return UndoHistoryWindows.canShow(historyDocument) }
            if DocumentSharing.commands.contains(cmd) {
                return DocumentSharing.canPerform(cmd, document: document, parent: keyWindow())
            }
            if text == nil, let history = UndoHistoryWindows.browser(in: keyWindow()), cmd == .undo || cmd == .redo {
                return history.canStep(cmd)
            }
            if let tool = cmd.soundTool { return SoundTools.canPerform(tool, document: document) }
            switch cmd {
            case .shortcutHelp:
                item.state = InterfaceShortcuts.shared.explorer.active ? .on : .off
                return true
            case .assignFocusedShortcut: return focusedShortcut != nil
            case .importTimeline: return NSApp.modalWindow == nil && keyWindow()?.attachedSheet == nil && keyWindow()?.sheetParent == nil
            case .shortcutPractice: return NSApp.modalWindow == nil && keyWindow()?.attachedSheet == nil
            case .runCommand: return keyWindow()?.attachedSheet == nil && keyWindow()?.sheetParent == nil && NSApp.modalWindow == nil
            case .checkForUpdates: return canCheckForUpdates
            case .toggleAutomaticUpdates:
                item.state = softwareUpdater?.automaticallyChecksForUpdates == true ? .on : .off
                return softwareUpdater != nil
            case .showActivity: return true
            case .showEditStatus: return EditStatusWindow.canShow(in: keyWindow())
            case .newSound, .newProject, .openDocument, .showSettings, .showShortcuts, .openHelp, .donate, .playbackOutput: return true
            case .quickRecord, .openLatestTake, .showQuickRecording, .manageQuickRecordingPresets: return RecordingMenuController.shared.canPerform(cmd)
            case .addDefaultTrack where document == nil, .addMonoTrack where document == nil, .addStereoTrack where document == nil: return keyWindow()?.attachedSheet == nil && NSApp.modalWindow == nil
            case .customizeToolbar: return keyWindow()?.toolbar?.allowsUserCustomization == true
            case .closeDocument: return keyWindow() != nil
            case .closeAllDocuments: return ApplicationActions.closeReview.canClose(.shared)
            case .cascadeDocuments, .tileDocumentsHorizontally, .tileDocumentsVertically: return !DocumentWindowArrangement.groups().isEmpty
            case .stopRecording, .pauseRecording:
                let quick = RecordingMenuController.shared
                if quick.ownsControls(keyWindow()) { return quick.canControlQuickTake(cmd) }
                return WaveRecordingPanel.canHandle(cmd) || editor?.dictation.canPerform(cmd) == true || timeline?.canPerform(cmd) == true
                    || quick.canControlQuickTake(cmd)
            case .bringRelatedWindows, .returnToDocument, .arrangeRelatedWindows:
                return RelatedDocumentWindows.shared.canPerform(cmd, from: keyWindow())
            case .nextEditorArea, .previousEditorArea, .returnToEditorControl:
                return (keyWindow() as? DocumentWindow)?.focusRoute.canPerform(cmd) == true
            case .showControl, .switchControl: return editor != nil
            case .nextSoundWindow: return ApplicationActions.soundWindows.count > 1
            default: break
            }
            if let text {
                if cmd == .undo { return text.undoManager?.canUndo == true }
                if cmd == .redo { return text.undoManager?.canRedo == true }
                if let selector = editSelector(for: cmd) {
                    // The installed menu dispatches by command ID. Ask
                    // the field editor about the actual native action so
                    // empty selections and read-only text validate normally.
                    guard text.window != nil else { return false }
                    let native = NSMenuItem(title: item.title, action: selector, keyEquivalent: "")
                    native.target = text
                    return text.validateMenuItem(native)
                }
            }
            guard document != nil, keyWindow()?.attachedSheet == nil, keyWindow()?.sheetParent == nil,
                  NSApp.modalWindow == nil else { return false }
            if cmd == .browseClipsAndCues { return keyWindow()?.windowController?.document != nil && timeline?.canPerform(cmd) == true }
            if [.saveDocument, .saveAs, .saveProjectAs].contains(cmd) { return document?.canSaveAudioDocument == true }
            if let available = (document as? SoundDocument)?.canPerformTrackCommand(cmd) { return available && text == nil }
            if text != nil { return false }
            guard keyWindow()?.windowController?.document != nil else { return false }
            return editor?.canPerform(cmd) ?? timeline?.canPerform(cmd) ?? false
        }
        return ApplicationActions.current != nil
    }
    func performShortcut(_ command: EditorCommand) -> Bool {
        performShortcut(command, inputEvent: nil)
    }

    /// Revalidate the installed command even if the same key was enabled
    /// before the document changed.
    func shortcutItem(for command: EditorCommand) -> NSMenuItem? {
        guard let item = primaryItems[command.menuCommand], validateMenuItem(item) else { return nil }
        return item
    }

    func performShortcut(_ command: EditorCommand, inputEvent: NSEvent?) -> Bool {
        guard let item = shortcutItem(for: command) else { return false }
        perform(command, from: item, inputEvent: inputEvent)
        return true
    }

    func handle(_ command: EditorCommand) -> Bool {
        // A bare key in the waveform or a lane reaches the application
        // responder without a menu click. Use the installed item's target,
        // validation and originating window just as a menu click would.
        if command.usesDocumentWindow {
            // A responder scoped to another window has no installed menu.
            // Its explicit document still owns this action.
            return commandItems.isEmpty ? runPaletteCommand(command, in: keyWindow()) : performShortcut(command)
        }
        if let pane = command.specialistSettingsPane {
            let owner = command == .analysisSettings ? analysisDocument?.activeTimeline : timeline
            if let owner, owner.preferences != nil { owner.showProjectSettings(pane) }
            else { ApplicationActions.showSettings(pane) }
            return true
        }
        if command.isUpdateCommand {
            guard let softwareUpdater else { return false }
            if command == .checkForUpdates {
                guard canCheckForUpdates else { return false }
                softwareUpdater.checkForUpdates()
            } else {
                softwareUpdater.automaticallyChecksForUpdates.toggle()
            }
            return true
        }
        if command == .importTimeline {
            InterchangeWindow().show(in: keyWindow())
            return true
        }
        if command == .donate {
            // The Help book uses the same PayPal page. Hand it to the user's default browser.
            if let url = URL(string: "https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE") {
                _ = openExternalURL(url)
            }
            return true
        }
        if command == .shortcutHelp {
            InterfaceShortcuts.shared.explorer.show(in: keyWindow(), speech: timeline?.speech ?? editor?.speech ?? EditorSpeech())
            return true
        }
        if command == .shortcutPractice {
            let row = ActivityLedger.shared.begin(.open, "Keyboard Practice", document: document)
            Task { [weak editor, weak timeline] in
                do { try ToolDocuments.open(await KeyboardPractice.sound(), name: "Keyboard Practice") }
                catch {
                    if let message = EditorNotices.description(error) {
                        row.finish(.failed, message, error: error)
                        editor?.warn(message)
                        timeline?.warn(message)
                    } else { row.finish(.cancelled) }
                    return
                }
                row.finish(.completed)
            }
            return true
        }
        if command == .assignFocusedShortcut {
            guard let target = focusedShortcut else { return false }
            ShortcutPreferences.reveal(target)
            return true
        }
        if command == .runCommand { return CommandPalette.show(in: keyWindow(), menus: self) }
        if command == .showActivity { return ActivityWindow.show(document: document) }
        if command == .showEditStatus { return EditStatusWindow.show(in: keyWindow()) }
        if AnalysisWindows.commands.contains(command) { return AnalysisWindows.perform(command, document: analysisDocument) }
        if command == .browseUndoHistory { return UndoHistoryWindows.show(historyDocument) }
        if DocumentSharing.commands.contains(command) {
            return DocumentSharing.perform(command, document: document, parent: keyWindow())
        }
        if let tool = command.soundTool { return SoundTools.perform(tool, document: document) }
        if document == nil, command == .addDefaultTrack || command == .addMonoTrack || command == .addStereoTrack {
            return ApplicationActions.openUntitled(command) != nil
        }
        if let sound = document as? SoundDocument, let available = sound.canPerformTrackCommand(command) {
            guard available else { return false }
            sound.performTrackCommand(command)
            return true
        }
        if command == .saveProjectAs {
            guard let document, document.canSaveAudioDocument else { return false }
            if let sound = document as? SoundDocument { sound.chooseProjectDestination() }
            else { document.saveAs(nil) }
            return true
        }
        if timeline != nil, command == .editEffectChain { return timeline?.performPassageCommand(command) == true }
        if command == .applySelectionPlugins, let editor, editor.canPerform(.editPluginChain) {
            showPlugins(nil)
            return true
        }
        let action: (Any?) -> Void
        switch command {
        case .exportSound: action = exportAudio
        case .exportSelection, .copySelectionToFile: action = exportSelection
        case .editEffectChain: action = showChain
        case .editPluginChain: action = showPlugins
        case .editMasterChain: action = showMasterPlugins
        default: return false
        }
        guard editor?.canPerform(command) ?? timeline?.canPerform(command) ?? false else { return false }
        action(nil)
        return true
    }

    // Keep unsupported commands out of discovery. Saved bindings retain their identifiers,
    // so the same preset can be used again on a build that offers updates.
    func offers(_ command: EditorCommand) -> Bool { !command.isUpdateCommand || softwareUpdater != nil }

    var paletteCommands: [EditorCommand] { EditorCommand.allCases.filter { $0 != .runCommand && $0.menuCommand == $0 && offers($0) } }

    func nativeDestinations(in owner: NSWindow?) -> [CommandDestination] {
        nativeCommands.compactMap { item in
            guard let menu = item.menu, let selector = item.action else { return nil }
            let title = item.title
            let isWindowAction = menu === NSApp.windowsMenu
            let target = (item.representedObject as? NativeMenuShortcut)?.target
                ?? ShortcutTarget(kind: "menu", context: menu.title, name: title, action: "Choose")
            let valid = { @MainActor [weak owner, weak item] in
                guard let item, !item.isHidden else { return false }
                if !isWindowAction { return NSApp.responds(to: selector) }
                guard let owner else { return false }
                return owner.attachedSheet == nil && owner.responds(to: selector) && owner.validateMenuItem(item)
            }
            return CommandDestination(id: "native." + target.id, title: title, location: menu.title,
                                      hint: title, help: ["file-and-window-commands"], shortcut: target, available: valid) { [weak owner, weak item] in
                guard let item, valid() else { return false }
                let receiver: AnyObject? = isWindowAction ? owner : NSApp
                return NSApp.sendAction(selector, to: receiver, from: item)
            }
        }
    }

    func paletteTitle(_ command: EditorCommand, in window: NSWindow?) -> String {
        command.title(in: (window?.windowController?.document as? NSDocument))
    }

    /// Read the installed menu hierarchy so that changing a menu name
    /// cannot leave a second, stale path in Run Command.
    func commandLocation(_ command: EditorCommand) -> String {
        var menu = paletteItem(command).menu
        var titles: [String] = []
        while let current = menu, current !== NSApp.mainMenu {
            if !current.title.isEmpty { titles.append(current.title) }
            menu = current.supermenu
        }
        return titles.isEmpty ? "Editor" : titles.reversed().joined(separator: " → ")
    }

    private func paletteItem(_ command: EditorCommand) -> NSMenuItem {
        primaryItems[command.menuCommand] ?? {
            let item = NSMenuItem(title: command.title, action: #selector(dispatch(_:)), keyEquivalent: "")
            item.representedObject = command.rawValue
            return item
        }()
    }

    // The palette temporarily owns keyboard focus. Resolve commands in
    // its originating window. A background toolbar must not change the
    // visible titles and checkmarks in another document's File or View menu.
    func scoped(to window: NSWindow?) -> ApplicationMenus {
        guard window !== keyWindow() else { return self }
        return ApplicationMenus(shortcuts: shortcuts, softwareUpdater: softwareUpdater,
                                openExternalURL: openExternalURL, keyWindow: { [weak window] in window })
    }

    func canRunPaletteCommand(_ command: EditorCommand, in window: NSWindow?) -> Bool {
        let context = scoped(to: window)
        return context.validateMenuItem(context.paletteItem(command))
    }

    private var focusedShortcut: ShortcutTarget? {
        guard let window = keyWindow(), window.attachedSheet == nil, window.sheetParent == nil, NSApp.modalWindow == nil else { return nil }
        return InterfaceShortcuts.shared.controls(in: window).first(where: \.focused)?.target
    }

    /// Validate through the same menu item as a key or click before choosing
    /// an explanation. Never show an unavailable reason for an enabled action.
    func unavailableReason(_ command: EditorCommand, in window: NSWindow?) -> String? {
        guard !canRunPaletteCommand(command, in: window) else { return nil }
        let context = scoped(to: window)
        let target = AnalysisWindows.commands.contains(command) ? context.analysisDocument : context.document
        return CommandGuidance.reason(command, document: target, window: window)
    }

    func runPaletteCommand(_ command: EditorCommand, in window: NSWindow?) -> Bool {
        let context = scoped(to: window)
        let item = context.paletteItem(command)
        guard context.validateMenuItem(item) else { return false }
        context.perform(command, from: item, inputEvent: nil)
        return true
    }

    @objc private func exportAudio(_ sender: Any?) {
        if let timeline {
            MultipleExportWindow.show(.timeline(timeline.project, timeline.selectedTracks, selection: timeline.selection), initial: .project,
                                      document: document, parent: keyWindow())
        } else if let editor {
            MultipleExportWindow.show(.waveform(editor.clip, editor.selection, editor.selectedChannels), initial: .sound,
                                      document: document, parent: keyWindow())
        }
    }
    @objc private func exportSelection(_ sender: Any?) {
        guard let editor, !editor.selection.isEmpty else { return }
        let source = editor.clip, range = editor.selection, channels = editor.selectedChannels
        ExportAudioPanel.choose(name: "Selection", downmix: .init(clip: source, range: range, channels: channels), beforePreview: { [weak editor] in
            if let editor, editor.playbackOrigin != nil { editor.halt() }
        }) { [weak editor] url, settings in
            let row = ActivityLedger.shared.begin(.export, "Export Selection", document: editor?.analysisDocument, destination: url)
            Task {
                do {
                    try await AudioExport.writeSelection(source, range: range, channels: channels, url: url,
                                                         codec: settings.encoding, settings: settings)
                    row.finish(.completed, outputs: [url])
                } catch {
                    if let message = EditorNotices.description(error) {
                        row.finish(.failed, message, error: error)
                        editor?.warn(message)
                    } else { row.finish(.cancelled) }
                }
            }
        }
    }
    @objc private func showChain(_ sender: Any?) { if let editor { EffectChainWindow.show(editor) } }
    /// Validate the captured owner again after returning focus to it.
    /// Selection plug-ins stay in an unapplied chain until the user accepts.
    func openRecipe(_ command: EditorCommand, in window: NSWindow?, preset: String? = nil,
                    plugin: PluginDescriptor? = nil) -> Bool {
        guard let window, let document = window.windowController?.document as? NSDocument,
              window.attachedSheet == nil, canRunPaletteCommand(command, in: window) else { return false }
        let defaults = document.activeTimeline?.defaults ?? (document as? SoundDocument)?.session?.defaults ?? .standard
        if let preset {
            if command == .editEffectChain {
                guard ProjectEffectLibrary.chains(in: defaults)[preset] != nil else { return false }
            } else {
                guard let effect = command.passageEffect,
                      ProjectEffectLibrary.presets(effect, in: defaults)[preset] != nil ||
                      EffectPresetStore.factory(for: effect)[preset] != nil else { return false }
            }
        }
        if let timeline = document.activeTimeline {
            return timeline.performPassageCommand(command, in: window, presetName: preset, plugin: plugin)
        }
        guard let editor = (document as? SoundDocument)?.session else { return false }
        if let plugin {
            showSelectionPlugins(editor, chain: [PluginInsert(descriptor: plugin)])
        } else if command == .editEffectChain {
            EffectChainWindow.show(editor, in: window, presetName: preset)
        } else if let effect = command.passageEffect {
            EffectWindows.show(effect, editor: editor, in: window, presetName: preset)
        } else { return false }
        return true
    }

    @objc private func showPlugins(_ sender: Any?) {
        if let editor { showSelectionPlugins(editor, chain: []) }
        else { timeline?.editSelectedTrackEffects() }
    }

    private func showSelectionPlugins(_ editor: EditorSession, chain: [PluginInsert]) {
        let range = editor.selection, revision = editor.waveformRevision
        guard !range.isEmpty else { return }
        editor.halt()
        let channels = editor.selectedChannels
        let preview = PluginAudition(audio: editor.clip.sliced(range), channels: channels, playhead: editor.position - range.lowerBound,
                                     options: EffectPreviewOptions(defaults: editor.defaults))
        PluginWindows.shared.edit(chain, title: "Selection Plug-in Chain", owner: editor.analysisDocument, preview: preview, defaults: editor.defaults) { [weak editor] chain in
            guard let editor, !editor.isBusy, !chain.isEmpty, editor.waveformRevision == revision else { return }
            editor.setChannelScope(IndexSet(channels))
            editor.select(range)
            editor.process(name: "Plug-in Chain") { try await PluginRenderer.render($0, inserts: chain) }
        }
    }
    @objc private func showMasterPlugins(_ sender: Any?) {
        if let timeline { PluginWindows.shared.edit(timeline.masterInsertChain, title: "Master Plug-in Chain", owner: timeline.analysisDocument, master: true, defaults: timeline.defaults, commit: timeline.setMasterInsertChain) }
    }
}

extension ApplicationMenus {
    /// Stable menu identifiers keep assignments intact when a macro is renamed.
    /// Refresh the catalogue on save, including when the menu was never opened.
    func populateMacros(_ menu: NSMenu) {
        menu.removeAllItems()
        commandItems.removeAll { $0.representedObject as? String == EditorCommand.commandMacros.rawValue }
        command(.commandMacros, in: menu)
        let library = EditMacro.load(shortcuts.defaults)
        if !library.isEmpty { menu.addItem(.separator()) }
        for macro in library {
            let entry = item(macro.name, in: menu, action: #selector(runMacro(_:)), target: self)
            entry.representedObject = macro
            entry.setAccessibilityIdentifier(ShortcutTarget.stableMenuChoiceMarker + macro.id.uuidString)
        }
        let actions = InterfaceShortcuts.shared.menuActions(in: menu, path: ["Edit", "Macros"])
        let targets = Set(actions.map(\.target)).union(EditMacroView.targets)
        InterfaceShortcuts.shared.replaceRegistered(macroTargets, with: targets)
        macroTargets = targets
    }

    func paletteMacro(_ macro: EditMacro, in window: NSWindow?, run: Bool) -> Bool {
        let context = ApplicationMenus(shortcuts: shortcuts, keyWindow: { window })
        let item = NSMenuItem()
        item.representedObject = macro
        guard context.validateMenuItem(item) else { return false }
        if run {
            guard EditMacro.load(shortcuts.defaults).contains(where: { $0.id == macro.id }) else { return false }
            context.runMacro(item)
        }
        return true
    }

    @objc private func runMacro(_ sender: NSMenuItem) {
        guard validateMenuItem(sender), let macro = sender.representedObject as? EditMacro,
              let document = keyWindow()?.windowController?.document as? NSDocument else { return }
        let workspace = AnalysisWindows.model(document)
        macro.run(in: workspace)
        Task { [weak workspace] in
            guard let workspace else { return }
            await workspace.waitForOperation()
            guard let error = workspace.operationError, error != "Cancelled" else { return }
            let message = "Cannot run " + macro.name + ". " + workspace.status
            workspace.source.waveform?.warn(message)
            workspace.source.timeline?.warn(message)
        }
    }

    private func editMacros(_ sender: NSMenuItem) {
        guard let window = keyWindow(), validateMenuItem(sender), let menu = sender.menu,
              let installed = sender.target as? ApplicationMenus else { return }
        let panel = NSPanel()
        panel.title = EditMacroView.title
        let workspace = (window.windowController?.document as? NSDocument).map { AnalysisWindows.model($0) }
        panel.contentViewController = ShortcutSurface.hosting(EditMacroView(library: EditMacro.load(shortcuts.defaults), workspace: workspace) { [weak installed] macros in
            guard let installed else { return }
            installed.shortcuts.defaults.set(try JSONEncoder().encode(macros), forKey: EditMacro.storage)
            installed.populateMacros(menu)
            installed.updateEquivalents()
        } close: { [weak panel] in
            if let panel { panel.sheetParent?.endSheet(panel) }
        })
        window.beginSheet(panel)
    }
}

extension ApplicationMenus {
    private func automation(_ item: NSMenuItem) {
        guard validateMenuItem(item), let parent = keyWindow(), let timeline, let track = timeline.selectedTrack else { return }
        timeline.halt()
        let sheet = NSPanel()
        sheet.title = MixAutomationView.title
        sheet.contentViewController = ShortcutSurface.hosting(MixAutomationView(session: timeline, track: track) { [weak sheet] in
            if let sheet { sheet.sheetParent?.endSheet(sheet) }
        })
        parent.beginSheet(sheet)
    }
}

extension ApplicationMenus {
    private func timecode(_ item: NSMenuItem, reading: Bool) {
        guard validateMenuItem(item), let document = keyWindow()?.windowController?.document as? NSDocument else { return }
        if reading {
            let source = AnalysisSource(document: document)
            if let label = try? source.clock.string(sample: source.pictureFrame, clock: source.rate) {
                source.readTimecode(label)
            }
        } else { TimecodeWindows.show(document) }
    }
}

private extension EditorCommand {
    /// Open the defaults used by the tool in this document, including project overrides.
    var specialistSettingsPane: SettingsPane? {
        switch self {
        case .analysisSettings: .analysis
        case .generatorSettings: .generators
        case .effectSettings: .effects
        default: nil
        }
    }
}
