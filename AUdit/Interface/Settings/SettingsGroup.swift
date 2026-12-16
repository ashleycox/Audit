import SwiftUI

/// One identity links a group to its search results, keyboard action and
/// change indicator. The identity stays the same if we edit a title.
enum SettingsGroup: String, CaseIterable {
    case previewRange, snap, pointer, fades, afterEdit, repair
    case commandSearch
    case cutPreview, playRegions, scrub, auditions
    case channels, legibility, rulers, spectrum, meters, windowLayout, savedLayouts
    case announcements, spokenPosition, description
    case findingPreview, recipeChecks, search, find, markers, pauses
    case split, quality, timing, recognition, delivery
    case transportRecord, inputWarnings, quickRecording, takeFiles, calibration, recordingHistory
    case deviceBehaviour, equipment
    case packages, interchange, exportSetups
    case newTracks, headers, clipBrowser
    case comparison, effectDefaults, plugins
    case localStorage, privacy
    case toneDetails, noiseDetails, speechDetails

    // The equipment disclosure predates the common form component.
    var shortcutID: String { self == .equipment ? "equipment.expand" : "settings.group." + rawValue }

    var pane: SettingsPane {
        switch self {
        case .previewRange, .snap, .pointer, .fades, .afterEdit,
             .repair, .commandSearch: .editing
        case .cutPreview, .playRegions, .scrub, .auditions: .transport
        case .channels, .legibility, .rulers, .spectrum, .headers, .windowLayout,
             .savedLayouts: .display
        case .announcements, .spokenPosition, .description: .accessibility
        case .findingPreview, .recipeChecks, .search, .find, .markers,
             .pauses, .split, .quality, .timing, .recognition,
             .delivery: .analysis
        case .transportRecord, .inputWarnings, .quickRecording, .takeFiles, .calibration, .recordingHistory: .recording
        case .deviceBehaviour, .equipment, .meters: .devices
        case .packages, .interchange, .exportSetups: .files
        case .newTracks, .clipBrowser: .templates
        case .comparison, .effectDefaults, .plugins: .effects
        case .localStorage, .privacy: .storage
        case .toneDetails, .noiseDetails, .speechDetails: .generators
        }
    }

    var title: String {
        switch self {
        case .previewRange: "Preview range"
        case .snap: "Snapping while dragging"
        case .pointer: "Mouse and trackpad"
        case .fades: "Fades and overlaps"
        case .afterEdit: "After editing"
        case .repair: "Sample Editor"
        case .commandSearch: "Run Command"
        case .cutPreview: "Cut preview"
        case .playRegions: "Play regions and repeats"
        case .channels: "Channels, rulers and scrolling"
        case .equipment: "Equipment roles"
        case .scrub: "Ruler scrubbing"
        case .auditions: "Audition context"
        case .transportRecord: "Waveform Record button"
        case .inputWarnings: "Input warnings"
        case .legibility: "Editor legibility"
        case .rulers: "Rulers and guides"
        case .spectrum: "Spectrogram"
        case .meters: "Level meters"
        case .windowLayout: "Window layout"
        case .savedLayouts: "Saved layouts on this Mac"
        case .announcements: "VoiceOver announcements"
        case .spokenPosition: "Spoken position"
        case .description: "Waveform description"
        case .findingPreview: "Finding auditions"
        case .recipeChecks: "Checks for recording quality and playback review"
        case .search: "Search and repeated takes"
        case .find: DetectionTool.find.title
        case .markers: DetectionTool.markers.title
        case .pauses: DetectionTool.pauses.title
        case .split: DetectionTool.split.title
        case .quality: "Recording quality"
        case .timing: "Align Recording and Restore Speed"
        case .recognition: "Speech and captions"
        case .delivery: "Caption delivery"
        case .quickRecording: "Quick Recording and triggers"
        case .takeFiles: "Take names and file splitting"
        case .calibration: "Input timing correction"
        case .recordingHistory: "Recording history and recovery"
        case .deviceBehaviour: "Output behaviour"
        case .packages: "Project packages"
        case .interchange: "Timeline interchange"
        case .exportSetups: "Export setups"
        case .newTracks: "New tracks and clips"
        case .headers: "Track headers"
        case .clipBrowser: "Clips & Markers"
        case .comparison: "A/B listening"
        case .effectDefaults: "Starting values"
        case .plugins: "Plug-ins"
        case .localStorage: "Local storage"
        case .privacy: "Privacy"
        case .toneDetails: "Phase and channels"
        case .noiseDetails: "Distribution, filters and channels"
        case .speechDetails: "Pitch, intonation and punctuation"
        }
    }
}

extension SettingsGroup {
    /// Legacy detection settings predate the per-tool prefixes. Keep their
    /// storage keys, including the two thresholds shared with Audio Analysis.
    static func detector(_ tool: DetectionTool) -> Self {
        switch tool {
        case .find: .find
        case .markers: .markers
        case .pauses: .pauses
        case .split: .split
        }
    }

    @MainActor static func containing(_ key: String) -> Self? {
        // Pinning is a form action. Reveal a folded row before asking
        // the same button to keep its current value in this project.
        let key = key.hasPrefix("pin.") ? String(key.dropFirst(4)) : key
        switch key {
        case "previewRangeUnits", "showPreviewRange": return .previewRange
        case "snapSelectionToMarkers", "snapSelectionToMarkers.radius": return .snap
        case "cutPreviewLinked", "cutPreviewBefore", "cutPreviewAfter", PreviewMeasurements.joinKey: return .cutPreview
        case "playOneRegion", "playTwoRegion", "playThreeRegion", "playOneRepeats", "playTwoRepeats",
             "playThreeRepeats": return .playRegions
        case "channelArrangement", "rulerUnits", "amplitudeRuler", "openingZoomCustom",
             "openingZoomSeconds", "followPlayhead", "overviewHeight": return .channels
        case EquipmentRole.libraryKey, EquipmentRole.localKey: return .equipment
        case "recordButtonDictation": return .transportRecord
        case "recording.warningType", RecordingWarningOptions.showLiveKey, RecordingWarningOptions.enabledKey,
             RecordingWarningOptions.delayKey, RecordingWarningOptions.dropoutKey, RecordingWarningOptions.thresholdKey:
            return .inputWarnings
        case WaveformWindowLayout.toolbar, "documentLayouts", "layout.name", "layout.restoreMenu",
             "Save Layout", "Remove Layout": return .savedLayouts
        case "showSelectionControls", "showEditorTransport": return .windowLayout
        case "editorTextSize", "editorTransportLabels", "editorStrongGuides", "editorChannelPatterns",
             "editorNumericMeters", "editorClippingIndicator": return .legibility
        case "waveActivityDB", "speech.previewWaveform": return .description
        case "spokenTimeUnits", "spokenPrecision", "spokenFieldOrder", "speech.hearExample": return .spokenPosition
        case "announceTimes", "Include times when setting markers", "spokenMeterSeconds", "heldSeekSeconds",
             "clippingRepeatSeconds": return .announcements
        case "analysis.leadIn", "analysis.leadOut", "analysis.dialogueFocus": return .findingPreview
        case "analysis.soundProcessor", "analysis.soundSimilarity", "analysis.topicSimilarity",
             "analysis.takeWords", "analysis.resultLimit": return .search
        case "analysis.loudnessWindow", "analysis.dropoutMinimumMS", "analysis.overloadMinimumFrames",
             "analysis.transitionDecibels", "analysis.imbalanceDecibels": return .quality
        case "searchThresholdDB": return .find
        case "automaticCueGap": return .markers
        case "analysis.pauseSeconds", "analysis.quietLevelDB": return .pauses
        case "Source", "Input", "Master", "Track": return .meters
        case "analysis.availability", "analysis.roomToneCeiling": return .recognition
        case "analysisSpeechLocale", "analysisTranslationLanguage", "analysisSpeechSensitivity", "analysisSoundConfidence",
             "analysisLiveCaptions", "analysisCaptionFollow", "analysisSystemCaptionStyle": return .recognition
        case QuickRecordingPresets.menuBarKey, QuickRecordingPresets.libraryKey: return .quickRecording
        case "takeName", "takePattern", "takeSplitRule", "takeSplitSeconds", "takeSplitMB": return .takeFiles
        case InputCalibration.key, InputCalibration.offsetKey, "recordingOffsets": return .calibration
        case "outputBufferFrames", "fallbackToSystemOutput": return .deviceBehaviour
        case ProjectListeningPreview.preferenceKey: return .packages
        case ExportSetup.key: return .exportSetups
        case "newTrack.height", "newTrack.headers": return .headers
        case "effects.choice": return .effectDefaults
        case "Rescan Plug-ins", "Add VST3 Folder…": return .plugins
        case WorkPrivacy.commands, WorkPrivacy.analysis, "privacy.review": return .privacy
        case "keepRecordingHistory", "eventRetention", "analysisRetention", "waveformCacheMiB",
             "sessionRetention", "storage.review": return .localStorage
        case "defaults.tone.phase", "defaults.tone.toneChannels", "defaults.tone.relativePhase": return .toneDetails
        case "defaults.noise.distribution", "defaults.noise.lowCut", "defaults.noise.highCut",
             "defaults.noise.seed", "defaults.noise.independentChannels": return .noiseDetails
        case "generator.speech.pitch", "generator.speech.intonation", "generator.speech.punctuation",
             "generator.speech.punctuationPhrasing", "generator.speech.list", "generator.speech.presets": return .speechDetails
        default: return prefixes.first { key.hasPrefix($0.0) }?.1
        }
    }

    private static let prefixes: [(String, Self)] = [
        ("sample.", .repair), ("pointer.", .pointer), ("snap.", .snap), ("fade.", .fades),
        ("commandPalette", .commandSearch), ("postEdit.", .afterEdit),
        ("transport.repeatCount.", .playRegions), ("equipment.", .equipment),
        ("scrub.", .scrub), ("audition.", .auditions), ("spectrum.", .spectrum),
        ("ruler.", .rulers), ("guide.", .rulers), ("meter", .meters), ("layout.", .windowLayout),
        ("speech.", .announcements), ("spoken.order.", .spokenPosition), ("spokenContext.", .spokenPosition),
        ("analysis.check.", .recipeChecks), ("caption.", .delivery), ("timing.", .timing),
        ("detection.find.", .find), ("detection.markers.", .markers), ("detection.pauses.", .pauses),
        ("warning.", .inputWarnings), ("detection.split.", .split), ("quickRecording.", .quickRecording), ("calibration.", .calibration),
        ("exchange.", .interchange), ("exportSetup.", .exportSetups),
        ("trackHeader.", .headers), ("newTrack.", .newTracks), ("newClip.", .newTracks),
        ("timelineBrowser.", .clipBrowser), ("compare.", .comparison),
        ("effect.start.", .effectDefaults), ("plugin", .plugins)
    ]

    static let historyKeys: Set<String> = [
        "keepRecordingHistory", "eventRetention", "analysisRetention", "archivedTakeRetention"
    ]

    /// A direct binding belongs to a control in the current pane. The
    /// separate Show action can navigate across panes without changing it.
    @MainActor var shortcutTargets: [ShortcutTarget] { Self.controls[self] ?? [] }

    /// An editor may have bound a secondary action (such as focusing
    /// a checkbox) discovered in an earlier version. Include such bindings
    /// in addition to the actions advertised before a pane has opened.
    @MainActor static func assignedControls(in store: ShortcutStore) -> [Self: [ShortcutTarget]] {
        guard store.activeName != ShortcutPreset.factory.name else { return [:] }
        let active = store.active.bindings.compactMap { key, chords in
            !chords.isEmpty && key.hasPrefix("control/") ? ShortcutTarget(id: key) : nil
        }
        return grouped(active)
    }

    @MainActor private static let controls: [Self: [ShortcutTarget]] = {
        grouped(SettingsReviewShortcuts.targets.union(TrackShortcutCatalogue.targets)
            .union(RecordingShortcutCatalogue.targets).union(WaveformShortcutCatalogue.targets))
    }()

    @MainActor private static func grouped(_ targets: some Sequence<ShortcutTarget>) -> [Self: [ShortcutTarget]] {
        var groups = [Self: [ShortcutTarget]]()
        for target in targets where target.applies(toScope: "AUdit Settings") || target.applies(toScope: "Project Settings") {
            guard let key = target.controlName, key != Self.equipment.shortcutID else { continue }
            let storageKey = key.hasPrefix("pin.") ? String(key.dropFirst(4)) : key
            if historyKeys.contains(storageKey) || key == "Review Recoverable Takes…" {
                groups[.recordingHistory, default: []].append(target)
            }
            if let group = containing(key) { groups[group, default: []].append(target) }
        }
        return groups
    }
}

extension SettingEntry {
    var group: SettingsGroup? {
        guard let group = SettingsGroup.containing(key), group.pane == pane else { return nil }
        return group
    }
}
