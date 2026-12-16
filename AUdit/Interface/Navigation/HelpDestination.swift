import AppKit

/// Help Viewer searches by named anchor, while the manual uses heading IDs.
/// The generator emits both from the same source, including a pane-qualified
/// index for labels such as "Duration" that occur in more than one form.
enum HelpDestination {
    private static let book = "com.tbmw.audit.help"

    /// Load the index once, off the main actor. No project or search text is
    /// sent to Help Viewer and no network connection is needed.
    private static let index = Task.detached(priority: .utility) { () -> [String: String] in
        guard let bundle = Bundle.main.url(forResource: "AUdit", withExtension: "help"),
              let bytes = try? Data(contentsOf: bundle.appending(path: "Contents/Resources/en.lproj/destinations.json")),
              let entries = try? JSONDecoder().decode([String: String].self, from: bytes) else { return [:] }
        return entries
    }

    /// Preserve human-readable topic names rather than trying to reverse
    /// capitalisation and punctuation from the generated anchor names.
    static let topics = Task.detached(priority: .utility) { () -> [String: String] in
        guard let bundle = Bundle.main.url(forResource: "AUdit", withExtension: "help"),
              let bytes = try? Data(contentsOf: bundle.appending(path: "Contents/Resources/en.lproj/topics.json")),
              let entries = try? JSONDecoder().decode([String: String].self, from: bytes) else { return [:] }
        return entries
    }

    static func identifier(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func resolve(_ keys: [String]) async -> String? {
        let entries = await index.value
        return keys.lazy.compactMap { entries[$0] }.first
    }

    @MainActor static func open(_ keys: [String], fallback: String) {
        Task {
            if let anchor = await resolve(keys) {
                NSHelpManager.shared.openHelpAnchor(anchor, inBook: book)
            } else {
                // Also works with a Help book from before the anchor index.
                NSHelpManager.shared.find(fallback, inBook: book)
            }
        }
    }
}

extension SettingEntry {
    var helpKeys: [String] {
        let context = HelpDestination.identifier(pane.title)
        let prefix = "setting." + context + "."
        let control = label.components(separatedBy: " · ").last ?? label
        var labels = [label, control, control.components(separatedBy: " (").first ?? control]
        if let option { labels.insert(option.label, at: 0) }
        if key.hasPrefix("effect.start.") { labels.append("Starting values") }
        if deliveryFormat != nil { labels.append("Delivery Specification") }
        if let subsection { labels.append(subsection) }
        return labels.map { prefix + HelpDestination.identifier($0) } + ["pane." + context, "settings-reference"]
    }
}

extension EditorCommand {
    /// Keep action-specific destinations stable when a dynamic menu title
    /// changes, or the command is invoked from the keyboard or a toolbar.
    func helpTopic(menu: String) -> String {
        switch self {
        case .commandMacros: return "chain-built-in-effects-and-plug-ins"
        case .timecodeReference, .readSMPTE: return "markers-and-zoom"
        case .mixAutomation: return "edit-clips-and-mix-a-project"
        case .trimSilence: return "volume-filters-and-stereo-effects"
        case .trim, .trimBeginning, .trimEnd, .blendMarker: return "trim-the-ends-or-blend-a-join"
        case .cutAllTracks, .deleteAllTracks, .moveSelectionCloseGap, .moveSelectionLeaveSilence: return "edit-across-tracks"
        case .manageTakes, .recordTake: return "record-takes-and-assemble-a-performance"
        case .processorPopClick, .repairCentre: return "review-clicks-and-clipped-peaks"
        case .sampleEditor, .processorInterpolate: return "repair-individual-samples"
        case .reviewStagedEdits, .stageFindingCut, .stageFindingRepair, .stageFindingRoomTone: return "stage-edits-from-findings"
        case .shareSelection, .shareProjectMix, .shareProjectArchive: return "share-and-work-from-finder"
        case .saveProjectAs, .saveAs, .saveDocument: return "save-and-export"
        case .exportTracks, .exportSelection, .exportSound: return "export-one-or-more-formats"
        case .effectsRack, .editEffectChain, .editPluginChain, .trackEffects: return "chain-built-in-effects-and-plug-ins"
        case .audioClipboards, .copy, .paste, .pasteNew, .mixClipboard: return "use-the-audio-clipboard"
        case .cut, .deleteSelection, .previewCut, .previewCutAllTracks: return "review-edits-by-ear"
        case .browseUndoHistory, .undo, .redo: return "browse-and-restore-edit-history"
        case .findAudio: return "find-audio-insert-silence-and-audition-loops"
        case .generateTone, .replaceSelectionWithTone: return "generate-a-tone"
        case .generateNoise, .replaceSelectionWithNoise: return "generate-noise"
        case .generateTextToSpeech: return "generate-text-to-speech"
        case .expressionEvaluator: return "expression-evaluator"
        case .playbackOutput: return "audio-devices-recording-defaults-and-recovery"
        case .record: return "record-hardware-or-mac-audio"
        case .projectSettings: return "change-settings-for-one-project"
        case .showSettings: return "change-audit-settings"
        case .showShortcuts, .shortcutHelp, .shortcutPractice, .assignFocusedShortcut: return "find-commands-and-customise-shortcuts"
        case .browseClipsAndCues, .readEditTarget: return "find-clips-and-choose-edit-targets"
        default: break
        }
        // Menu groups describe the job. The Help chapters also describe
        // how to operate each particular family of effect controls.
        switch effectDefinition {
        case .basic: return "more-effects"
        case let .catalog(effect):
            switch effect {
            case .adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps, .autoGain, .shapeVolume,
                 .matchVolume, .loudness, .equalizer, .parametric, .bandpass, .bandstop, .silenceReduction, .spectrum,
                 .smoother, .channelMixer, .maxMatch, .stereoCenter:
                return "volume-filters-and-stereo-effects"
            default: return "processing-effects"
            }
        default: break
        }
        let components = menu.components(separatedBy: " → ")
        if components.contains("Tracks") || components.contains("Clips") { return "edit-clips-and-mix-a-project" }
        if components.contains("Staged Edits") { return "stage-edits-from-findings" }
        if components.contains("Markers") || components.contains("Zoom") { return "markers-and-zoom" }
        if components.contains("Selection") { return "mark-recall-and-measure-a-selection" }
        if components.contains("Navigate") { return "navigate-the-waveform" }
        switch components.first {
        case "File", "Window": return "file-and-window-commands"
        case "Tools": return "process-a-folder-of-recordings"
        case "Transport": return "transport-and-playback-ranges"
        case "Analysis": return "work-through-the-analysis-window"
        case "Recording": return "set-up-a-multitrack-recording"
        case "Effects": return "apply-and-compare-effects"
        case "View": return "arrange-the-waveform-window"
        case "Edit": return "mark-recall-and-measure-a-selection"
        default: return "start-here"
        }
    }
}
