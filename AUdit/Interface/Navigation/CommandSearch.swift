import Foundation

/// Match the words an editor would use for a task. Titles and menu
/// paths come from the installed menu, including dynamic Show/Hide labels.
struct CommandSearch {
    private let words: [String]
    private let phrase: String

    init(_ query: String) {
        phrase = Self.normalized(query)
        words = phrase.split(separator: " ").map(String.init)
    }

    /// Fold punctuation into word boundaries. A pasted menu path, an
    /// ellipsis and the two spellings of "plug-in" all work as input.
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    // Short task names must not lose to unrelated title prefixes
    // (for example, typing comp should find comping before Compare).
    private static let commonNames: [String: EditorCommand] = [
        "remove background noise": .noiseReduction, "remove noise": .noiseReduction,
        "comp": .manageTakes, "crop": .trim, "trim": .trim, "eq": .processorEqualizer,
        "gain": .changeVolume, "amplify": .changeVolume, "lufs": .processorLoudness,
        "normalize": .normalize, "normalise": .normalize, "render": .exportSound,
        "bounce": .exportSound, "stems": .exportTracks, "copy selection to file": .exportSelection,
        "mixdown": .exportSound, "cursor": .goToTime, "automation": .mixAutomation,
        "preferences": .showSettings, "cue": .addCue, "history": .browseUndoHistory
    ]

    private enum Match: Int { case exact, leading, title, alias, context }

    private func match(_ command: EditorCommand, title: String, menu: String) -> Match? {
        guard !words.isEmpty else { return .exact }
        let name = Self.normalized(title)
        if name == phrase || Self.commonNames[phrase] == command { return .exact }
        if name.hasPrefix(phrase) { return .leading }
        if words.allSatisfy(name.contains) { return .title }
        let task = name + " " + command.searchAliases
        if words.allSatisfy(task.contains) { return .alias }
        let description = task + " " + Self.normalized(menu + " " + command.helpTagText)
        return words.allSatisfy(description.contains) ? .context : nil
    }

    /// Rank once per candidate. Do not revalidate the active document
    /// from inside a sorting comparator or reorder an empty search.
    func results(in commands: [EditorCommand], title: (EditorCommand) -> String, menu: (EditorCommand) -> String,
                 pins: Set<String>, recent: [String], including: (EditorCommand) -> Bool) -> [EditorCommand] {
        struct Row {
            let command: EditorCommand
            let match: Match
            let pinned: Bool
            let recent: Int
            let location: String
            let title: String
        }
        let candidates = commands.compactMap { command -> Row? in
            let name = title(command), path = menu(command)
            guard let match = match(command, title: name, menu: path), including(command) else { return nil }
            return Row(command: command, match: match, pinned: pins.contains(command.rawValue),
                       recent: recent.firstIndex(of: command.rawValue) ?? .max, location: path, title: name)
        }
        return candidates.sorted { a, b in
            if a.match != b.match { return a.match.rawValue < b.match.rawValue }
            if a.pinned != b.pinned { return a.pinned }
            if a.recent != b.recent { return a.recent < b.recent }
            let location = a.location.localizedStandardCompare(b.location)
            if location != .orderedSame { return location == .orderedAscending }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.map(\.command)
    }

    /// Merge live destinations into the existing command ranking. Empty
    /// searches keep the familiar pinned, recent and menu order. A precise
    /// request for a format or input should win over a loose description.
    @MainActor func matches(in commands: [EditorCommand], destinations: [CommandDestination],
                            title: (EditorCommand) -> String, menu: (EditorCommand) -> String,
                            pins: Set<String>, recent: [String], showUnavailable: Bool,
                            available: (EditorCommand) -> Bool) -> [CommandMatch] {
        let ordered = results(in: commands, title: title, menu: menu, pins: pins, recent: recent) {
            showUnavailable || available($0)
        }
        let standard = ordered.map { CommandMatch($0, title: title($0), path: menu($0)) }
        guard !words.isEmpty, !destinations.isEmpty else { return standard }
        // Buckets keep the command tie-breakers intact. Matching a Help
        // title should never displace a direct match for a menu command.
        var buckets = [[CommandMatch]](repeating: [], count: Match.context.rawValue + 1)
        for row in standard {
            guard let command = row.command, let rank = match(command, title: row.title, menu: row.path) else { continue }
            buckets[rank.rawValue].append(row)
        }
        var extra = [[CommandMatch]](repeating: [], count: buckets.count)
        for item in destinations {
            let rank: Match
            if item.preferred.contains(phrase) || item.name == phrase { rank = .exact }
            else if item.name.hasPrefix(phrase) { rank = .leading }
            else if words.allSatisfy(item.name.contains) { rank = .title }
            else if words.allSatisfy(item.keywords.contains) { rank = .alias }
            else if words.allSatisfy(item.context.contains) { rank = .context }
            else { continue }
            if showUnavailable || item.available() { extra[rank.rawValue].append(CommandMatch(item)) }
        }
        for index in buckets.indices {
            buckets[index] += extra[index].sorted { a, b in
                let order = a.title.localizedStandardCompare(b.title)
                if order != .orderedSame { return order == .orderedAscending }
                if a.path == b.path { return a.id < b.id }
                return a.path.localizedStandardCompare(b.path) == .orderedAscending
            }
        }
        return buckets.flatMap { $0 }
    }

    func includes(_ command: EditorCommand, title: String, menu: String) -> Bool {
        match(command, title: title, menu: menu) != nil
    }
}

extension EditorCommand {
    @MainActor func menuShortcuts(in store: ShortcutStore) -> [ShortcutChord] {
        let bindings = store.availableShortcuts(for: self)
        if self == .exportSelection { return bindings + store.availableShortcuts(for: .copySelectionToFile) }
        return bindings
    }

    /// If the displayed shortcut comes from a legacy assignment, open
    /// that exact row so the editor can change or clear the key.
    @MainActor func shortcutTarget(in store: ShortcutStore) -> ShortcutTarget {
        if self == .exportSelection, store.availableShortcuts(for: self).isEmpty,
           !store.availableShortcuts(for: .copySelectionToFile).isEmpty {
            return ShortcutTarget(.copySelectionToFile)
        }
        return ShortcutTarget(self)
    }

    func matchesSearch(_ terms: [Substring], title: String, menu: String) -> Bool {
        CommandSearch(terms.joined(separator: " ")).includes(self, title: title, menu: menu)
    }

    /// Keep synonyms separate from the labels that appear on menus and
    /// in saved layouts. Search words here are already lower case.
    fileprivate var searchAliases: String {
        switch self {
        case .trim: "crop keep only selection remove outside"
        case .trimBeginning, .trimEnd: "crop start finish head tail"
        case .cut, .deleteSelection, .cutAllTracks, .deleteAllTracks: "remove erase selection ripple close gap"
        case .moveSelectionCloseGap: "ripple lift"
        case .moveSelectionLeaveSilence: "lift leave gap"
        case .mute: "silence zero replace selection"
        case .playPause: "start resume playback toggle"
        case .playSelection: "audition listen marked range"
        case .seekBackward, .seekForward: "jog scrub nudge cursor"
        case .previewCut, .previewCutAllTracks: "listen audition delete join splice"
        case .measureCut: "inspect splice join discontinuity"
        case .compareEdit: "audition before after difference join"
        case .readPosition: "cursor time playback"
        case .goToTime: "goto jump seek cursor position"
        case .setSelection: "set brackets highlight mark range"
        case .browseWaveformMarkers, .addCue, .editCue, .autoCue, .previousMarker, .nextMarker: "cue point bookmark"
        case .browseNamedRanges, .saveNamedRange: "region label bookmark"
        case .audioClipboards: "clipboard slots history buffers"
        case .mixClipboard: "paste overlay sound on sound"
        case .overwriteClipboard: "paste overwrite"
        case .crossfadeClipboard, .crossfadeAtCut, .blendMarker: "cross fade blend join splice"
        case .changeVolume: "amplify gain attenuation louder quieter level"
        case .normalize: "normalize normalise peak gain level"
        case .processorLoudness: "lufs normalize normalise loudness ebu r128"
        case .processorMatchVolume: "match rms gain levels"
        case .processorAutoGain: "agc leveler leveller"
        case .processorEqualizer: "graphic eq equaliser"
        case .processorParametric: "equalizer equaliser parametric"
        case .waveHighpass: "hpf high pass low cut rumble"
        case .waveLowpass: "lpf low pass high cut"
        case .waveOffset: "remove dc bias correction"
        case .waveInvert: "polarity phase flip"
        case .waveReverse: "backwards"
        case .processorChannelMixer, .processorMultichannel: "routing swap channels downmix"
        case .processorStereoCenter, .waveReduceVocals: "karaoke remove vocals centre center cancel"
        case .waveEcho: "delay repeat"
        case .processorTime: "time stretch duration tempo speed pitch preserve"
        case .processorPitch: "transpose shift semitones"
        case .processorResample: "convert change sample rate frequency hz"
        case .processorPopClick, .sampleEditor, .processorInterpolate: "remove click declick repair pop"
        case .processorSilenceReduction: "shorten truncate quiet pauses gaps"
        case .trimSilence: "trim leading trailing dead air"
        case .noiseReduction, .adaptiveDenoise: "denoise remove hiss background noise clean up"
        case .humRemoval: "mains buzz dehum"
        case .repairClipping: "declip clipped peaks"
        case .restoreGaps: "dropouts gaps restore"
        case .manageTakes: "comp comping assemble takes performances"
        case .recordSelection: "punch in out overdub"
        case .recordDictation: "voice insert overdub"
        case .shareProjectMix, .exportSound: "render bounce mixdown encode convert format"
        case .exportSelection, .copySelectionToFile: "render bounce mixdown copy selection to file save range"
        case .exportTracks: "render bounce mixdown stems individual tracks"
        case .saveProjectAs: "save editable layers arrangement"
        case .newSound: "new audio file waveform"
        case .newProject: "new multitrack timeline tracks template"
        case .openDocument: "load file sound recording project"
        case .importTimeline, .exportTimeline: "interchange sequence"
        case .fileInformation: "properties metadata encoding format"
        case .readLevels: "meters peaks dbfs"
        case .showEditStatus: "status summary diagnostics"
        case .showActivity: "tasks jobs progress errors background"
        case .browseUndoHistory: "recover restore revert history versions"
        case .effectsRack, .editEffectChain, .editPluginChain, .trackEffects: "process render effects stack rack plugins"
        case .applySelectionPlugins: "plugins audio unit au vst3"
        case .findAudio: "sound silence gaps detection threshold search pauses"
        case .projectSettings, .showSettings: "preferences options"
        case .showShortcuts: "keyboard key bindings hotkeys remap"
        case .commandMacros: "script automate sequence actions"
        case .mixAutomation: "volume envelope routing send bus mixer"
        case .timecodeReference, .readSMPTE: "time code video sync picture"
        case .floatEditorWindow: "always on top"
        case .splitAtPlayhead: "razor scissors split clip"
        case .browseClipsAndCues: "regions cues clip list"
        case .toggleSpectrogram: "spectral frequency display spectrum"
        case .readEditTarget: "affected channels tracks"
        case .toggleAnalysisPane: "show hide analysis panel results"
        case .analyseTranscript, .transcribeAudio: "speech recognition text captions subtitles"
        case .analyseLoudness: "lufs true peak ebu r128"
        case .analyseQuality: "scan detect clipping noise recording problems"
        case .reviewStagedEdits: "pending decisions proposed edits"
        case .revealDocument: "locate show finder folder"
        default: ""
        }
    }
}
