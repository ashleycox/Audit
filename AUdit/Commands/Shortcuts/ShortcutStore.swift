import AppKit
import Carbon.HIToolbox
import Observation

struct ShortcutPreset: Codable, Equatable, Identifiable {
    var version = 3
    var name: String
    var bindings: [String: [ShortcutChord]]
    var id: String { name }

    // Keep the original layout separate. An older, sparse preset may have
    // deliberately omitted any of these bindings, including held shortcuts.
    private static let originalBindings: [String: [ShortcutChord]] = {
        typealias C = ShortcutChord
        let map: [EditorCommand: [C]] = [
            .previousTrack: [C("up", .option)], .nextTrack: [C("down", .option)],
            .extendTrackUp: [C("up", [.option, .shift])], .extendTrackDown: [C("down", [.option, .shift])],
            .toggleFocusedTrack: [C("space", .option)], .trackSettings: [C("i", [.option, .command])],
            .splitAtPlayhead: [C("k", .command)],
            .allChannels: [C("b", [.control, .shift])], .toggleLeft: [C("l", [.control, .shift])],
            .toggleRight: [C("r", [.control, .shift])], .trimSilence: [C("backspace", .control)],
            .editCue: [C("q", [.control, .shift])], .crossfadeClipboard: [C("d", .control)],
            .recordSelection: [C("f9", .control)], .pauseRecording: [C("f7", .control)],
            .stopRecording: [C("f8", .control)], .switchControl: [C("f6", .option)], .nextSoundWindow: [C("f6", .control)],
            .openHelp: [C("f1")], .showControl: [C("f11")], .newSound: [C("n", .command), C("n", .control)], .newProject: [C("n", [.command, .shift])],
            .openDocument: [C("o", .command), C("o", .control)], .saveDocument: [C("s", .command), C("s", .control)],
            .saveAs: [C("s", [.command, .shift])], .closeDocument: [C("w", .command), C("f4", .control)],
            .showSettings: [C(",", .command)], .playPause: [C("space")], .play: [C("k")], .pause: [C("f7")], .stop: [C("f8")],
            .runCommand: [C("p", [.command, .shift])], .showEditStatus: [C("i", [.control, .shift])],
            .rewind: [C("j"), C("f5")], .fastForward: [C("l"), C("f6")],
            .playSlowBackward: [C("j", heldKey: "k")], .playSlowForward: [C("l", heldKey: "k")],
            .seekBackward: [C("left")], .seekForward: [C("right")], .markStart: [C("["), C("i")], .markFinish: [C("]"), C("o")],
            .jumpToStart: [C("home")], .jumpToFinish: [C("end")],
            .jumpToBeginning: [C("home", .command), C("home", .control)], .jumpToEnd: [C("end", .command), C("end", .control)],
            .playOne: [C("f2"), C("space", .control)], .playTwo: [C("f3"), C("space", .shift)],
            .playThree: [C("f4")], .playFromPointer: [C("h")], .playSelection: [C("[", .control)], .previewStart: [C("i", [.shift, .option])],
            .previewFinish: [C("o", [.shift, .option])], .playFromFinish: [C("]", .control)],
            .previewCut: [C("p", .option)], .playBeforePlayhead: [C("[", .option)], .playAfterPlayhead: [C("]", .option)],
            .selectAll: [C("a", .command), C("a", .control)], .cut: [C("x", .command), C("x", .control)],
            .copy: [C("c", .command), C("c", .control)], .paste: [C("v", .command), C("v", .control)],
            .deleteSelection: [C("backspace"), C("delete")], .cutAllTracks: [C("x", [.command, .option])],
            .deleteAllTracks: [C("delete", .option)], .trim: [C("t", .control)],
            .undo: [C("z", .command), C("z", .control)], .redo: [C("z", [.command, .shift]), C("y", .control)],
            .zoomIn: [C("up"), C("up", .shift)], .zoomOut: [C("down"), C("down", .shift)], .zoomAll: [C("a", .shift)],
            .pasteFileStart: [C("b", .control)], .pasteFileEnd: [C("e", .control)], .pasteFinish: [C("f", .control)],
            .pasteNew: [C("p", .control)], .mixClipboard: [C("m", .control), C("insert", [.control, .shift])], .overwriteClipboard: [C("k", .control)],
            .replaceClipboard: [C("r", .control)], .goToTime: [C("g", .control)], .setSelection: [C("e", .shift)],
            .selectView: [C("w", .control)], .previousSelection: [C("\\", .shift)],
            .storeSelection: [C("m", .shift)], .recallSelection: [C("r", .shift)],
            .pageBackward: [C("pageup")], .pageForward: [C("pagedown")],
            .nudgeStartEarlier: [C("[", .shift), C("left", .shift)], .nudgeStartLater: [C("[", [.shift, .option]), C("right", .shift)],
            .nudgeFinishEarlier: [C("]", .shift), C("left", [.control, .shift])],
            .nudgeFinishLater: [C("]", [.shift, .option]), C("right", [.control, .shift])],
            .startToBeginning: [C("home", .shift)], .startToFinish: [C("end", .shift)],
            .finishToStart: [C("home", [.control, .shift])], .finishToEnd: [C("end", [.control, .shift])],
            .cueAtStart: [C("q")], .cueAtFinish: [C("q", .shift)], .nextCueRange: [C("h", .control)],
            .startToNextCue: [C("j", .control)], .startToPreviousCue: [C("j", [.control, .shift])],
            .finishToNextCue: [C("j", .option)], .finishToPreviousCue: [C("j", [.shift, .option])],
            .zoomTenToOne: [C("0", .shift)], .zoomOneToOne: [C("1", .shift)],
            .zoomOneSecond: [C("2", .shift)], .zoomTenSeconds: [C("3", .shift)], .zoomOneMinute: [C("4", .shift)],
            .zoomOneHour: [C("5", .shift)], .previousZoom: [C("p", .shift)], .specifyZoom: [C("y", .shift)],
            .userZoom: [C("u", .shift)], .verticalZoomIn: [C("up", .control)], .verticalZoomOut: [C("down", .control)],
            .verticalZoomAll: [C("v", .shift)], .speedSlower: [C("j", .shift)],
            .speedNormal: [C("k", .shift)], .speedFaster: [C("l", .shift)],
            .zoomSelection: [C("s", .shift)], .record: [C("f9")], .addCue: [C("q", .control), C("m")]
        ]
        var bindings = Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, $0.value) })
        for native in NativeMenuShortcut.allCases { bindings[native.target.id] = [native.factoryChord] }
        return bindings
    }()

    // Define new factory shortcuts here so existing layouts can inherit them
    // too. Plain keys belong to the review sheet. For example, J still
    // rewinds in the editor. Applying the edits remains an explicit action.
    static let additions: [ShortcutTarget: [ShortcutChord]] = {
        let staging: [EditorCommand: String] = [
            .stageMarkedCut: "x", .stageMarkedGain: "g", .reviewStagedEdits: "b",
            .stageNamedCuts: "d", .stageNamedGain: "f"
        ]
        var keys = Dictionary(uniqueKeysWithValues: staging.map {
            (ShortcutTarget($0.key), [ShortcutChord($0.value, .shift)])
        })
        for action in EditingSheetShortcuts.actions {
            if let key = action.key { keys[action.target] = [ShortcutChord(key)] }
        }
        keys[ShortcutTarget(.cycleWaveformMark)] = [ShortcutChord("m", .option)]
        keys[ShortcutTarget(.returnToDocument)] = [ShortcutChord("f8", .option)]
        keys[ShortcutTarget(.nextEditorArea)] = [ShortcutChord("f7", .option)]
        keys[ShortcutTarget(.previousEditorArea)] = [ShortcutChord("f7", [.option, .shift])]
        keys[ShortcutTarget(.returnToEditorControl)] = [ShortcutChord("f6", [.option, .shift])]
        keys[ShortcutTarget(.restoreVisibleControls)] = [ShortcutChord("0", [.command, .option, .shift])]
        keys[ShortcutTarget(.toggleInspector)] = [ShortcutChord("i", [.command, .shift])]
        keys[ShortcutTarget(.toggleMixer)] = [ShortcutChord("m", [.command, .shift])]
        keys[ShortcutTarget(.projectSettings)] = [ShortcutChord(",", [.command, .option])]
        keys[ShortcutTarget(.sampleEditor)] = [ShortcutChord("p", [.command, .option])]
        keys[ShortcutTarget(.effectsRack)] = [ShortcutChord("e", [.command, .option])]
        keys[ShortcutTarget(.quickRecord)] = [ShortcutChord("r", [.command, .shift])]
        keys[ShortcutTarget(.changeVolume)] = [ShortcutChord("g", [.command, .option])]
        keys[ShortcutTarget(.exportSound)] = [ShortcutChord("e", [.command, .shift])]
        keys[ShortcutTarget(.recordTake)] = [ShortcutChord("f9", .shift)]
        keys[ShortcutTarget(.manageTakes)] = [ShortcutChord("t", [.command, .shift])]
        keys[ShortcutTarget(.audioClipboards)] = [ShortcutChord("v", [.command, .shift])]
        let review = [
            "previous": "p", "next": "n", "accept": "a", "skip": "b", "include": "i",
            "joins": "j", "scope": "s", "cycle": "c", "original": "o", "proposed": "e",
            "removed": "r", "programme": "g", "stop": "t", "reset": "0",
            "startEarlier": "1", "startLater": "2", "endEarlier": "3", "endLater": "4",
            "rollEarlier": "5", "rollLater": "6", "reopen": "u"
        ]
        for (control, key) in review {
            let target = ShortcutTarget(kind: "control", context: StagedEditsView.scope,
                                        name: "stagedEdits." + control, action: "Activate")
            keys[target] = [ShortcutChord(key)]
        }
        return keys
    }()

    static let factory = Self(name: "Default", bindings: {
        var result = originalBindings
        for (target, chords) in additions { result[target.id, default: []] += chords }
        return result
    }())

    /// Version 1 predates the editable AppKit defaults. An explicit empty array represents a removal.
    @MainActor func updatingLegacyBindings(_ migration: PresetNameMigration) -> Self {
        var preset = self
        if preset.version == 1 {
            preset.version = 2
            preset.name = migration.resolved(name, in: PresetNameMigration.shortcuts)
            preset.bindings = [:]
            for (id, chords) in bindings {
                for migratedID in ShortcutTarget.migratingPresetItems(id, migration: migration) {
                    var existing = preset.bindings[migratedID] ?? []
                    existing += chords.filter { !existing.contains($0) }
                    preset.bindings[migratedID] = existing
                }
            }
        }
        if preset.version == 2 { preset.version = 3 }
        for native in NativeMenuShortcut.allCases where preset.bindings[native.target.id] == nil {
            preset.bindings[native.target.id] = [native.factoryChord]
        }
        // The former segmented transport identified Play or Pause by its current symbol.
        for scope in ["Waveform", "Control"] {
            let paused = ShortcutTarget(kind: "control", context: scope, name: "pause.fill", action: "Activate")
            let play = ShortcutTarget(kind: "control", context: scope, name: "play.fill", action: "Activate")
            if let old = preset.bindings.removeValue(forKey: paused.id) {
                let existing = preset.bindings[play.id] ?? []
                preset.bindings[play.id] = existing + old.filter { !existing.contains($0) }
            }
        }
        // Preserve bindings from the project transport when labels or symbols change.
        for (name, title) in [("playpause.fill", EditorCommand.playPause.title), ("stop.fill", EditorCommand.stop.title),
                              ("[", EditorCommand.markStart.title), ("]", EditorCommand.markFinish.title),
                              ("record.circle", "Record Armed Tracks"), ("stop.circle.fill", "Record Armed Tracks"),
                              ("Finish Recording", "Record Armed Tracks")] {
            let former = ShortcutTarget(kind: "control", context: "Multitrack", name: name, action: "Activate")
            let current = ShortcutTarget(kind: "control", context: "Multitrack", name: title, action: "Activate")
            if let previous = preset.bindings.removeValue(forKey: former.id) {
                let existing = preset.bindings[current.id] ?? []
                preset.bindings[current.id] = existing + previous.filter { !existing.contains($0) }
            }
        }
        // Undo History initially registered AppKit's fallback names for its focus controls.
        for (oldName, name) in [("Outline", "history.edits"), ("Edits", "history.edits"), ("Search Edits", "history.search")] {
            let old = ShortcutTarget(kind: "control", context: "Undo History", name: oldName, action: "Focus")
            let current = ShortcutTarget(kind: "control", context: "Undo History", name: name, action: "Focus")
            if let previous = preset.bindings.removeValue(forKey: old.id) {
                let existing = preset.bindings[current.id] ?? []
                preset.bindings[current.id] = existing + previous.filter { !existing.contains($0) }
            }
        }
        // Frequency is read directly as text. Free any chord assigned to the former button.
        preset.bindings.removeValue(forKey: SpeedMeasurementShortcuts.retiredReadTarget.id)
        // A binding for the removed example sound would otherwise make
        // the entire layout fail validation on launch or import.
        preset.bindings.removeValue(forKey: EditorCommand.retiredPracticeID)
        preset.inheritNewShortcuts()
        return preset
    }

    /// Resolve conflicts after converting old identifiers. Only a missing
    /// entry inherits keys. A different key or even an empty array records
    /// the user's choice and must survive both import and relaunch.
    @MainActor private mutating func inheritNewShortcuts() {
        let missing = Self.additions.filter { bindings[$0.key.id] == nil }
        guard !missing.isEmpty else { return }

        // Scope matters. A key already used by an editor can still be free
        // in a sheet. Use the same overlap rule as manual assignment.
        var owners: [ShortcutChord: [ShortcutTarget]] = [:]
        for (id, chords) in bindings {
            guard let target = ShortcutTarget(id: id) else { continue }
            for chord in chords { owners[chord, default: []].append(target) }
        }
        for (target, chords) in missing {
            let available = chords.filter { chord in
                !ShortcutStore.isReserved(chord, for: target)
                    && !(owners[chord]?.contains(where: { $0.overlaps(target) }) ?? false)
            }
            if !available.isEmpty { bindings[target.id] = available }
        }
    }
}

extension Notification.Name {
    static let editorShortcutsChanged = Self("AUditEditorShortcutsChanged")
}

struct ShortcutIssue: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor @Observable
final class ShortcutStore {
    static let shared = ShortcutStore()
    private(set) var presets: [ShortcutPreset]
    private(set) var activeName: String
    // Build reverse lookup tables for dispatch from the active preset. Controls can observe the
    // preset while dispatch uses these derived caches.
    @ObservationIgnored private var commandsByChord: [ShortcutChord: [ShortcutTarget]] = [:]
    @ObservationIgnored private var heldKeys: Set<String> = []
    @ObservationIgnored private var contextMenuIDs: [String: String] = [:]
    private let presetNames: PresetNameMigration
    let defaults: UserDefaults
    nonisolated static let maximumPresetBytes = 32 * 1024 * 1024
    private static let storageKey = "shortcutLibrary.v1"
    var warnAboutVoiceOverShortcuts: Bool {
        didSet { WarningPreference.voiceOverShortcut.setEnabled(warnAboutVoiceOverShortcuts, in: defaults) }
    }

    private struct Library: Codable {
        var selected: String
        var presets: [ShortcutPreset]
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        warnAboutVoiceOverShortcuts = WarningPreference.voiceOverShortcut.enabled(in: defaults)
        let saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Library.self, from: $0) }
        let savedPresets = saved?.presets ?? []
        var migration = PresetNameMigration(defaults: defaults)
        EffectPresetStore.migratePresetNames(in: defaults, migration: &migration)
        migration.reserveNames(savedPresets.filter { $0.version == 1 }.map(\.name),
                               among: savedPresets.map(\.name), in: PresetNameMigration.shortcuts)
        migration.save(in: defaults)
        presetNames = migration
        var available = [ShortcutPreset.factory]
        var selected = ShortcutPreset.factory
        for stored in savedPresets {
            let preset = stored.updatingLegacyBindings(migration)
            guard preset.name.caseInsensitiveCompare(ShortcutPreset.factory.name) != .orderedSame,
                  (try? Self.validate(preset, checkSystem: false)) != nil else { continue }
            available.append(preset)
            if stored.name == saved?.selected { selected = preset }
        }
        presets = available
        activeName = selected.name
        index(selected)
        // Rewrite migrated storage only when every saved preset survived validation. An
        // invalid entry must not cause the rest of the saved library to be overwritten
        // during startup.
        if let saved, saved.presets.count == available.count - 1,
           saved.selected != activeName || saved.presets != Array(available.dropFirst()) { persist() }
    }

    var active: ShortcutPreset { presets.first { $0.name == activeName } ?? .factory }

    func shortcuts(for command: EditorCommand) -> [ShortcutChord] {
        active.bindings[command.rawValue] ?? []
    }

    func availableShortcuts(for command: EditorCommand) -> [ShortcutChord] {
        availableShortcuts(for: ShortcutTarget(command))
    }

    func availableShortcuts(for target: ShortcutTarget) -> [ShortcutChord] {
        shortcuts(for: target).filter { !Self.isReserved($0, for: target) }
    }

    func command(for chord: ShortcutChord) -> EditorCommand? {
        targets(for: chord).compactMap { EditorCommand(rawValue: $0.id) }.first
    }

    func isHeldKey(_ chord: ShortcutChord) -> Bool {
        chord.modifiers.isEmpty && heldKeys.contains(chord.key) && !Self.isReserved(chord)
    }

    func heldCommand(for chord: ShortcutChord, event: NSEvent, heldKey: String) -> EditorCommand? {
        let combination = ShortcutChord(chord.key, chord.modifiers, heldKey: heldKey)
        if !Self.isReserved(combination), let command = command(for: combination) { return command }
        guard let glyph = ShortcutChord.producedGlyph(in: event) else { return nil }
        let symbol = ShortcutChord(glyph.key, heldKey: heldKey)
        return Self.isReserved(symbol) ? nil : command(for: symbol)
    }

    func command(for event: NSEvent) -> EditorCommand? {
        guard let primary = ShortcutChord(event: event), !Self.isReserved(primary) else { return nil }
        return matchingTargets(for: primary, event: event).compactMap { EditorCommand(rawValue: $0.id) }.first
    }

    func matchingTargets(for primary: ShortcutChord, event: NSEvent) -> [ShortcutTarget] {
        // Give a literal chord assignment priority. A symbol produced by the keyboard layout
        // is a fallback only when there is no exact assignment.
        let exact = targets(for: primary)
        guard exact.isEmpty, let glyph = ShortcutChord.producedGlyph(in: event),
              !Self.isReserved(glyph) else { return exact }
        return targets(for: glyph)
    }

    func select(_ name: String) {
        guard presets.contains(where: { $0.name == name }) else { return }
        activeName = name
        persist()
    }

    /// Use the same validation during entry and at commit. Presets may
    /// have changed in another window while the sheet was open.
    func duplicateNameProblem(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Enter a preset name." }
        if name.count > 80 { return "Use up to 80 characters." }
        if name.rangeOfCharacter(from: .controlCharacters) != nil { return "Use a single line for the name." }
        if presets.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return "A preset already has this name. Choose another name."
        }
        return nil
    }

    func duplicate(name raw: String) throws {
        if let problem = duplicateNameProblem(raw) { throw ShortcutIssue(message: problem) }
        var copy = active
        copy.name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        install(copy)
    }

    func targets(for chord: ShortcutChord) -> [ShortcutTarget] { commandsByChord[chord] ?? [] }

    /// Earlier presets stored contextual items as menu-bar items. The UI identifies them when their menu opens.
    func recognizeContextMenus(_ targets: Set<ShortcutTarget>) {
        var added = false
        for target in targets {
            guard let previous = target.previousMenuID, contextMenuIDs[previous] == nil else { continue }
            contextMenuIDs[previous] = target.id
            added = true
        }
        guard added else { return }
        let migrated = presets.map(migratingContextMenus)
        if migrated != presets { presets = migrated; persist() }
    }

    private func migratingContextMenus(_ original: ShortcutPreset) -> ShortcutPreset {
        var preset = original
        for (previous, chords) in original.bindings {
            guard let id = contextMenuIDs[previous] else { continue }
            preset.bindings.removeValue(forKey: previous)
            let current = preset.bindings[id] ?? []
            preset.bindings[id] = current + chords.filter { !current.contains($0) }
        }
        return preset
    }

    func shortcuts(for target: ShortcutTarget) -> [ShortcutChord] { active.bindings[target.id] ?? [] }

    func conflicts(_ chord: ShortcutChord, with target: ShortcutTarget) -> [ShortcutTarget] {
        targets(for: chord).filter { $0 != target && $0.overlaps(target) }
    }

    func assign(_ chord: ShortcutChord, to command: EditorCommand, replacingConflict: Bool = false, voiceOverApproval: VoiceOverShortcutApproval? = nil) throws {
        try assign(chord, to: ShortcutTarget(command), replacingConflict: replacingConflict, voiceOverApproval: voiceOverApproval)
    }

    func assign(_ chord: ShortcutChord, to target: ShortcutTarget, replacing original: ShortcutChord? = nil,
                replacingConflict: Bool = false, voiceOverApproval: VoiceOverShortcutApproval? = nil) throws {
        guard ShortcutTarget(id: target.id) != nil else { throw ShortcutIssue(message: "This control has no portable identifier.") }
        guard chord.isValid else { throw ShortcutIssue(message: "Choose a key and optional modifiers. Use a different key for the held key.") }
        guard chord.heldKey == nil || target.acceptsHeldShortcut else { throw ShortcutIssue(message: "Held keys are available for slow playback commands.") }
        var bindings = shortcuts(for: target)
        if let original {
            guard let index = bindings.firstIndex(of: original) else {
                throw ShortcutIssue(message: "The shortcut you chose to edit is no longer assigned to this command.")
            }
            if original == chord { return }
            guard !bindings.contains(chord) else {
                throw ShortcutIssue(message: "\(chord.label) is already assigned to this command.")
            }
            bindings[index] = chord
        } else {
            guard !bindings.contains(chord) else { return }
            bindings.append(chord)
        }
        if Self.isReserved(chord, for: target) { throw ShortcutIssue(message: "\(chord.label) is reserved by macOS.") }
        let collisions = conflicts(chord, with: target)
        if !replacingConflict, let other = collisions.first {
            throw ShortcutIssue(message: "\(chord.label) is assigned to \(other.title).")
        }
        // Finish validation and voice-assistance confirmation before installing anything.
        // Replacing conflicts and writing the new binding happen in one preset update.
        try checkVoiceOverApproval(for: [chord], approval: voiceOverApproval)
        var preset = editable()
        for other in collisions { preset.bindings[other.id]?.removeAll { $0 == chord } }
        preset.bindings[target.id] = bindings
        install(preset)
    }

    func remove(_ chord: ShortcutChord, from command: EditorCommand) {
        remove(chord, from: ShortcutTarget(command))
    }

    func remove(_ chord: ShortcutChord, from target: ShortcutTarget) {
        var preset = editable()
        preset.bindings[target.id]?.removeAll { $0 == chord }
        install(preset)
    }

    func imported(_ data: Data) throws -> ShortcutPreset {
        guard data.count <= Self.maximumPresetBytes else { throw ShortcutIssue(message: "This preset exceeds the size limit.") }
        var preset = migratingContextMenus(try JSONDecoder().decode(ShortcutPreset.self, from: data).updatingLegacyBindings(presetNames))
        try Self.validate(preset, checkSystem: true)
        if preset.name.caseInsensitiveCompare(ShortcutPreset.factory.name) == .orderedSame {
            preset.name = ShortcutPreset.factory.name + " (Imported)"
        }
        return preset
    }

    func applyImported(_ imported: ShortcutPreset, voiceOverApproval: VoiceOverShortcutApproval? = nil) throws {
        let preset = migratingContextMenus(imported.updatingLegacyBindings(presetNames))
        try Self.validate(preset, checkSystem: true)
        guard preset.name.caseInsensitiveCompare(ShortcutPreset.factory.name) != .orderedSame else {
            throw ShortcutIssue(message: "Choose a new name for the imported preset.")
        }
        // Validate again at import confirmation because reserved shortcuts and the current
        // library can change while the dialog is open.
        try checkVoiceOverApproval(for: preset.bindings.values.joined(), approval: voiceOverApproval)
        install(preset)
    }

    private func checkVoiceOverApproval(for chords: some Sequence<ShortcutChord>, approval: VoiceOverShortcutApproval?) throws {
        guard warnAboutVoiceOverShortcuts else { return }
        let overlaps = Set(chords.filter { $0.modifiers.contains([.control, .option]) })
        guard !overlaps.isEmpty else { return }
        guard let approval else { throw VoiceOverShortcutWarning(chords: overlaps) }
        if approval == .dontAskAgain { warnAboutVoiceOverShortcuts = false }
    }

    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(active)
    }

    // Keep the factory preset reusable. Editing it starts from an editable copy.
    private func editable() -> ShortcutPreset {
        var preset = active
        if activeName == ShortcutPreset.factory.name {
            var name = "Custom"
            var suffix = 1
            while presets.contains(where: { $0.name == name }) { suffix += 1; name = "Custom \(suffix)" }
            preset.name = name
        }
        return preset
    }

    private func install(_ preset: ShortcutPreset) {
        if let i = presets.firstIndex(where: { $0.name == preset.name }) { presets[i] = preset }
        else { presets.append(preset) }
        activeName = preset.name
        persist()
    }

    private func index(_ preset: ShortcutPreset) {
        var result: [ShortcutChord: [ShortcutTarget]] = [:]
        for (key, bindings) in preset.bindings {
            guard let target = ShortcutTarget(id: key) else { continue }
            // A stored control ID is stable across label changes. Use its
            // current caption in Shortcut Help and in conflict messages.
            let displayTarget: ShortcutTarget
            if target.applies(toScope: StagedEditsView.scope),
               let index = StagedEditsView.shortcutTargets.firstIndex(of: target) {
                displayTarget = StagedEditsView.shortcutTargets[index]
            } else if let index = EditingSheetShortcuts.targets.firstIndex(of: target) {
                displayTarget = EditingSheetShortcuts.targets[index]
            } else {
                displayTarget = target
            }
            for chord in bindings { result[chord, default: []].append(displayTarget) }
        }
        commandsByChord = result
        heldKeys = Set(result.keys.compactMap(\.heldKey))
    }

    private func persist() {
        index(active)
        let library = Library(selected: activeName, presets: presets.filter { $0.name != ShortcutPreset.factory.name })
        if let data = try? JSONEncoder().encode(library) { defaults.set(data, forKey: Self.storageKey) }
        NotificationCenter.default.post(name: .editorShortcutsChanged, object: self)
    }

    private static func validate(_ preset: ShortcutPreset, checkSystem: Bool) throws {
        guard preset.version == 3, !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, preset.name.count <= 80 else {
            throw ShortcutIssue(message: "The preset name or format version is invalid.")
        }
        var assigned: [ShortcutChord: [ShortcutTarget]] = [:]
        for (id, shortcuts) in preset.bindings {
            guard let command = ShortcutTarget(id: id) else { throw ShortcutIssue(message: "Unknown command “\(id)”.") }
            for chord in shortcuts {
                guard chord.isValid, chord.heldKey == nil || command.acceptsHeldShortcut else { throw ShortcutIssue(message: "Invalid shortcut in \(command.title).") }
                if let previous = assigned[chord]?.first(where: { $0.overlaps(command) }) {
                    throw ShortcutIssue(message: "\(chord.label) is assigned to both \(previous.title) and \(command.title).")
                }
                let factoryAssignment = ShortcutPreset.factory.bindings[id]?.contains(chord) == true
                if isProtected(chord, for: command) || (checkSystem && isReserved(chord, for: command) && !factoryAssignment) {
                    throw ShortcutIssue(message: "\(chord.label) is reserved by the system.")
                }
                assigned[chord, default: []].append(command)
            }
        }
    }

    private static func isProtected(_ chord: ShortcutChord, for target: ShortcutTarget?) -> Bool {
        if let owner = NativeMenuShortcut.protectedOwners[chord.trigger] { return owner != target }
        return chord.trigger == ShortcutChord("p", .command)
    }

    static func isReserved(_ chord: ShortcutChord, for target: ShortcutTarget? = nil) -> Bool {
        // macOS includes its native Minimise key in the symbolic list. AppKit remains responsible
        // for all four original equivalents and the event router always yields those keys to it.
        if let owner = NativeMenuShortcut.protectedOwners[chord] { return owner != target }
        return isProtected(chord, for: target) || currentReservations().contains(chord.trigger)
            || chord.heldKey.map { currentReservations().contains(ShortcutChord($0)) } == true
    }

    // System reservations can change with settings and input sources. Cache them between
    // events and discard the set when relevant notifications arrive.
    private static var reservedCache: Set<ShortcutChord>?
    private static let reservationObservers = [
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { invalidateReservations() }
        },
        NotificationCenter.default.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { invalidateReservations() }
        }
    ]

    private static func invalidateReservations() {
        reservedCache = nil
        NotificationCenter.default.post(name: .editorShortcutsChanged, object: nil)
    }

    private static func currentReservations() -> Set<ShortcutChord> {
        _ = reservationObservers
        if let reservedCache { return reservedCache }
        var reservations: Set<ShortcutChord> = []
        defer { reservedCache = reservations }
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr, let rows = raw?.takeRetainedValue() as? [[String: Any]] else { return reservations }
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return reservations }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return reservations }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        for row in rows {
            guard row["kHISymbolicHotKeyEnabled"] as? Bool == true,
                  let code = row["kHISymbolicHotKeyCode"] as? UInt16,
                  let flags = row["kHISymbolicHotKeyModifiers"] as? Int,
                  flags & ~(cmdKey | shiftKey | optionKey | controlKey) == 0 else { continue }
            // A symbolic shortcut requiring Fn/Globe is distinct from the bare chord.
            var modifiers = ShortcutModifiers()
            if flags & cmdKey != 0 { modifiers.insert(.command) }
            if flags & shiftKey != 0 { modifiers.insert(.shift) }
            if flags & optionKey != 0 { modifiers.insert(.option) }
            if flags & controlKey != 0 { modifiers.insert(.control) }
            if let special = ShortcutChord.specialKeys.first(where: { $0.code == code }) {
                reservations.insert(ShortcutChord(special.name, modifiers))
                continue
            }
            var dead: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
            if status == noErr && length > 0 {
                reservations.insert(ShortcutChord(String(decoding: chars.prefix(length), as: UTF16.self), modifiers))
            }
        }
        return reservations
    }
}
