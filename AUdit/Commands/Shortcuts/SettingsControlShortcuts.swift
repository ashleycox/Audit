import Foundation

/// The search row, menu item and direct key must all reveal the same
/// control. Build the destinations from the settings index so conditional
/// controls can be found before the pane or its prerequisite is visible.
@MainActor enum SettingsControlShortcuts {
    private static let application = "AUdit Settings"
    private static let project = "Project Settings"

    static let destinations: [ShortcutTarget: String] = {
        var entries = [ShortcutTarget: String]()
        for entry in SettingEntry.catalogue(in: .standard) {
            for scope in [application, project] {
                if scope == project && (entry.pane == .shortcuts || entry.key == WarningPreference.voiceOverShortcut.rawValue) { continue }
                let target = ShortcutTarget(kind: "control", context: scope, name: "search." + entry.key,
                                            action: "Activate", label: "Show " + entry.pane.path + " › " + entry.label)
                entries[target] = entry.key
            }
        }
        return entries
    }()

    /// Resolve the key again against the receiving window. The active
    /// project may be using a different encoder or a different library.
    static func reveal(_ target: ShortcutTarget, in model: SettingsNavigation) -> Bool {
        guard model.sheet == nil, let key = destinations[target],
              let entry = SettingEntry.catalogue(in: model.defaults).first(where: { $0.key == key && model.includes($0) })
        else { return false }
        model.show(entry.pane, setting: entry)
        return true
    }

    /// Before the controls had names, a saved key could refer to the
    /// first picker in several different panes. Resolve those aliases only
    /// against the current pane. Never renumber them as new controls appear.
    static func previous(scope: String, name: String, verb: String) -> ShortcutTarget? {
        guard scope == application || scope == project else { return nil }
        let old: String
        switch name {
        case "launchAction", "transportLayout", "archivedTakeRetention", "shortcuts.preset",
             "speech.state", PausedWindMode.preference: old = "PopUpButton"
        case "initialEditorFocus", "playOneRegion", "waveformColour", "spokenTimeUnits": old = "PopUpButton (2)"
        case "playTwoRegion", "selectionColour": old = "PopUpButton (3)"
        case "playThreeRegion", "channelArrangement": old = "PopUpButton (4)"
        case "rulerUnits": old = "PopUpButton (5)"
        case "amplitudeRuler": old = "PopUpButton (6)"
        case "rewindSpeed": old = "Rewind speed, Rewind speed"
        case "fastForwardSpeed": old = "Fast-forward speed, Fast-forward speed"
        case "layout.name", "recordPreRoll", "minimumRecordingSpaceMB": old = "TextField"
        case "takeName", "recoveryDelay": old = "TextField (2)"
        case "closeGapAfterDelete", "monitorNewTracks", "recordButtonDictation",
             "warnAboutLayeredAudioSave", AutomaticWindowTiling.preference: old = "Switch"
        case "classicMouse", "showOverview", "warnAboutVoiceOverShortcuts": old = "Switch (2)"
        case "showMeter": old = "Switch (3)"
        default: return nil
        }
        return ShortcutTarget(kind: "control", context: scope, name: old, action: verb)
    }

    static let targets: Set<ShortcutTarget> = {
        var result = Set(destinations.keys)
        func add(_ scope: String, _ name: String, _ label: String, _ action: String = "Activate") {
            result.insert(.init(kind: "control", context: scope, name: name, action: action, label: label))
        }

        for scope in [application, project] {
            for pane in SettingsPane.allCases where scope == application || pane != .shortcuts {
                add(scope, pane.shortcutID, pane.title)
            }
            for group in SettingsGroup.allCases where group != .equipment {
                add(scope, group.shortcutID, group.pane.title + " › Show or hide " + group.title)
            }
            add(scope, "settings.search", "Search settings", "Focus")
            add(scope, "settings.categories", "Settings categories", "Focus")
            add(scope, "settings.matches", "Matching settings", "Focus")
            add(scope, "layout.name", "Layout name", "Focus")
            add(scope, "display.example", "Show waveform example")
            add(scope, "templates.name", "Template name", "Focus")
            add(scope, "Marker preview (seconds)", "Marker preview (seconds)", "Focus")
            for tab in GeneratorSettings.Tab.allCases { add(scope, tab.shortcutID, tab.title) }
            for field in SpokenField.allCases {
                for direction in ["up", "down"] {
                    add(scope, "spoken.order." + field.rawValue + "." + direction, "Move " + field.title + " " + direction)
                }
            }
            for tool in DetectionTool.allCases { add(scope, tool.key("copy"), tool.title + " › Copy From") }
            for (key, label) in [("Playback", "Playback"), ("Input monitoring", "Monitor input")] {
                for side in ["Left", "Right"] { add(scope, key + ".test" + side, label + " › Test " + side) }
            }
            for signal in ["Source", "Input", "Master", "Track"] { add(scope, signal, signal + " meters") }
            for (key, label) in [("takesFolder", "Recording folder"), ("scratchFolder", "Scratch folder"),
                                 ("exportOutputFolder", "Default output folder")] {
                add(scope, key + ".choose", "Choose " + label)
                add(scope, key + ".reset", "Reset " + label)
            }
            for format in AudioEncoding.allCases {
                add(scope, DeliverySpecification.key(format), "Edit " + format.displayName + " Delivery Specification")
                for option in EncoderOption.supported(by: format) {
                    add(scope, option.id, "Encoder › " + option.label, option.id == "encoder.broadcastStart" ? "Focus" : "Activate")
                }
            }
            if scope == application {
                for label in ["Rescan Plug-ins", "Add VST3 Folder…"] { add(scope, label, label) }
                add(scope, "clearWaveformSessions", "Manage waveform sessions")
            }
            add(scope, EquipmentRole.libraryKey, "Equipment role")
            add(scope, "plugin.changed", "Rescan Changed")
            add(scope, "analysis.availability", "On-device availability")
            add(scope, "quickRecording.newPreset", "New Recording Preset…")
            add(scope, "quickRecording.editPreset", "Edit Recording Preset…")
            add(scope, "quickRecording.deletePreset", "Delete Recording Preset…")
            for label in ["Refresh Devices", "Review Recoverable Takes…", "Save Layout", "Remove Layout"] { add(scope, label, label) }
            for (id, label) in [
                ("Show changed settings", scope == application ? "Show changed settings" : "Show project overrides"),
                ("Reset Section", "Reset Section…"),
                ("encoder.example", "Example filename and channel mapping"),
                ("analysis.availability", "Analysis availability"), ("detection.pauses.preview", "Preview pauses"),
                ("Include times when setting markers", "Include times when setting brackets or markers"),
                ("Selection markers", "Start bracket colour"),
                ("Snap waveform markers to the nearest zero crossing", "Snap selection brackets to the nearest zero crossing"),
                ("editing.selectAllTracksOnOpen", "Select all tracks on open"),
                ("encoder.defaults.format", "File type"), ("encoder.defaults.resetOption", "Reset One Option"),
                ("settings.resetWarnings", "Reset Warnings"), ("settingReview.resetMenu", "Settings Actions"),
                ("speech.state", "Transport state"), ("speech.previewEvents", "Preview announcements"),
                ("speech.hearExample", "Hear Example"), ("speech.previewWaveform", "Preview waveform"),
                ("layout.restoreMenu", "Restore Layout"), ("layout.restore", "Restore Visible Controls"),
                ("effects.choice", "Effect"), ("plugin.results", "Scan results"), ("plugin.perEffect", "Editor for this plug-in")
            ] {
                add(scope, id, label)
            }
            for command: EditorCommand in [.playOne, .playTwo, .playThree] {
                for verb in ["Decrease", "Increase", "Focus"] {
                    add(scope, "transport.repeatCount." + command.rawValue, command.title + " repeats", verb)
                }
            }
            for effect in EffectDefinition.all {
                add(scope, "effect.start." + effect.title, "Start " + effect.title + " with")
            }
        }

        // Project Settings presents a single button for a shared group.
        // An application's stepper, text field or picker can therefore be
        // a button with a different name and action in this window.
        let sharedLinks: Set<String> = [
            "launchAction", AutomaticWindowTiling.preference, "pointer.dragThreshold", "pointer.edgeSpeed",
            "pointer.reverseScroll", QuickRecordingPresets.menuBarKey, InputCalibration.key, "newM4AEncoding",
            "newSoundRate", "newProjectTemplate", WaveformSession.preference, "waveformCacheMiB",
            "archivedTakeRetention", "sessionRetention", "eventRetention", "analysisRetention"
        ]
        add(project, "plugin.folders", "Open plug-in folders and scanning in AUdit Settings")

        // Direct controls have a different action from the search row.
        // A key bound to a switch must never navigate away from a field
        // in another pane and change a hidden value.
        let fields: Set<String> = [
            "cutJoinThresholdDB", "defaults.noise.duration", "defaults.noise.level", "defaults.silence.duration",
            "defaults.tone.duration", "defaults.tone.endFrequency", "defaults.tone.frequency", "defaults.tone.level",
            "defaults.tone.phase", "fade.bracketOverlap", "fade.clipboardOverlap", "fade.in", "fade.out",
            "fade.timelineOverlap", "fastForwardSpeed", "minimumRecordingSpaceMB", "navigation.coarseEdge.percent",
            "navigation.seek.percent", "projectRecordingOffset", "recordDropoutMinimumMS", "recordQuietDelay",
            "recordQuietThreshold", "recoveryDelay", "rewindSpeed", "searchThresholdDB", "skipSeconds",
            "snap.clipEdges.radius", "snap.gridMS", "snap.headAndBrackets.radius", "snap.timeGrid.radius",
            "snap.timelineMarkers.radius", "snapSelectionToMarkers.radius",
            "sample.jump", "sample.length", "snapSearchMS", "cutPreviewBefore", "cutPreviewAfter",
            "effectPreviewSeconds", "takeName", "takePattern", "takeSplitSeconds", "takeSplitMB", "recordPreRoll",
            "openingZoomSeconds", "exchange.handles", "exportPathPattern", "waveformCacheMiB",
            "scrub.duration", "scrub.gain", "timing.frequency", "timing.interval", "timing.search",
            "transport.passPause", "analysis.pauseSeconds", "analysis.quietLevelDB", "analysis.target", "analysis.tolerance",
            "caption.gap", "caption.maximum", "caption.minimum", "caption.speed", "newTrack.prefix",
            "spectrum.floor", "spectrum.high", "spectrum.low", "spectrum.range", "automaticCueGap"
        ]
        let steppers: Set<String> = [
            "recordCountIn", "recordTempo", "caption.characters", "caption.lines", "timing.confidence",
            "analysis.dropoutMinimumMS", "analysis.imbalanceDecibels", "analysis.leadIn", "analysis.leadOut",
            "analysis.loudnessWindow", "analysis.overloadMinimumFrames", "analysis.resultLimit", "analysis.roomToneCeiling",
            "analysis.soundSimilarity", "analysis.takeWords", "analysis.topicSimilarity", "analysis.transitionDecibels",
            "analysisSoundConfidence", "newSoundChannels", "timelineBrowser.cueSeconds"
        ]
        let choices: Set<String> = [
            "analysis.announceResults", "analysis.channels", "analysis.check.dropout", "analysis.check.imbalance",
            "analysis.check.levelChange", "analysis.check.measurement", "analysis.check.overload",
            "analysis.check.pause", "analysis.check.roomTone", "analysis.check.sound", "analysis.check.transcript",
            "analysis.dialogueFocus", "analysis.highlightFinding", "analysis.order", "analysis.paneBelowEditor",
            "analysis.recipeName", "analysis.soundProcessor", "analysis.stage", "analysisCaptionFollow",
            "analysisLiveCaptions", "analysisRetention", "analysisSpeechLocale", "analysisSpeechSensitivity",
            "analysisSystemCaptionStyle", "analysisTranslationLanguage", "archivedTakeRetention", "caption.clock",
            "caption.format", "caption.speakers", "clippingRepeatSeconds", "commandPaletteShowShortcuts",
            "commandPaletteShowUnavailable", "cutPreviewLinked", "defaults.noise.color", "defaults.noise.length",
            "defaults.silence.length", "defaults.tone.length", "defaults.tone.sweep", "defaults.tone.toneChannels",
            "defaults.tone.wave", "dictationInput", "editStatusUnits", "editorChannelPatterns",
            "editorClippingIndicator", "editorNumericMeters", "editorStrongGuides", "editorTextSize",
            "editorTransportLabels", "eventRetention", "exchange.format", "exchange.rate", "exchange.render",
            "fade.bracketPower", "fade.clipboardPower", "fade.logIn",
            "fade.logOut", "fade.shorten", "fade.timelinePower", "fallbackToSystemOutput", "finishMarkerColour",
            "guide.grid", "guide.playhead", "guide.preview", "heldSeekSeconds", "layout.analysisPane",
            "layout.projectInspector", "layout.projectOverview", "liveEditStatus",
            "markerWidth", "meterClipReset", "meterFloor", "meterHoldSeconds", "meterRelative",
            "meterResetWhenStopped", "meterStyle", "monitorDevice", "monitorPair", "monitorRole",
            "navigation.coarseEdge.unit", "navigation.fineEdge.interval", "navigation.fineEdge.unit",
            "navigation.seek.unit", "navigation.skip.unit", "newM4AEncoding", "newProjectRate", "newProjectTemplate",
            "newSoundRate", "openingZoomCustom", "outputBufferFrames", "playbackDevice", "playbackPair",
            "playbackRole", "pointer.dragThreshold", "pointer.edgeSpeed", "pointer.reverseScroll",
            "pointer.selectedDrag", "pointer.zoomAnchor", "postEdit.deletion", "postEdit.effect", "postEdit.insert",
            "postEdit.mix", "postEdit.overwrite", "postEdit.paste", "postEdit.replace", "previewRangeUnits",
            "projectRecordingInput", "projectRecordingOwnInput", "recordAvailableInputs", "recordInputWarnings",
            "recordWithoutMonitor", "recordingCalibration.v1", "recordingInput", "rememberWaveformSessions",
            "ruler.origin", "ruler.secondOrigin", "scrub.limit", "scrub.mode", "selectionColour", "sessionRetention",
            "showEditStatus", "showEditorTransport", "showHelpTags", "showLiveInputWarnings", "showPreviewRange",
            "showRecordingCountdown", "showRecordingInMenuBar", "showSelectionControls", "snap.clipEdges",
            "snap.headAndBrackets", "snap.priority", "snap.timeGrid", "snap.timelineMarkers",
            "snapSelectionToMarkers", "spectrum.fft", "spectrum.logarithmic", "spectrum.overlap", "spectrum.palette",
            "spectrum.window", "speech.coalesceUpdates", "speech.detailedConfirmations", "speech.prioritiseRecording",
            "speech.quietPlayback", "spokenContext.channel", "spokenContext.cue", "spokenContext.track",
            "spokenMeterSeconds", "spokenPrecision", "timelineBrowser.filter", "timelineBrowser.focusSearch",
            "timelineBrowser.order", "timelineBrowser.sideBySide", "timelineBrowser.time",
            "timelineBrowser.voiceOverRotors", "timing.channel", "warnAboutLayeredAudioSave",
            "warnAboutVoiceOverShortcuts", "waveActivityDB", "waveformColour",
            "launchAction", "initialEditorFocus", "channelArrangement", "rulerUnits", "amplitudeRuler",
            "closeGapAfterDelete", "classicMouse", "transportLayout", "showOverview", "showMeter", "spokenTimeUnits",
            "monitorNewTracks", "recordButtonDictation", "playOneRegion", "playTwoRegion", "playThreeRegion",
            "effectPreviewPosition", "effectPreviewLoop", "pluginEditor", "takeSplitRule", "sample.context", "sample.span",
            "sample.fit", "snapReference", "followPlayhead", "overviewHeight", "transport.stopRule", "transport.selectionEnd",
            "ruler.secondary", "ruler.rate", PausedWindMode.preference, PlaybackChannelMode.key, AutomaticWindowTiling.preference
        ]
        for entry in SettingEntry.catalogue(in: .standard) {
            let key = entry.key
            if entry.isProjectValue {
                add(project, "pin." + key, entry.keepInProjectTitle)
                add(project, "inherit." + key, entry.useApplicationTitle)
            }
            if sharedLinks.contains(key) { add(project, key, "Open " + entry.label + " in AUdit Settings") }
            let verbs: [String]
            if fields.contains(key) || (key.hasPrefix("detection.") && !key.hasSuffix(".channel") &&
                !key.hasSuffix(".channels") && !key.hasSuffix(".quiet")) ||
                (key.hasPrefix("audition.") && !key.hasSuffix(".loop") && !key.hasSuffix(".source")) {
                verbs = ["Focus"]
            }
            else if steppers.contains(key) { verbs = ["Increase", "Decrease", "Focus"] }
            else if key.hasPrefix("audition.") || key.hasPrefix("detection.") || key.hasPrefix("meter.") ||
                choices.contains(key) || SpeechTransport.allCases.contains(where: { key.hasPrefix("speech." + $0.rawValue + ".") }) {
                verbs = ["Activate"]
            } else { continue }
            for scope in [application, project] where scope == application || !ProjectPreferenceSchema.shared.contains(key) {
                for verb in verbs { add(scope, key, entry.pane.path + " › " + entry.label, verb) }
            }
        }

        for (id, label) in [
            ("shortcuts.preset", "Shortcut preset"), ("MenuButton", "Manage shortcuts"), ("shortcuts.filter", "Filter shortcuts"),
            ("arrow.clockwise", "Refresh Controls"), ("shortcuts.showAll", "Show All"), ("Add Shortcut…", "Add Shortcut…"),
            ("shortcuts.edit", "Edit Shortcut"), ("MenuButton (2)", "Remove Shortcut")
        ] {
            add(application, id, label)
        }
        add(application, "shortcuts.dismissError", "Dismiss shortcut preset error")
        let copy = ShortcutPresetCopy.scope
        add(copy, "shortcuts.copyName", "Preset name", "Focus")
        add(copy, "shortcuts.copy", "Duplicate")
        add(copy, "shortcuts.cancelCopy", "Cancel")
        add(application, "shortcutCatalogue", "Commands and shortcuts", "Focus")
        add(application, "Search commands or shortcuts", "Search commands or shortcuts", "Focus")
        for (id, label) in [("Record Shortcut", "Record Shortcut"), ("PopUpButton", "Key"),
                            ("shortcuts.heldKey", "Held Key"), ("shortcuts.assign", "Assign or reassign"), ("Cancel", "Cancel")] {
            add("Assign Shortcut", id, label)
        }
        for modifier in ["Cmd", "Shift", "Option", "Ctrl"] { add("Assign Shortcut", modifier, modifier) }
        let review = ShortcutChangeReview.scope
        add(review, "shortcuts.searchChanges", "Search changes", "Focus")
        add(review, "shortcuts.unchanged", "Include unchanged new defaults")
        add(review, "shortcuts.changes", "Shortcut changes", "Focus")
        add(review, "shortcuts.cancelReview", "Cancel")
        add(review, "shortcuts.applyReview", "Apply preset or restore Default")
        return result
    }()
}

extension SettingsWindowController {
    /// Row views are recycled as the sidebar scrolls. Resolve their actions
    /// by pane or setting identity, independent of which rows are on screen.
    /// These identifiers also preserve bindings made before the split view.
    func navigationActions(scope: String) -> [InterfaceShortcuts.Action] {
        let model = navigation
        let toolbar = settingsToolbar
        var actions = [InterfaceShortcuts.Action]()
        func add(_ name: String, _ title: String, verb: String = "Activate", enabled: Bool = true,
                 perform: @escaping @MainActor () -> Bool) {
            let target = ShortcutTarget(kind: "control", context: scope, name: name, action: verb, label: title)
            actions.append(.init(target: target, enabled: enabled && model.sheet == nil) {
                enabled && model.sheet == nil && perform()
            })
        }
        add("settings.search", "Search settings", verb: "Focus") { toolbar.focusSearch() }
        add("Show changed settings", model.project == nil ? "Show changed settings" : "Show project overrides") {
            toolbar.toggleFilter()
            return true
        }
        add("settingReview.open", "Compare Settings…") { toolbar.compare(); return true }
        if model.project != nil {
            for entry in model.overridesInPane {
                // Existing folder reset shortcuts now use the same
                // reversible removal as every other project setting.
                if ProjectPreferenceSchema.folders.contains(entry.key) {
                    add(entry.key + ".reset", "Reset " + entry.label) { model.inherit(entry.key) }
                }
                add("inherit." + entry.key, entry.useApplicationTitle) {
                    model.inherit(entry.key)
                }
            }
            add("settingReview.transfer", "Transfer Settings…") { toolbar.transfer(); return true }
        }
        add("settingReview.resetMenu", "Settings Actions") { toolbar.openResetMenu() }
        add("Reset Section", "Reset Section…", enabled: !model.resettable(model.entries).isEmpty) {
            toolbar.resetSection()
            return model.sheet == .reset
        }
        add("settingReview.undo", "Undo Reset", enabled: model.undoReset != nil) {
            guard model.undoReset != nil else { return false }
            toolbar.undoReset()
            return true
        }
        for pane in model.panes {
            add(pane.shortcutID, pane.title) {
                model.query = ""
                model.changedOnly = false
                model.show(pane)
                return true
            }
        }
        if model.filtering {
            for entry in model.results {
                add("search." + entry.key, entry.label + ", " + entry.location) {
                    model.show(entry.pane, setting: entry)
                    return true
                }
            }
        }
        return actions
    }
}
