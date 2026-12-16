import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AccessibleEditingTests {
    @Test func previewRangeMarkedFromKeyboardAuditionsWithoutMovingEditBrackets() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let audio = try AudioClip(samples: [[0, 0.25, 0.5, 0.75, 1, 0]], sampleRate: 8_000)
        let play = SilentPlayback()
        let session = EditorSession(clip: audio, displayName: "Preview range",
                                    speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                    defaults: defaults, audio: play)
        defer { session.close() }
        // Use a selection disjoint from the keyboard-marked preview. Audition and zoom must read the preview
        // bounds while leaving the edit brackets untouched.
        session.select(0..<1)
        let responder = WaveformInput(frame: .zero)
        responder.session = session
        responder.shortcuts = ShortcutStore(defaults: defaults)
        try responder.shortcuts.assign(.init("b"), to: .markPreviewStart)
        try responder.shortcuts.assign(.init("e"), to: .markPreviewFinish)
        for (position, character, key) in [(2, "b", UInt16(11)), (5, "e", UInt16(14))] {
            session.seek(to: position)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: key))
            responder.keyDown(with: event)
        }
        #expect(session.previewRange == 2..<5)
        #expect(session.selection == 0..<1)
        session.perform(.playPointerRange)
        #expect(play.start == 2 && play.finish == 5)
        session.perform(.zoomPointerRange)
        #expect(session.visibleRange == 2..<5)
        #expect(session.selection == 0..<1)
        session.perform(.clearPreviewRange)
        #expect(!session.canPerform(.playPointerRange))
    }

    @Test func cutMeasurementReportsTheDiscontinuityWithoutAlteringSamplesOrUndo() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // Removing the middle sample closes a deliberate jump from +0.25 to -0.25. The measured join
        // therefore has a known amplitude and cannot pass by returning a zero or empty report.
        let source = try AudioClip(samples: [[0.25, 0.25, 0.125, -0.25, -0.25]], sampleRate: 8_000)
        let session = EditorSession(clip: source, displayName: "Cut measurement",
                                    speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                    defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        let undo = UndoManager()
        session.undoManager = undo
        session.select(2..<3)
        session.perform(.measureCut)
        let measure = try #require(session.navigation.cutMeasurement)
        let result = try await measure()
        #expect(result.original.frames == 5 && result.processed.frames == 4)
        #expect(result.joins.first?.differences == [0.5])
        #expect(session.selection == 2..<3 && !undo.canUndo)
        #expect(session.clip.interleaved(0..<source.frameCount) == source.interleaved(0..<source.frameCount))
    }

    @Test func effectMeasurementUsesProcessedLevelsBeforeListeningGainMatching() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let source = try AudioClip(samples: [[0.25, -0.25, 0.25, -0.25]], sampleRate: 8_000)
        let session = EditorSession(clip: source, displayName: "Gain measurement", defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.select(0..<source.frameCount)
        let audition = EffectAudition(player: SilentPlayback())
        audition.matchLoudness = true
        let measure = audition.comparison(editor: session, needsFullSelection: false) {
            try AudioEffects.gain($0, decibels: 20 * log10(2.0))
        }
        let result = try await measure()
        let original = try #require(result.original.channels.first)
        let processed = try #require(result.processed.channels.first)
        #expect(abs(original.peak - 0.25) < 0.000_001)
        #expect(abs(processed.peak - 0.5) < 0.000_001)
        #expect(result.original.frames == result.processed.frames)
        #expect(audition.mode == nil)
    }

    @Test func projectCutMeasurementUsesTheFullMixAndPreservesTheEditTarget() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let source = try AudioClip(samples: [[0.125, 0.125, -0.125, -0.125, -0.125]], sampleRate: 8_000)
        let asset = UUID()
        let clip = TimelineRegion(asset: asset, name: "Test sound", start: 0, source: 0..<5)
        let main = TimelineTrack(name: "Speech", regions: [clip])
        let other = TimelineTrack(name: "Also audible", regions: [.init(asset: asset, name: "Second sound", start: 0, source: 0..<5)])
        let session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: SilentTimelinePlayback())
        session.load(.init(sampleRate: source.sampleRate, tracks: [main, other], assets: [asset: source]))
        session.selectTrack(main.id)
        session.selection = 1..<2
        let performed = session.perform(.measureCut)
        try #require(performed)
        let measure = try #require(session.cutMeasurement)
        let result = try await measure()
        #expect(result.original.frames == 5 && result.processed.frames == 5)
        #expect(result.original.channels.count == 2)
        #expect(result.original.channels.first?.peak == 0.25)
        #expect(result.joins.first?.differences == [0.25, 0.25])
        #expect(session.position == 0 && session.selection == 1..<2 && session.selectedTracks == [main.id])
    }

    @Test func helpTagsUseAccessibleHintsAndControlLabels() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        #expect(HelpTags.enabled(in: defaults))
        defaults.set(false, forKey: HelpTags.preference)
        #expect(!HelpTags.enabled(in: defaults))
        let button = NSButton(title: "Start Capture", target: nil, action: nil)
        #expect(HelpTags.text(for: button) == "Start Capture")
        // The control title is the fallback help. Supplying a more specific accessibility hint should replace
        // it without changing the control's label.
        button.setAccessibilityHelp("Start writing frames from the armed inputs.")
        #expect(HelpTags.text(for: button) == "Start writing frames from the armed inputs.")
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Set Selection Start", action: nil, keyEquivalent: "")
        item.representedObject = EditorCommand.markStart.rawValue
        HelpTags.apply(to: menu, defaults: defaults)
        #expect(item.toolTip == nil)
        defaults.removeObject(forKey: HelpTags.preference)
        HelpTags.apply(to: menu, defaults: defaults)
        #expect(item.toolTip == "Place the selection start at the playhead.")
    }

    @Test func theSettingsCatalogueIncludesEachNewReadoutAndNavigationPreference() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let entries = SettingEntry.catalogue(in: defaults)
        for key in [EditStatusWindow.enabledKey, EditStatusWindow.refreshKey, EditStatusWindow.unitsKey, HelpTags.preference,
                    "showPreviewRange", "previewRangeUnits", CommandPalette.showUnavailableKey, CommandPalette.showKeysKey,
                    PreviewMeasurements.effectsKey, PreviewMeasurements.loudnessKey, PreviewMeasurements.joinKey] {
            #expect(entries.filter { $0.key == key }.count == 1)
        }
    }

    @Test func theCommandPaletteRunsAnAvailableCommandThroughItsVisibleButton() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var invoked: EditorCommand?
        let palette = CommandPaletteView(commands: [.play, .stop], title: { $0.title }, available: { $0 == .stop },
                                         execute: { invoked = $0 }, close: {})
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(palette.defaultAppStorage(defaults)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 450, height: 390))
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        let controls = InterfaceShortcuts().controls(in: window)
        let target = ShortcutTarget(kind: "control", context: "Run Command", name: "commandPalette.run", action: "Activate")
        let action = try #require(controls.first { $0.target == target })
        #expect(action.perform())
        #expect(invoked == .stop)
    }

    @Test func readUnavailableCommandWithoutExecutingIt() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var message = ""
        let remedy = "Unlock Music in Track Settings before editing it."
        let palette = CommandPaletteView(commands: [.previewCutAllTracks], title: { $0.title },
                                         available: { _ in false }, execute: { _ in Issue.record("Disabled command ran") },
                                         close: {}, reason: { _ in remedy }, announce: { message = $0 })
        let view = palette.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 410, height: 310))
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        let target = ShortcutTarget(kind: "control", context: "Run Command", name: "commandPalette.explain", action: "Activate")
        #expect(CommandPaletteView.targets.contains(target))
        try #require(try #require(actions.first { $0.target == target }).perform())
        #expect(message == remedy)
        try captureQualityWindow(window, name: "command-reason", appearance: .aqua)
        window.setContentSize(.init(width: 520, height: 380))
        try captureQualityWindow(window, name: "command-reason-dark", appearance: .darkAqua)
    }

    @Test func renderNewReadoutsAndCommandSearchOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        // Keep the guide's example in time units even when the editor uses frames or live updates.
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: EditStatusWindow.enabledKey)
        let data = EditStatusSnapshot(transport: "Paused", playhead: 122_400, range: 120_000..<125_000, rate: 48_000,
                                      target: "Narration, Both channels", lastEdit: "Undid Delete Selection",
                                      warnings: ["Input 2 reached full scale."])
        let audio = try AudioClip(samples: [[0, 0.25, -0.25, 0]], sampleRate: 8_000)
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let menus = ApplicationMenus(shortcuts: ShortcutStore(defaults: defaults), keyWindow: { nil })
        menus.install()
        #expect(menus.commandLocation(.measureCut) == "Controls → Playback Ranges")
        #expect(menus.commandLocation(.markStart) == "Edit → Selection")
        let project = ProjectPreferences(application: defaults, suite: domain)
        let history = CommandHistory(application: defaults, project: project)
        history.toggle(.previewCut, inProject: true)
        history.toggle(.measureCut, inProject: false)
        history.remember(.markStart, query: "start")
        let palette = CommandPaletteView(commands: [.play, .stop, .markStart, .markFinish, .previewCut, .measureCut, .showEditStatus],
                                         title: { $0.title }, available: { $0 != .showEditStatus }, execute: { _ in }, close: {},
                                         history: history, location: menus.commandLocation, target: { _ in "Interview · Narration" })
        let status = EditStatusView(snapshot: { data }, close: {})
        let measurement = PreviewMeasurementView(title: "Preview Cut Measurements", work: {
            try await PreviewMeasurements.measure(original: audio, processed: audio, includeLoudness: false, joins: [2])
        })
        let fixtures: [(String, AnyView)] = [("run-command", AnyView(palette)), ("edit-status", AnyView(status)),
                                            ("preview-measurements", AnyView(measurement))]
        for (name, content) in fixtures {
            let view = content.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            // Show the readout at its minimum size. The list and measurement panel need more room.
            window.setContentSize(name == "edit-status" ? NSSize(width: 360, height: 240) : NSSize(width: name == "run-command" ? 570 : 490, height: 410))
            await Task.yield()
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                try captureQualityWindow(window, name: name + "-" + suffix, appearance: appearance)
            }
        }
    }
}

extension AccessibleEditingTests {
    @Test func personalAndProjectPinsHaveSeparateLifetimes() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        let a = ProjectPreferences(application: app, suite: suite)
        let b = ProjectPreferences(application: app, suite: suite)
        let waveform = CommandHistory(application: app)
        waveform.toggle(.trim, inProject: false)
        var data: Data?
        a.changed = { data = $0 }
        let history = CommandHistory(application: app, project: a)
        history.toggle(.manageTakes, inProject: true)
        history.remember(.manageTakes, query: "comp")
        history.remember(.trim, query: "trim")
        let reopened = ProjectPreferences(application: app, suite: suite)
        reopened.load(data)
        let project = CommandHistory(application: app, project: reopened)
        #expect(project.pinned == [EditorCommand.trim.rawValue, EditorCommand.manageTakes.rawValue])
        #expect(CommandHistory(application: app, project: b).pinned == [EditorCommand.trim.rawValue])
        #expect(project.searches == ["trim", "comp"])
        #expect(reopened.explicitValues.keys.sorted() == [CommandHistory.projectKey])
        project.clear()
        #expect(CommandHistory(application: app).searches.isEmpty)
        #expect(project.pinned == history.pinned)
        let legacy = try PropertyListSerialization.data(fromPropertyList: [CommandHistory.personalKey: "cut"], format: .binary, options: 0)
        b.load(legacy)
        let upgraded = CommandHistory(application: app, project: b)
        #expect(upgraded.additions == ["cut"])
        #expect(upgraded.personal == [EditorCommand.trim.rawValue])
    }

    @Test func taskSearchFindsTheMenuCommandUnderCommonEditingTerms() {
        for (term, command) in [("trim", EditorCommand.trim), ("close gap", .deleteSelection),
                                ("ripple", .cut), ("remove click", .sampleEditor), ("comp", .manageTakes), ("render", .exportTracks)] {
            #expect(command.matchesSearch(term.split(separator: " "), title: command.title, menu: "Edit"))
        }
    }
}
