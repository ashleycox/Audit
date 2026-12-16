import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct ShortcutStoreTests {
    private func store() throws -> ShortcutStore {
        let domain = try #require(UserDefaults(suiteName: UUID().uuidString))
        return ShortcutStore(defaults: domain)
    }

    @Test func removingTheExampleSoundKeepsOtherShortcutsOnLaunchAndImport() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Use the identifiers written by the earlier app. One obsolete
        // assignment must not send the user back to the factory layout.
        let layout = """
            {"version":3,"name":"Editing","bindings":{
              "shortcutPractice":[{"key":"u","modifiers":0}],
              "shortcutHelp":[{"key":"z","modifiers":0}]
            }}
            """
        let library = """
            {"selected":"Editing","presets":[\(layout)]}
            """
        defaults.set(Data(library.utf8), forKey: "shortcutLibrary.v1")
        let store = ShortcutStore(defaults: defaults)
        #expect(store.activeName == "Editing")
        #expect(store.active.bindings["shortcutPractice"] == nil)
        #expect(store.command(for: .init("z")) == .shortcutHelp)
        let imported = try store.imported(Data(layout.utf8))
        #expect(imported == store.active)
    }

    @Test func factoryTransportAndBothDeleteKeys() throws {
        let store = try store()
        for (key, command) in [("space", EditorCommand.playPause), ("j", .rewind), ("f5", .rewind),
                               ("l", .fastForward), ("f6", .fastForward), ("[", .markStart),
                               ("]", .markFinish), ("i", .markStart), ("o", .markFinish),
                               ("up", .zoomIn), ("down", .zoomOut), ("backspace", .deleteSelection), ("delete", .deleteSelection)] {
            #expect(store.command(for: ShortcutChord(key)) == command)
        }
        // Unique trigger assignment preserves deterministic lookup when a command has multiple defaults.
        // Check the full set of factory assignments as well as individual commands.
        let assignments = EditorCommand.allCases.flatMap(store.shortcuts(for:))
        #expect(assignments.count == Set(assignments).count)
        for (chord, command) in [(ShortcutChord("j", heldKey: "k"), EditorCommand.playSlowBackward),
                                 (.init("l", heldKey: "k"), .playSlowForward), (.init("p", .option), .previewCut),
                                 (.init("[", .option), .playBeforePlayhead), (.init("]", .option), .playAfterPlayhead)] {
            #expect(store.command(for: chord) == command)
        }
    }

    @Test func reassignRequiresExplicitChoiceAndLeavesFactoryIntact() throws {
        let store = try store()
        #expect(throws: ShortcutIssue.self) { try store.assign(.init("j"), to: .markStart) }
        #expect(store.activeName == "Default")
        try store.assign(.init("j"), to: .markStart, replacingConflict: true)
        #expect(store.command(for: ShortcutChord("j")) == .markStart)
        #expect(store.activeName != "Default")
        store.select("Default")
        #expect(store.command(for: ShortcutChord("j")) == .rewind)
    }

    @Test func aUserPresetPreviouslyNamedDefaultKeepsItsBindingsAndSelection() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let library = """
            {"selected":"Default","presets":[
              {"version":1,"name":"Default","bindings":{"generateTone":[{"key":"u","modifiers":0}]}},
              {"version":1,"name":"Default (Custom)","bindings":{}}
            ]}
            """
        defaults.set(Data(library.utf8), forKey: "shortcutLibrary.v1")
        let path = ["AUdit Settings", "Context Menu"]
        let kind = ShortcutTarget.contextMenuKind(rootPath: path)
        let picker = ShortcutTarget(kind: kind, context: path.joined(separator: " › "), name: "Default", action: "Choose")
        let renamedPicker = ShortcutTarget.presetChoice("Default (Custom) 2", in: PresetNameMigration.shortcuts)
        for _ in 0..<2 {
            let store = ShortcutStore(defaults: defaults)
            #expect(store.activeName == "Default (Custom) 2")
            #expect(store.command(for: .init("u")) == .generateTone)
            let earlier = ShortcutPreset(version: 1, name: "Earlier", bindings: [picker.id: [.init("i")]])
            #expect(try store.imported(JSONEncoder().encode(earlier)).bindings[renamedPicker.id] == [.init("i")])
            store.select("Default")
            #expect(store.active == .factory)
            store.select("Default (Custom) 2")
        }
    }

    @Test func olderEffectPresetKeysKeepResetAndTheNamedDefaultSeparate() throws {
        let reset = ShortcutTarget(kind: "control", context: "Change Volume", name: "MenuButton › Default", action: "Choose")
        // The original menu identifier as stored in a version 1 export.
        let named = "control/Q2hhbmdlIFZvbHVtZQ==/TWVudUJ1dHRvbiDigLogR29sZFdhdmUgRGVmYXVsdA==/Q2hvb3Nl"
        var old = ShortcutPreset(version: 1, name: "Effects", bindings: [reset.id: [.init("u")], named: [.init("i")]])
        let store = try store()
        old = try store.imported(JSONEncoder().encode(old))
        try store.applyImported(old)
        let currentReset = ShortcutTarget(kind: "control", context: "Change Volume", name: "MenuButton › Reset Parameters", action: "Choose")
        #expect(store.shortcuts(for: currentReset) == [.init("u")])
        #expect(store.shortcuts(for: reset) == [.init("i")])
    }

    @Test func deleteBindingsCanBeEditedIndividuallyAndReloaded() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let target = ShortcutTarget(.deleteSelection)
        let backspace = ShortcutChord("backspace"), forward = ShortcutChord("delete")
        let d = ShortcutChord("d"), g = ShortcutChord("g")
        try store.assign(d, to: target)
        #expect(store.shortcuts(for: target).map(\.displayLabel) == ["Backspace", "Forward Delete", "D"])

        try store.assign(g, to: target, replacing: forward)
        #expect(store.shortcuts(for: target) == [backspace, g, d])
        #expect(store.command(for: forward) == nil)
        store.remove(backspace, from: target)

        let reopened = ShortcutStore(defaults: defaults)
        #expect(reopened.shortcuts(for: target) == [g, d])
        #expect(reopened.command(for: backspace) == nil)
        #expect(reopened.command(for: g) == .deleteSelection)
        #expect(reopened.command(for: d) == .deleteSelection)
        #expect(try reopened.imported(reopened.exportData()).bindings[target.id] == [g, d])
    }

    @Test func earlierCustomPresetsKeepTheirSingleKeyBindings() throws {
        let store = try store()
        let prior = Data("""
            {"version":2,"name":"Earlier editing keys","bindings":{
                "deleteSelection":[{"key":"i","modifiers":0}],
                "previewCut":[],"play":[{"key":"k","modifiers":0}]
            }}
            """.utf8)
        try store.applyImported(store.imported(prior))
        #expect(store.command(for: .init("i")) == .deleteSelection)
        #expect(store.command(for: .init("k")) == .play)
        #expect(!store.isHeldKey(.init("k")))
        #expect(store.shortcuts(for: .previewCut).isEmpty)
    }

    @Test func heldShortcutsRoundTripWithoutChangingTheirSingleKeyBindings() throws {
        let store = try store()
        let slow = ShortcutTarget(.playSlowForward)
        // Use keys that already have independent single-key meanings. Exporting and re-importing the held
        // chord must preserve those separate assignments and omit a native menu equivalent for the two-key
        // gesture.
        let binding = ShortcutChord("l", .shift, heldKey: "i")
        try store.assign(binding, to: slow, replacing: .init("l", heldKey: "k"))
        let preset = try store.imported(store.exportData())
        #expect(preset.bindings[slow.id] == [binding])
        #expect(binding.spokenLabel == "Hold I and press Shift L")
        #expect(binding.menuKey.isEmpty)
        #expect(store.command(for: .init("l", .shift)) == .speedFaster)
        #expect(store.command(for: .init("i")) == .markStart)
    }

    @Test func rejectedReplacementPreservesEveryBindingAndTheActivePreset() throws {
        let store = try store()
        let target = ShortcutTarget(.deleteSelection)
        let original = ShortcutChord("backspace"), duplicate = ShortcutChord("delete")
        let overlap = ShortcutChord("j")
        #expect(throws: ShortcutIssue.self) { try store.assign(duplicate, to: target, replacing: original) }
        #expect(throws: ShortcutIssue.self) { try store.assign(overlap, to: target, replacing: original) }
        #expect(throws: ShortcutIssue.self) { try store.assign(.init("q", .command), to: target, replacing: original) }
        #expect(store.active == .factory)
        try store.assign(overlap, to: target, replacing: original, replacingConflict: true)
        #expect(store.shortcuts(for: target) == [overlap, duplicate])
        #expect(store.shortcuts(for: .rewind) == [.init("f5")])
    }

    @Test func rejectsInvalidImportWithoutChangingActivePreset() throws {
        let store = try store()
        try store.duplicate(name: "Editing")
        let prior = store.active
        var invalid = prior
        invalid.bindings[EditorCommand.stop.rawValue] = [.init("j")]
        #expect(throws: ShortcutIssue.self) { try store.imported(JSONEncoder().encode(invalid)) }
        #expect(store.active == prior)
        #expect(throws: ShortcutIssue.self) { try store.assign(.init("q", .command), to: .play) }
        let voiceOverKey = try #require(["a", "o", "9"].map { ShortcutChord($0, [.control, .option]) }.first { !ShortcutStore.isReserved($0) })
        #expect(throws: VoiceOverShortcutWarning.self) { try store.assign(voiceOverKey, to: .play) }
        #expect(throws: ShortcutIssue.self) { try store.assign(.init(""), to: .play) }
    }

    @Test func factoryExportImportsWhilePreservingSystemOwnership() throws {
        let store = try store()
        let imported = try store.imported(store.exportData())
        #expect(imported.bindings == ShortcutPreset.factory.bindings)
        try store.applyImported(imported)
        for command in EditorCommand.allCases {
            #expect(store.availableShortcuts(for: command).allSatisfy { !ShortcutStore.isReserved($0) })
        }
    }

    @Test func nativeMenuDefaultsMigrateOldPresetsAndStayWithTheirOriginalActions() throws {
        let store = try store()
        var old = ShortcutPreset(name: "Earlier layout", bindings: [:])
        let earlier = try store.imported(JSONEncoder().encode(old))
        try store.applyImported(earlier)
        for native in NativeMenuShortcut.allCases {
            #expect(store.shortcuts(for: native.target) == [native.factoryChord])
            #expect(throws: ShortcutIssue.self) { try store.assign(native.factoryChord, to: .readPosition, replacingConflict: true) }
            store.remove(native.factoryChord, from: native.target)
            #expect(try store.imported(store.exportData()).bindings[native.target.id] == [])
            try store.assign(native.factoryChord, to: native.target)
            #expect(store.shortcuts(for: native.target) == [native.factoryChord])
        }
        old.bindings[NativeMenuShortcut.quit.target.id] = []
        old.bindings[EditorCommand.readPosition.rawValue] = [NativeMenuShortcut.quit.factoryChord]
        #expect(throws: ShortcutIssue.self) { try store.imported(JSONEncoder().encode(old)) }
    }

    @Test func waveformPreservesTransientPeaksAcrossBinBoundaries() async throws {
        let clip = try AudioClip(samples: [[0, -1, 0.5, 0, 0.2, 0]], sampleRate: 44_100)
        let peaks = try await WaveformPeaks.build(clip: clip, range: 0..<6, width: 2)
        #expect(peaks.channels[0].map(\.low) == [-1, 0])
        #expect(peaks.channels[0].map(\.high) == [0.5, 0.2])
    }
}

extension ShortcutStoreTests {
    @Test func conflictingGlobalShortcutNamesTheReviewAction() throws {
        let store = try store()
        let chord = ShortcutChord("b")
        let conflicts = store.conflicts(chord, with: ShortcutTarget(.newSound))
        #expect(conflicts.map(\.title).sorted() == [
            "Review Staged Edits › Bypass and Next — Activate",
            "Takes and Comping › Previous Take — Activate"
        ])
        #expect(throws: ShortcutIssue.self) { try store.assign(chord, to: .newSound) }
        #expect(store.active == .factory)
    }

    @Test func savedLayoutsGainFreeKeysWithoutReplacingAssignmentsOrRemovals() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Model a saved layout from before staged edits had defaults. One
        // staging key and one sheet key already belong to other commands.
        var earlier = ShortcutPreset.factory
        earlier.name = "Studio"
        for target in ShortcutPreset.additions.keys { earlier.bindings.removeValue(forKey: target.id) }
        earlier.bindings[EditorCommand.generateTone.rawValue] = [.init("x", .shift)]
        earlier.bindings[EditorCommand.stageMarkedGain.rawValue] = [.init("g", .option)]
        earlier.bindings[ReviewNudge.endEarlier.target.id] = [.init("2")]
        earlier.bindings[ReviewNudge.startEarlier.target.id] = []
        struct Library: Encodable {
            let selected: String
            let presets: [ShortcutPreset]
        }
        defaults.set(try JSONEncoder().encode(Library(selected: earlier.name, presets: [earlier])), forKey: "shortcutLibrary.v1")

        for _ in 0..<2 {
            let store = ShortcutStore(defaults: defaults)
            #expect(store.activeName == earlier.name)
            #expect(store.command(for: .init("x", .shift)) == .generateTone)
            #expect(store.shortcuts(for: .stageMarkedCut).isEmpty)
            #expect(store.shortcuts(for: .stageMarkedGain) == [.init("g", .option)])
            #expect(store.availableShortcuts(for: .reviewStagedEdits) == [.init("b", .shift)])
            #expect(store.shortcuts(for: ReviewNudge.startEarlier.target).isEmpty)
            #expect(store.shortcuts(for: ReviewNudge.startLater.target).isEmpty)
            #expect(store.shortcuts(for: ReviewNudge.endEarlier.target) == [.init("2")])
            #expect(store.shortcuts(for: ReviewNudge.endLater.target) == [.init("4")])
            #expect(store.command(for: .init("j")) == .rewind)
            #expect(store.targets(for: .init("j")).count == 2)
            #expect(try store.imported(store.exportData()) == store.active)
        }
    }

    @Test func importedLayoutKeepsReviewKeysRemovedAfterUpgrade() throws {
        let store = try store()
        let original = ShortcutPreset(name: "Location", bindings: [EditorCommand.stageNamedGain.rawValue: []])
        let preview = try store.imported(JSONEncoder().encode(original))
        #expect(preview.bindings[EditorCommand.stageNamedCuts.rawValue] == [.init("d", .shift)])
        #expect(preview.bindings[EditorCommand.stageNamedGain.rawValue] == [])
        try store.applyImported(preview)
        #expect(store.active == preview)
        store.remove(.init("2"), from: ReviewNudge.startLater.target)
        let updated = try store.imported(store.exportData())
        #expect(updated.bindings[ReviewNudge.startLater.target.id] == [])
        #expect(updated.bindings[EditorCommand.stageNamedGain.rawValue] == [])
        store.select(ShortcutPreset.factory.name)
        #expect(store.shortcuts(for: ReviewNudge.startLater.target) == [.init("2")])
    }
}

extension ShortcutStoreTests {
    @Test func upgradeReportDistinguishesIgnoredInheritedAndExplicitAssignments() throws {
        let store = try store()
        var original = ShortcutPreset.factory
        original.name = "Studio"
        for target in ShortcutPreset.additions.keys { original.bindings.removeValue(forKey: target.id) }
        original.bindings[EditorCommand.generateTone.rawValue] = [.init("x", .shift)]
        original.bindings[ReviewNudge.startEarlier.target.id] = []
        let preset = try store.imported(JSONEncoder().encode(original))
        let review = ShortcutReview(preset)
        let cut = ShortcutTarget(.stageMarkedCut)
        #expect(review.issues(cut).contains { $0.contains(EditorCommand.generateTone.title) })
        #expect(review.origin(ShortcutTarget(.reviewStagedEdits)) == .inherited)
        #expect(review.origin(ShortcutTarget(.generateTone)) == .reassigned)
        #expect(review.origin(ReviewNudge.startEarlier.target) == .cleared)
        #expect(review.issues(ReviewNudge.startEarlier.target).isEmpty)
        let changes = review.changes(from: .factory, catalogue: StagedEditsView.shortcutTargets)
        #expect(changes.contains { $0.target == cut && !$0.unchangedDefault })
        #expect(changes.contains { $0.target == ShortcutTarget(.reviewStagedEdits) && $0.unchangedDefault })
        #expect(changes.contains { $0.target == ReviewNudge.startEarlier.target && $0.new == "Explicitly cleared" })
        #expect(store.active == .factory)
        let panel = ShortcutChangeReview(previousName: store.activeName, destination: preset, changes: changes,
                                         replacing: false, cancel: {}, apply: {})
        try inspectEditSheet(panel, "shortcut-changes", 540, 430)
        try store.applyImported(preset)
        let reset = ShortcutReview(.factory).changes(from: store.active, catalogue: StagedEditsView.shortcutTargets)
        #expect(reset.contains { $0.target == ReviewNudge.startEarlier.target && $0.old == "Explicitly cleared" })
        #expect(store.active == preset)
        try inspectEditSheet(ShortcutPreferences(store: store), "shortcut-filters", 540, 344)
    }

    @Test func conflictReportsHonourContextAndDeliberateUnassignment() throws {
        let first = ShortcutTarget(kind: "control", context: "One", name: "Check", action: "Activate")
        let second = ShortcutTarget(kind: "control", context: "Two", name: "Check", action: "Activate")
        let preset = ShortcutPreset(name: "Shared key", bindings: [first.id: [.init("j")], second.id: [.init("j")]])
        let report = ShortcutReview(preset)
        #expect(report.issues(first).isEmpty && report.issues(second).isEmpty)
        #expect(report.includes(first, in: .unavailable, availability: .init()))
        #expect(!report.includes(first, in: .cleared, availability: .init()))
    }
}

extension ShortcutStoreTests {
    /// Build a fresh library and make the assignment before constructing
    /// the surface, just as when choosing a shortcut on first launch.
    @Test(arguments: ["Sample Editor", "Effects Rack", "Export Timeline"])
    func builtInSheetBindingsRespectScopeAndEnabledState(_ scope: String) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let router = InterfaceShortcuts()
        router.register(EditingSheetShortcuts.targets)
        func target(_ name: String, _ verb: String = "Activate") -> ShortcutTarget {
            .init(kind: "control", context: scope, name: name, action: verb)
        }
        let action = switch scope {
        case "Sample Editor": target("Sample graph", "Increase")
        case "Effects Rack": target("Previous Step")
        default: target("AAF")
        }
        #expect(router.known.contains(action))
        try store.assign(.init("q"), to: action, replacingConflict: true)
        let clip = try AudioClip(samples: [[0.1, 0.2, 0.3], [0.4, 0.5, 0.6]], sampleRate: 48_000)
        let rack = RackEditor(audio: clip, defaults: defaults)
        let export = InterchangeWindow(LayeredSound.project(from: clip, name: "Clip", defaults: defaults), defaults: defaults)
        let controller: NSViewController
        var required: [ShortcutTarget]
        switch scope {
        case "Sample Editor":
            let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: EditorSpeech(post: { _, _ in }), defaults: defaults)
            controller = ShortcutSurface.hosting(SampleEditor(editor: editor) {}.shortcutScope(scope))
            required = ["View", "Scale", "Channel", "Context"].map { target($0) }
            required += [target("Sample graph", "Focus"), target("Repair length", "Increase"), target("Repair length", "Decrease")]
        case "Effects Rack":
            for _ in 0..<2 { rack.add(.effect(.init(title: WaveEffect.gain.rawValue, values: ["value": 0]))) }
            controller = ShortcutSurface.hosting(EffectsRackView(model: rack) {}.shortcutScope(scope))
            required = [target("Next Step"), target("Add Effect"), target("Rack steps", "Focus"), target("rack.parameter.value", "Focus")]
        default:
            controller = ShortcutSurface.hosting(InterchangeView(model: export).shortcutScope(scope))
            required = [target("Format", "Focus"), target("Audio"), target("Output rate"), target("Handles (seconds)", "Focus")]
        }
        // Keep the text-entry probe beside the hosted view. AppKit must
        // not insert native test controls into a SwiftUI-managed subtree.
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 920, height: 620), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        controller.view.frame = .init(x: 0, y: 30, width: 920, height: 590)
        window.contentView?.addSubview(controller.view)
        func refresh() async {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }
        await refresh()
        let controls = router.controls(in: window)
        for item in required + [action] {
            #expect(router.known.contains(item))
            #expect(controls.filter { $0.target == item }.count == 1, "\(item.title)")
        }

        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                               isARepeat: false, keyCode: 12))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 90, height: 24))
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(field))
        #expect(!router.handle(event, store: store, keyWindow: window))
        #expect(window.makeFirstResponder(nil))
        field.removeFromSuperview()
        #expect(router.handle(event, store: store, keyWindow: window))
        await refresh()
        switch scope {
        case "Sample Editor":
            #expect(router.controls(in: window).first { $0.target == target("Apply") }?.enabled == true)
        case "Effects Rack":
            #expect(rack.index == 0)
            rack.task = Task {}
            defer { rack.task = nil }
            await refresh()
            let next = try #require(router.controls(in: window).first { $0.target == target("Next Step") })
            #expect(!next.enabled && !next.perform())
            #expect(rack.index == 0)
        default:
            #expect(export.format == .aaf)
            export.render = .mix
            await refresh()
            #expect(!router.controls(in: window).contains { $0.target == target("Handles (seconds)", "Focus") })
        }
    }
}
