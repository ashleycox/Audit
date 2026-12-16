import Foundation

@MainActor struct SettingEntry: Identifiable {
    let pane: SettingsPane
    let key: String
    let label: String
    let factory: Any?
    let keywords: String
    var encoder: AudioEncoding?
    var option: EncoderOption?
    nonisolated var id: String { key }

    func matches(_ query: String) -> Bool {
        let stop: Set<Substring> = ["how","far","do","the","i","a","to","when","is","of","can","my","what"]
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !stop.contains($0) }
        guard !words.isEmpty else { return true }
        let content = searchTerms
        return words.allSatisfy { content.contains($0) }
    }

    // Encoder settings have format-specific defaults and are stored as a group. Compare the
    // selected option against that encoding's factory value.
    func changed(in defaults: UserDefaults, shortcuts: ShortcutStore) -> Bool {
        if ["generator.speech.presets", "generator.speech.manageVoices"].contains(key) { return false }
        if key == QuickRecordingPresets.libraryKey { return !QuickRecordingPresets(in: defaults).entries.isEmpty }
        if key == "shortcutLibrary.v1" { return shortcuts.activeName != ShortcutPreset.factory.name }
        if key == NavigationDistance.fineEdge.unitKey {
            let distance = NavigationDistance.fineEdge
            return distance.configuredUnit(in: defaults) != distance.initialUnit
        }
        if let encoder {
            guard let option else { return false }
            return option.changed(EncoderSettings.defaults(for: encoder, in: defaults))
        }
        guard let value = defaults.object(forKey: key) as? NSObject else { return false }
        return !value.isEqual(factory)
    }

    static func pluginEditor(_ key: String) -> Self {
        Self(pane: .effects, key: key, label: "Editor · " + String(key.dropFirst("plugin.editor.".count)),
             factory: "default", keywords: "")
    }

    static func catalogue(in defaults: UserDefaults) -> [Self] {
        // Only individual plug-in choices vary with the preference domain.
        // Do not recreate the whole index when typing one character or
        // changing a value in a second open settings window.
        let keys = defaults.dictionaryRepresentation().keys.filter { ProjectPreferenceSchema.isPlugin($0) }.sorted()
        if keys.isEmpty { return standardEntries }
        return standardEntries + keys.map(pluginEditor)
    }

    private static let standardEntries = makeStandardEntries()

    private static func makeStandardEntries() -> [Self] {
        var items: [Self] = []
        func add(_ pane: SettingsPane, _ key: String, _ title: String, _ factory: Any?, _ aliases: String = "") {
            items.append(Self(pane: pane, key: key, label: title, factory: factory, keywords: aliases))
        }
        // General
        add(.general, DocumentLaunchAction.key, "When opening AUdit without a document", DocumentLaunchAction.choice.rawValue,
            "startup launch ask each time new sound project open file")
        add(.general, "initialEditorFocus", "Initial keyboard focus", "editor")
        add(.general, "warnAboutLayeredAudioSave", "Warn before saving a layered sound as a mix", true)
        add(.general, "warnAboutVoiceOverShortcuts", "Warn about VoiceOver shortcut conflicts", true)
        // Editing
        add(.editing, "sample.jump", "Minimum sample jump", 0.4, "sample editor find next previous click repair")
        add(.editing, "sample.length", "Interpolation length (frames)", 1, "sample editor repair")
        add(.editing, "sample.context", "Repair context", 0.25, "sample editor preview playback seconds")
        add(.editing, "sample.span", "Graph width", 33, "sample editor view frames")
        add(.editing, "sample.fit", "Fit scale to visible samples", false, "sample editor graph amplitude")
        add(.editing, "previewRangeUnits", "Preview range units", "frames")
        add(.editing, "showPreviewRange", "Show preview range on waveform", true)
        add(.editing, CommandPalette.showUnavailableKey, "Show unavailable commands", true, "run command palette")
        add(.editing, CommandPalette.showKeysKey, "Show command shortcuts", true, "run command palette")
        add(.editing, "snapMarkersToZero", "Snap selection brackets to the nearest zero crossing", false)
        add(.editing, "snapSelectionToMarkers", "Snap selection to nearby markers", false, "drag waveform brackets")
        add(.editing, "snapSearchMS", "Zero-crossing search radius (ms)", 10)
        add(.editing, "snapReference", "Reference channel", 0)
        add(.editing, "closeGapAfterDelete", "Close gaps automatically", true, "ripple")
        add(.editing, "timelineEditAllTracks", "Select all tracks when opening a project", false)
        add(.editing, "classicMouse", "Set start with primary click and finish with secondary click", false, "classic mouse")
        // Transport
        add(.transport, PreviewMeasurements.joinKey, "Possible abrupt join threshold (dBFS)", -24.0, "preview cut click")
        add(.transport, "markerPreviewSeconds", "Bracket preview (seconds)", 3)
        add(.transport, "cutPreviewLinked", "Use bracket preview duration on both sides of a cut", true)
        add(.transport, "cutPreviewBefore", "Before cut (seconds)", 3, "lead in")
        add(.transport, "cutPreviewAfter", "After cut (seconds)", 3, "lead out")
        add(.transport, "pausedWindMode", "Rewind and fast-forward when paused", "hold")
        add(.transport, "rewindSpeed", "Rewind speed", 3)
        add(.transport, "fastForwardSpeed", "Fast-forward speed", 3)
        // Display
        add(.display, "transportLayout", "Transport", "bottom")
        add(.display, "showSelectionControls", "Show Selection Playback Controls", true, "layout restore visible")
        add(.display, "showEditorTransport", "Show Transport Controls", true, "layout restore visible")
        add(.display, WaveformWindowLayout.inspector, "Open the inspector", false, "layout")
        add(.display, WaveformWindowLayout.overview, "Show project overview", false, "layout")
        add(.display, WaveformWindowLayout.analysis, "Open the Analysis pane", false, "layout results")
        add(.display, WaveformWindowLayout.toolbar, "Saved toolbar buttons", nil, "layout restore visible")
        add(.display, "automaticallyTileDocumentWindows", "Automatically tile document windows when a document opens or closes", false)
        add(.display, "showOverview", "Show full-file overview", true)
        add(.display, "showMeter", "Show level meter", true)
        add(.display, "waveformColour", "Waveform", "jade")
        add(.display, "selectionColour", "Selection", "blue")
        add(.display, "channelArrangement", "Channel arrangement", "stacked")
        add(.display, "rulerUnits", "Time ruler", "time")
        add(.display, "amplitudeRuler", "Amplitude ruler", "hidden")
        add(.display, "openingZoomCustom", "Open documents at a fixed zoom", false)
        add(.display, "openingZoomSeconds", "Opening view (seconds)", 10)
        add(.display, "followPlayhead", "Playhead scrolling", "editorDefault")
        add(.display, "overviewHeight", "Overview height", 0)
        add(.display, "markerWidth", "Selection bracket thickness", 1)
        add(.display, "markerColour", "Start bracket colour", "blue")
        add(.display, "finishMarkerColour", "Finish bracket colour", "same")
        add(.devices, "meterStyle", "Channel meters", "peak")
        add(.devices, "meterFloor", "Source meter floor", -60)
        add(.devices, "meterHoldSeconds", "Source peak hold", 0)
        add(.devices, "meterResetWhenStopped", "Reset source peak hold when playback stops", false)
        add(.display, EditorDisplay.Key.textSize, "Editor text size", EditorDisplay.TextSize.standard.rawValue, "large text low vision ruler")
        add(.display, EditorDisplay.Key.transportLabels, "Transport button labels", EditorDisplay.TransportLabels.automatic.rawValue, "large controls icons text")
        add(.display, EditorDisplay.Key.strongGuides, "High-contrast editor guides", false, "selection brackets focus playhead")
        add(.display, EditorDisplay.Key.channelPatterns, "Differentiate waveform channels by pattern", false, "colour contrast monochrome overlay")
        add(.display, EditorDisplay.Key.numericMeters, "Always show numeric meters", false, "readings decibels dBFS")
        add(.display, EditorDisplay.Key.clippingIndicator, "Show clipping indicators", true, "clip overload peak warn")
        // Accessibility
        add(.accessibility, EditorSpeech.Policy.detailed, "Detailed edit confirmations", false, "VoiceOver concise announce frames")
        add(.accessibility, EditorSpeech.Policy.coalesce, "Combine repeated announcements", false, "VoiceOver duplicates coalesce")
        add(.accessibility, EditorSpeech.Policy.quiet, "Pause routine announcements during playback", false, "critical listening quiet VoiceOver")
        add(.accessibility, EditorSpeech.Policy.priority, "Give recording warnings priority", true, "interrupt VoiceOver fault dropout")
        add(.accessibility, HelpTags.preference, "Show help tags", true, "tooltips hints hover")
        add(.accessibility, EditStatusWindow.enabledKey, "Enable Edit Status readout", false, "braille summary")
        add(.accessibility, EditStatusWindow.refreshKey, "Update Edit Status during playback", false, "braille snapshot playhead")
        add(.accessibility, EditStatusWindow.unitsKey, "Edit Status positions", "time", "braille sample frames")
        add(.accessibility, "announceTimes", "Include times when setting brackets or markers", false)
        add(.accessibility, "spokenTimeUnits", "Spoken positions", "seconds")
        add(.accessibility, "spokenPrecision", "Maximum decimal places", 3)
        add(.accessibility, "spokenFieldOrder", "Spoken field order", "time,cue,track,channel")
        add(.accessibility, "heldSeekSeconds", "Held seek announcements", 0)
        add(.accessibility, "spokenMeterSeconds", "Meter reading interval", 3)
        add(.accessibility, "clippingRepeatSeconds", "Repeat clipping warnings", 0)
        add(.accessibility, "waveActivityDB", "Activity threshold", -60)
        add(.analysis, "analysis.paneBelowEditor", "Always place analysis below the editor", false, "compact findings strip sidebar")
        add(.analysis, "analysis.announceResults", "Announce completed analyses", true, "VoiceOver results announcements")
        add(.analysis, "analysis.highlightFinding", "Show finding ranges on waveforms and tracks", true, "analysis highlight brackets")
        add(.analysis, "timing.channel", "Analysis channel", 1, "align recording restore speed")
        add(.analysis, "timing.frequency", "Reference tone (Hz)", 3150.0, "restore speed frequency")
        add(.analysis, "timing.interval", "Match interval (seconds)", 5.0, "align recording anchor")
        add(.analysis, "timing.search", "Search either side (seconds)", 1.0, "align recording width")
        add(.analysis, "timing.confidence", "Minimum match confidence", 0.55, "align recording weak anchor")
        add(.analysis, "analysis.dialogueFocus", "Start auditions with Dialogue Focus", false)
        add(.analysis, "analysis.leadIn", "Lead-in (seconds)", 0.3)
        add(.analysis, "analysis.leadOut", "Lead-out (seconds)", 0.3)
        add(.analysis, "analysis.soundProcessor", "Sound similarity processing", SoundFeatureProcessor.automatic.rawValue, "Core ML CPU GPU Neural Engine")
        add(.analysis, "analysis.soundSimilarity", "Sound similarity", 0.65)
        add(.analysis, "analysis.topicSimilarity", "Topic similarity", 0.45)
        add(.analysis, "analysis.takeWords", "Minimum repeated words", 3)
        add(.analysis, "analysis.loudnessWindow", "Loudest passage window (seconds)", 0.4)
        add(.analysis, "analysis.resultLimit", "Ranked search results", 24)
        add(.analysis, "analysis.pauseSeconds", "Minimum pause (seconds)", 2.0)
        add(.analysis, "analysis.quietLevelDB", "Quiet passage ceiling (dBFS)", -50.0, "silence threshold pause RMS")
        add(.analysis, "analysis.dropoutMinimumMS", "Minimum dropout (milliseconds)", 5.0, "digital silence microphone interruption")
        add(.analysis, "analysis.overloadMinimumFrames", "Minimum consecutive full-scale frames", 1, "clipping overload threshold")
        add(.analysis, "analysis.transitionDecibels", "Significant level change (dB)", 9.0)
        add(.analysis, "analysis.imbalanceDecibels", "Channel imbalance (dB)", 6.0)
        add(.analysis, "analysis.roomToneCeiling", "Room tone ceiling (dBFS)", -35.0)
        let speech = SpeechAnalysisPreferences.Key.self
        add(.analysis, speech.language, "Transcription language", Locale.current.identifier)
        add(.analysis, speech.target, "Translation language", "en")
        add(.analysis, speech.sensitivity, "Speech detection sensitivity", "Medium")
        add(.analysis, speech.confidence, "Minimum sound confidence", 0.6)
        add(.analysis, speech.live, "Live recording captions", false)
        add(.analysis, speech.follow, "Follow caption playback", true)
        add(.analysis, speech.appearance, "Use system caption appearance", true)
        // Devices
        add(.devices, "playbackDevice", "Playback device", "", "headphones speakers audio output")
        add(.devices, "monitorDevice", "Monitor input device", "", "headphones routing listen")
        add(.devices, "playbackPair", "Playback channels", 0)
        add(.devices, "monitorPair", "Monitor input channels", 0)
        add(.devices, PlaybackChannelMode.key, "Playback channel mode", PlaybackChannelMode.stereo.rawValue, "mono left right listening headphones")
        add(.devices, "outputBufferFrames", "Requested buffer (frames)", 0, "latency")
        add(.devices, "fallbackToSystemOutput", "Use the Mac output if the playback device is missing", false, "missing unavailable device speakers fallback")
        // Recording
        add(.recording, "recordButtonDictation", "Use Record Dictation for the waveform Record button", false, "playback transport")
        add(.recording, "recordingInput", "Waveform recording", nil, "input microphone missing unavailable device")
        add(.recording, "dictationInput", "Dictation", nil)
        add(.recording, QuickRecordingPresets.menuBarKey, "Show AUdit Recording in the menu bar", false)
        add(.recording, QuickRecordingPresets.libraryKey, "Default Quick Record preset", nil, "recording presets scheduled trigger threshold preceding audio history")
        add(.recording, "recordCountIn", "Count-in", 0)
        add(.recording, "recordTempo", "Tempo", 120)
        add(.recording, "recordPreRoll", "Pre-roll (seconds)", 0)
        add(.recording, RecordingLeadIn.countdownKey, "Show recording countdown", true, "visual count-in pre-roll")
        add(.recording, RecordingWarningOptions.enabledKey, "Record input warnings", true, "capture clipping signal dropout history")
        add(.recording, RecordingWarningOptions.showLiveKey, "Show live input warnings", true)
        add(.recording, RecordingWarningOptions.thresholdKey, "Quiet input threshold (dBFS)", -60.0, "silence signal level")
        add(.recording, RecordingWarningOptions.delayKey, "Quiet input warning delay (seconds)", 2.0)
        add(.recording, RecordingWarningOptions.dropoutKey, "Minimum live dropout (milliseconds)", 5.0, "digital silence recorded warning")
        add(.recording, "monitorNewTracks", "Monitor hardware input on newly created tracks", false)
        add(.recording, "takeName", "Take name prefix", "Take")
        add(.recording, "recordingOffsets", "Offset (frames)", nil, "interface calibration latency")
        // Storage
        add(.storage, WorkPrivacy.analysis, "Keep analysis between scopes and with new takes", true, "privacy history captions speech sound detection")
        add(.storage, WorkPrivacy.commands, "Remember Run Command searches and commands", true, "privacy recent history")
        add(.storage, WaveformSession.preference, "Remember waveform sessions", false, "undo redo review zoom selection")
        add(.storage, "scratchFolder", "Scratch folder", nil)
        add(.storage, "takesFolder", "Recording folder", nil)
        add(.storage, "minimumRecordingSpaceMB", "Minimum free space before recording (MB)", 0)
        add(.general, "recoveryDelay", "Document recovery interval (seconds)", 60, "autosave backup")
        add(.general, "archivedTakeRetention", "Keep archived take backups", 0)
        // Effects
        add(.effects, PreviewMeasurements.effectsKey, "Show preview measurements", true, "measure compare A/B")
        add(.effects, PreviewMeasurements.loudnessKey, "Include integrated loudness", true, "preview measurements LUFS")
        add(.effects, "effectPreviewSeconds", "Preview duration (seconds)", 8)
        add(.effects, "effectPreviewPosition", "Preview from", "start")
        add(.effects, "effectPreviewLoop", "Loop effect previews", false)
        add(.effects, "pluginEditor", "Preferred editor", "vendor", "vendor parameters labelled")
        for kind: SignalGeneratorKind in [.tone, .noise, .silence] {
            for parameter in kind.parameters {
                add(.generators, parameter.key(in: kind), kind.rawValue.capitalized + " · " + parameter.label(in: kind),
                    parameter.factory())
            }
        }
        let speechPrefix = "generator.speech."
        add(.generators, speechPrefix + "voice", "Text to Speech · Voice", "", "language narrator")
        add(.generators, speechPrefix + "manageVoices", "Text to Speech · Manage System Voices…", nil,
            "accessibility download install languages enhanced premium")
        add(.generators, speechPrefix + "rate", "Text to Speech · Speaking rate", 0.5, "speed")
        add(.generators, speechPrefix + "pitch", "Text to Speech · Pitch", 1.0)
        add(.generators, speechPrefix + "intonation", "Text to Speech · Intonation", SpeechIntonation.natural.rawValue,
            "pitch contour inflection phrase endings rising falling")
        add(.generators, speechPrefix + "volume", "Text to Speech · Volume", 1.0)
        add(.generators, speechPrefix + "punctuation", "Text to Speech · Punctuation", "none")
        add(.generators, speechPrefix + "punctuationPhrasing", "Text to Speech · Use punctuation for phrasing", false,
            "pause prosody spoken marks")
        add(.generators, speechPrefix + "list", "Text to Speech · Punctuation list", nil)
        add(.generators, speechPrefix + "presets", "Text to Speech · Punctuation Lists…", nil, "presets add edit delete")
        add(.generators, SpeechPreviewLength.key, "Text to Speech · Preview length (characters)",
            SpeechPreviewLength.standard, "sample script excerpt limit")
        // Templates
        add(.templates, "newSoundRate", "Sound sample rate", 44100)
        add(.templates, "newSoundChannels", "Channels", 1)
        add(.templates, "newProjectRate", "Project sample rate", 48000)
        add(.templates, "newProjectTemplate", "Starting template", "")
        add(.templates, TimelineBrowserState.filterKey, "Starting browser filter", TimelineBrowserFilter.all.rawValue, "clips markers browser")
        add(.templates, TimelineBrowserState.orderKey, "Browser sort order", TimelineBrowserOrder.position.rawValue, "clips markers browser")
        add(.templates, TimelineBrowserState.timeKey, "Browser time units", TimelineBrowserTime.time.rawValue, "clips markers browser")
        add(.templates, TimelineBrowserState.searchFocusKey, "Focus search when opening Clips & Markers", true, "clips markers browser keyboard")
        add(.templates, TimelineBrowserState.rotorKey, "Show Clips & Markers VoiceOver rotors", true, "clips markers browser accessibility")
        add(.templates, TimelineBrowserState.sideBySideKey, "Show Clips & Markers beside the timeline when there is room", true, "clips markers browser layout")
        add(.templates, TimelineBrowserState.cueSecondsKey, "Marker audition length (seconds)", TimelineBrowserState.defaultCueSeconds, "clips markers browser playback")
        // Shortcuts
        add(.shortcuts, "shortcutLibrary.v1", "Keyboard shortcut assignments", nil, "keys bindings")
        for (kind, title) in [(NavigationDistance.seek, "Seek distance"), (.skip, "Skip distance"), (.fineEdge, "Fine nudge"), (.coarseEdge, "Coarse nudge")] {
            let pane: SettingsPane = kind == .seek || kind == .skip ? .transport : .editing
            let aliases = kind == .seek ? "arrows move left right jump playhead" : "move bracket navigation"
            add(pane, kind.unitKey, title + " units", kind.initialUnit.rawValue, aliases)
            for unit in kind.units {
                add(pane, kind.key(unit), unit == .interval ? "Fine nudge interval" : "\(title) · \(unit.title)", kind.initial(unit), aliases)
            }
        }
        for (command, region) in [(EditorCommand.playOne, PlaybackRegion.all), (.playTwo, .selection), (.playThree, .continueToEnd)] {
            add(.transport, command.rawValue + "Region", command.title, region.rawValue)
            add(.transport, command.rawValue + "Repeats", command.title + " loop passes", 1)
        }
        for field in SpokenField.allCases where field != .time {
            add(.accessibility, field.preference, "Speak " + field.title, false, "include spoken context")
        }
        for state in SpeechTransport.allCases {
            for event in SpeechEvent.allCases {
                let enabled = event.factoryValue(in: state)
                add(.accessibility, event.key(state), "\(state.rawValue.capitalized) · \(event.rawValue)", enabled)
            }
        }
        add(.files, ProjectListeningPreview.preferenceKey, "Include listening preview in saved projects", false, "Finder Quick Look project audio")
        add(.files, "newM4AEncoding", "New M4A documents", "aac", "Apple Lossless ALAC MPEG codec")
        add(.files, "exportOutputFolder", "Default output folder", nil, "destination directory")
        add(.files, "exchange.format", "Timeline format", "fcpxml", "export interchange OTIO AAF Final Cut")
        add(.files, "exchange.render", "Timeline audio", ProjectInterchange.Render.clips.rawValue, "export interchange render mix tracks editable clips")
        add(.files, "exchange.handles", "Clip handles (seconds)", 2.0, "export interchange trim extra audio timeline")
        add(.files, "exchange.rate", "Timeline sample rate", 0, "interchange import export conversion Hz")
        add(.files, "exportPathPattern", "Default file and folder pattern", "{format}/{track_name}", "template filename naming")
        for encoding in AudioEncoding.allCases {
            add(.files, DeliverySpecification.key(encoding), encoding.displayName + " delivery specification", nil,
                "verify target LUFS tolerance loudness maximum true peak dBTP sample rate channels")
            let key = EncoderSettings.key(encoding)
            items.append(Self(pane: .files, key: key, label: encoding.displayName + " encoder options",
                              factory: nil, keywords: "file", encoder: encoding))
            for option in EncoderOption.supported(by: encoding) {
                items.append(Self(pane: .files, key: key + "." + option.id, label: encoding.displayName + " · " + option.label,
                                  factory: nil, keywords: option.keywords, encoder: encoding, option: option))
            }
        }
        for effect in EffectDefinition.all {
            add(.effects, "effect.start." + effect.title, effect.title + " starting values", "last")
        }
        items += waveformEntries
        items += recordingEntries
        items += trackEntries
        items += ComparisonOptions.entries
        items += ExportSetup.entries
        return items
    }
}
