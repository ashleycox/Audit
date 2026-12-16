import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct EditorMenuLayoutTests {
    @Test(arguments: [EditorCommand.batchSplitFiles, .measureSpeed])
    func toolsHaveAssignableCommandsWithoutAnOpenDocument(_ command: EditorCommand) throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { nil })
        menus.install()
        // The installed menu has no active document. These standalone actions should remain enabled and
        // discoverable for shortcut assignment.
        let tools = try #require(NSApp.mainMenu?.item(withTitle: command == .measureSpeed ? "Analysis" : "Tools")?.submenu)
        let item = try #require(tools.item(withTitle: command.title))
        #expect(item.representedObject as? String == ShortcutTarget(command).id)
        #expect(item.isEnabled && menus.validateMenuItem(item))
        #expect(store.shortcuts(for: command).isEmpty)

        let chord = ShortcutChord("f16", [.option, .command])
        try store.assign(chord, to: command)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: 0, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey,
            isARepeat: false, keyCode: 106))
        #expect(item.keyEquivalent == chord.menuKey && item.keyEquivalentModifierMask == chord.modifierFlags)
        var routed: EditorCommand?
        #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: nil) { routed = $0; return true })
        #expect(routed == command)
    }

    @Test func projectCutPreviewMenusAndAccessibilityActionsFollowTheEditTarget() async throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults, transport: SilentTimelinePlayback())
        let audio = try AudioClip(samples: [(0..<16_000).map { Float(sin(Double($0) * 0.06) * 0.6) }], sampleRate: 8_000)
        let id = UUID()
        let track = TimelineTrack(name: "Interview", regions: [.init(asset: id, name: "Speech", start: 0, source: 0..<audio.frameCount)])
        let backing = TimelineTrack(name: "Music", regions: [.init(asset: id, name: "Backing", start: 0, source: 0..<audio.frameCount)], locked: true)
        session.load(.init(sampleRate: audio.sampleRate, tracks: [track, backing], assets: [id: audio]))
        session.selectTrack(track.id)
        session.selection = 4_000..<6_000
        let document = TimelineDocument()
        document.attach(session)
        let window = DocumentWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 580), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.display(TimelineView(session: session).defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                       speech: session.speech, waveform: false)
        document.addWindowController(NSWindowController(window: window))
        defer { document.close() }
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        func findLane(in view: NSView) -> LaneResponder? {
            if let lane = view as? LaneResponder, lane.track.id == track.id { return lane }
            return view.subviews.lazy.compactMap(findLane(in:)).first
        }
        let lane = try #require(findLane(in: content))
        try #require(window.makeFirstResponder(lane))
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { window })
        menus.install()
        let bar = try #require(NSApp.mainMenu)
        let file = try #require(bar.item(withTitle: "File")?.submenu)
        file.update()
        let copies = file.items.filter { !$0.isHidden && $0.title == EditorCommand.saveProjectAs.title }
        #expect(copies.count == 1)
        #expect(menus.shortcutItem(for: .saveProjectAs) != nil)
        #expect(menus.shortcutItem(for: .saveAs) != nil)
        let controls = try #require(bar.item(withTitle: "Transport")?.submenu)
        let selected = try #require(controls.item(withTitle: "Preview Cut"))
        let all = try #require(bar.item(withTitle: "Tracks")?.submenu?.item(withTitle: "All Tracks")?.submenu?.item(withTitle: "Preview Cut in All Tracks"))
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let trackMenu = try #require(lane.menu(for: click))
        try inspectMenu(trackMenu)
        let item = try #require(trackMenu.item(withTitle: "Preview Cut"))
        #expect(selected.representedObject as? String == EditorCommand.previewCut.rawValue)
        #expect(item.representedObject as? String == EditorCommand.previewCut.rawValue)
        #expect(all.representedObject as? String == EditorCommand.previewCutAllTracks.rawValue)
        #expect(selected.keyEquivalent == "p" && selected.keyEquivalentModifierMask == .option)
        #expect(store.shortcuts(for: .previewCutAllTracks).isEmpty)
        #expect(item.isEnabled && menus.validateMenuItem(selected) && !menus.validateMenuItem(all))
        #expect(menus.unavailableReason(.previewCut, in: window) == nil)
        #expect(menus.unavailableReason(.previewCutAllTracks, in: window)?.contains("Music") == true)
        // Starting without an armed track opens setup, which is where
        // the user can assign inputs and arm the intended tracks.
        #expect(menus.unavailableReason(.record, in: window) == nil)
        #expect(menus.canRunPaletteCommand(.setupRecording, in: window))
        #expect(menus.unavailableReason(.undo, in: window)?.contains("earlier") == true)
        #expect(menus.unavailableReason(.albumAssembly, in: window) == nil)
        #expect(session.selectedTracks == [track.id])
        let action = try #require(lane.accessibilityCustomActions()?.first { $0.name == selected.title })

        try #require(action.handler?() == true)
        await session.playbackRequest?.value
        try #require(session.status == "Previewing cut" && session.playing)
        #expect(window.firstResponder === lane && session.selection == 4_000..<6_000)
        session.masterLevels = [0.6, 0.4]
        content.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            for (size, appearance) in [(NSSize(width: 420, height: 320), NSAppearance.Name.aqua),
                                       (NSSize(width: 1000, height: 580), .darkAqua),
                                       (NSSize(width: 1728, height: 1117), .aqua)] {
                window.setContentSize(size)
                window.appearance = NSAppearance(named: appearance)
                content.layoutSubtreeIfNeeded()
                await Task.yield()
                try captureQualityWindow(window, name: "project-cut-preview-\(Int(size.width))", appearance: appearance)
            }
        }
        try #require(session.perform(.stop))
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        session.selection = 4_000..<4_000
        #expect(!menus.validateMenuItem(selected) && !menus.performShortcut(.previewCutAllTracks))
        #expect(lane.menu(for: click)?.item(withTitle: selected.title)?.isEnabled == false)
        #expect(lane.accessibilityCustomActions()?.contains { $0.name == selected.title } == false)
        #expect(action.handler?() == false)
    }

    @Test func slowPlaybackAndPlayheadAuditionsHaveMenuEntriesAndRespectDocumentAvailability() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { nil })
        menus.install()
        let controls = try #require(NSApp.mainMenu?.item(withTitle: "Transport")?.submenu)
        let playback = try #require(controls.item(withTitle: "Playback Ranges")?.submenu)
        for (menu, command, key, modifiers) in [
            (controls, EditorCommand.playSlowForward, "", NSEvent.ModifierFlags()),
            (controls, .playSlowBackward, "", []),
            (controls, .stopAndReturn, "", []),
            (playback, .playBeforePlayhead, "[", .option),
            (playback, .playAfterPlayhead, "]", .option),
            (playback, .playAroundPlayhead, "", [])
        ] {
            let item = try #require(menu.item(withTitle: command.title))
            #expect(item.representedObject as? String == command.rawValue)
            #expect(item.keyEquivalent == key)
            if !key.isEmpty { #expect(item.keyEquivalentModifierMask == modifiers) }
            #expect(!menus.validateMenuItem(item))
            #expect(!menus.performShortcut(command))
        }
    }

    @Test func menuOrderAndStoredHeadingBindingsFollowTheNewLayout() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer {
            (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original
        }
        let menus = ApplicationMenus(keyWindow: { nil })
        menus.install()
        let bar = try #require(NSApp.mainMenu)
        // Check the native menu order, then use the discovered heading actions to exercise persisted
        // shortcuts after menu labels and positions move.
        let names = bar.items.map(\.title)
        #expect(names.suffix(10) == ["File", "Edit", "View", "Transport", "Tracks", "Effects", "Analysis", "Tools", "Window", "Help"])
        let actions = InterfaceShortcuts().menuActions(in: bar, path: [])
        for (context, previousName, newTitle) in [
            ("View", "Navigate", "Transport › Navigate — Open Menu"),
            ("View", "Selection, Cues and Zoom", "Edit › Channels — Open Menu"),
            ("Menu Bar", "Effect", "Menu Bar › Effects — Open Menu"),
            ("Effect", "More Effects", "Effects › Delay and Modulation — Open Menu"),
            ("Effect", "Volume", "Effects › Volume and Fades — Open Menu"),
            ("Effect", "Processing", "Effects › Voice and Censoring — Open Menu"),
            ("Effect", "Filter", "Effects › Filters and EQ — Open Menu"),
            ("Effect", "Stereo", "Effects › Channels and Stereo — Open Menu"),
            ("Effect", "Trim", "Effects › Silence — Open Menu"),
            ("Edit", "Tracks", "Menu Bar › Tracks — Open Menu"),
            ("Edit", "All Tracks", "Tracks › All Tracks — Open Menu"),
            ("Edit › Tracks", "Clips", "Tracks › Clips — Open Menu"),
            ("Analysis › Findings", "Staged Edits", "Analysis › Staged Edits — Open Menu"),
            ("Menu Bar", "Control", "Menu Bar › Transport — Open Menu"),
            ("Control", "Playback Speed", "Transport › Playback Speed — Open Menu"),
            ("Control", "Playback Ranges", "Transport › Playback Ranges — Open Menu"),
            ("Control › Navigate", "Seek Backward by Time", "Transport › Navigate › Seek Backward by Time — Open Menu"),
            ("Control › Navigate", "Seek Forward by Time", "Transport › Navigate › Seek Forward by Time — Open Menu"),
            ("Menu Bar", "Generate", "Tools › Generate — Open Menu"),
            ("Menu Bar", "Tool", "Menu Bar › Tools — Open Menu"),
            ("Tool", "Read Aloud", "Tools › Read Aloud — Open Menu"),
            ("Tools", "Audio Analysis", "Menu Bar › Analysis — Open Menu"),
            ("Tools › Audio Analysis", "Findings", "Analysis › Findings — Open Menu"),
            ("Tools › Audio Analysis", "Music", "Analysis › Music — Open Menu"),
            ("Tools › Audio Analysis", "Measurements", "Analysis › Measurements — Open Menu")
        ] {
            let stored = ShortcutTarget(kind: "menu", context: context, name: previousName, action: "Open Menu")
            #expect(actions.first { $0.target == stored }?.target.title == newTitle)
        }
        let view = try #require(bar.item(withTitle: "View")?.submenu)
        let analysis = try #require(bar.item(withTitle: "Analysis")?.submenu)
        let run = try #require(analysis.item(withTitle: "Run Analysis")?.submenu)
        #expect(run.items.compactMap { $0.representedObject as? String } == AnalysisMethod.quickCommands.map(\.rawValue))
        #expect(analysis.items.compactMap { $0.representedObject as? String } ==
                [EditorCommand.toggleAnalysisPane, .focusAnalysisPane, .focusAudioEditor, .browseAnalysis, .openAnalysisCaptions,
                 .describeAnalysisSelection, .findSimilarSelection, .soundStatistics, .measureSpeed, .alignRecording,
                 .restoreSpeed, .transcribeAudio, .spatialAudioMix, .analysisSettings].map(\.rawValue))
        #expect(bar.item(withTitle: "Effects")?.submenu?.items.contains { $0.representedObject as? String == EditorCommand.readPluginDisplay.rawValue } == true)
        #expect(["Markers", "Zoom"].allSatisfy { view.item(withTitle: $0)?.submenu != nil })
        for command in [EditorCommand.toggleSelectionControls, .toggleTransportControls, .toggleTimelineTrackHeaders,
                        .configureTimelineTrackHeaders, .toggleTimelineRulerScrub] {
            let item = try #require(view.item(withTitle: command.title))
            #expect(item.representedObject as? String == command.rawValue)
            #expect(!menus.validateMenuItem(item))
        }
        let edit = try #require(bar.item(withTitle: "Edit")?.submenu)
        #expect(edit.item(withTitle: "Selection")?.submenu?.item(withTitle: EditorCommand.markStart.title) != nil)
        let tracks = try #require(bar.item(withTitle: "Tracks")?.submenu)
        let selectOnly = try #require(tracks.item(withTitle: "Selection")?.submenu?.item(withTitle: EditorCommand.selectOnlyFocusedTrack.title))
        #expect(selectOnly.representedObject as? String == EditorCommand.selectOnlyFocusedTrack.rawValue)
        #expect(!menus.validateMenuItem(selectOnly))
        let clips = try #require(tracks.item(withTitle: "Clips")?.submenu)
        #expect(clips.items.compactMap { $0.representedObject as? String } ==
                [EditorCommand.browseClipsAndCues, .previousClip, .nextClip, .selectClipRange, .clipSettings, .splitAtPlayhead,
                 .alignClipStartToPlayhead, .crossfadeAtCut, .moveClipToTrack].map(\.rawValue))
        #expect(clips.items.allSatisfy { !menus.validateMenuItem($0) })
        let replace = try #require(edit.item(withTitle: "Replace")?.submenu)
        #expect(replace.items.compactMap { $0.representedObject as? String } ==
                [EditorCommand.mute, .replaceSelectionWithTone, .replaceSelectionWithNoise].map(\.rawValue))
        let navigate = try #require(bar.item(withTitle: "Transport")?.submenu?.item(withTitle: "Navigate")?.submenu)
        for (heading, direction) in [("Seek Backward by Time", \TimeSeek.backward), ("Seek Forward by Time", \TimeSeek.forward)] {
            let group = try #require(navigate.item(withTitle: heading)?.submenu)
            #expect(group.items.map(\.title) == ["0.1 Seconds", "1 Second", "10 Seconds", "1 Minute", "10 Minutes", "1 Hour"])
            #expect(group.items.compactMap { $0.representedObject as? String } == TimeSeek.intervals.map { $0[keyPath: direction].rawValue })
            #expect(group.items.allSatisfy { !menus.validateMenuItem($0) })
        }
    }

    @Test func generateReplaceAndSeekFollowTheActiveDocumentsState() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let document = SoundDocument()
        document.fileType = "com.microsoft.waveform-audio"
        document.makeWindowControllers()
        defer { document.close() }
        let window = try #require(document.windowControllers.first?.window)
        let editor = try #require(document.session)
        let menus = ApplicationMenus(keyWindow: { window })
        menus.install()
        let bar = try #require(NSApp.mainMenu)
        let edit = try #require(bar.item(withTitle: "Edit")?.submenu)
        let replace = try #require(edit.item(withTitle: "Replace")?.submenu)
        let tool = try #require(bar.item(withTitle: "Tools")?.submenu)
        let heading = try #require(tool.item(withTitle: "Generate"))
        let generate = try #require(heading.submenu)
        #expect(generate.items.compactMap { $0.representedObject as? String } ==
                [EditorCommand.generateTone, .generateNoise, .generateTextToSpeech, .insertSilence, .generatorSettings].map(\.rawValue))
        let navigate = try #require(bar.item(withTitle: "Transport")?.submenu?.item(withTitle: "Navigate")?.submenu)
        let forward = try #require(navigate.item(withTitle: "Seek Forward by Time")?.submenu)
        let previews = try #require(bar.item(withTitle: "Transport")?.submenu)
        let previewCut = try #require(previews.item(withTitle: "Preview Cut"))
        #expect(previewCut.representedObject as? String == EditorCommand.previewCut.rawValue)
        #expect(!menus.validateMenuItem(previewCut) && !menus.performShortcut(.previewCut))
        menus.menuNeedsUpdate(tool)
        #expect(heading.isEnabled && generate.items.filter { !$0.isSeparatorItem }.allSatisfy(menus.validateMenuItem))
        for (index, dialog) in [NavigationDialog.generator(.insertTone), .generator(.insertNoise), .textToSpeech, .silence].enumerated() {
            generate.performActionForItem(at: index)
            #expect(editor.navigation.dialog == dialog)
            editor.navigation.dialog = nil
        }
        #expect(menus.performShortcut(.generateTextToSpeech))
        #expect(editor.navigation.dialog == .textToSpeech)
        editor.navigation.dialog = nil
        #expect(replace.items.allSatisfy { !menus.validateMenuItem($0) })
        #expect(!menus.performShortcut(.seekForwardOneSecond))
        editor.insertSilence(seconds: 2)
        #expect(replace.items.allSatisfy(menus.validateMenuItem))
        menus.menuNeedsUpdate(navigate)
        let seek = try #require(forward.item(withTitle: "1 Second"))
        try #require(seek.isEnabled && menus.validateMenuItem(seek))
        forward.performActionForItem(at: forward.index(of: seek))
        #expect(editor.position == 44_100)
        #expect(menus.performShortcut(.seekForwardOneSecond))
        #expect(editor.position == 88_200)
        editor.select(10..<10)
        #expect(menus.unavailableReason(.previewCut, in: window) == CommandGuidance.select)
        #expect(menus.unavailableReason(.attenuateSpectralSelection, in: window)?.contains("spectrogram") == true)
        #expect(menus.unavailableReason(.recallSelection, in: window)?.contains("Store") == true)
        #expect(replace.items.allSatisfy { !menus.validateMenuItem($0) })
        #expect(!menus.validateMenuItem(previewCut))
        editor.select(0..<20)
        menus.menuNeedsUpdate(previews)
        #expect(previewCut.isEnabled && menus.validateMenuItem(previewCut))
        editor.process(name: "Busy") { clip in try Task.checkCancellation(); return clip }
        #expect(editor.isBusy)
        #expect(menus.unavailableReason(.previewCut, in: window)?.contains("processing") == true)
        #expect(!menus.validateMenuItem(previewCut) && !menus.performShortcut(.previewCut))
        #expect(replace.items.allSatisfy { !menus.validateMenuItem($0) })
        menus.menuNeedsUpdate(tool)
        // Preferences stay available while generation itself is busy.
        #expect(heading.isEnabled)
        #expect(generate.items.filter { !$0.isSeparatorItem && menus.validateMenuItem($0) }
            .compactMap { $0.representedObject as? String } == [EditorCommand.generatorSettings.rawValue])
        #expect(!menus.performShortcut(.generateTextToSpeech))
        #expect(!menus.performShortcut(.seekForwardOneSecond))
    }

    @Test func paneMenuAndWaveformContextFollowTheDocumentAndItsSelection() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let document = SoundDocument()
        let clip = try AudioClip.silence(frames: 16_000, sampleRate: 8000, channels: 1)
        // Attach audio to the active document so changes to the selection can exercise the same availability
        // rules in the pane menu and the waveform context menu.
        let editor = EditorSession(clip: clip, displayName: "Interview",
                                   speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        document.waveform = editor
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: window))
        defer { document.close() }
        let menus = ApplicationMenus(shortcuts: ShortcutStore(defaults: defaults), keyWindow: { window })
        menus.install()
        let analysis = try #require(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu)
        let toggle = try #require(analysis.item(withTitle: "Show Analysis Pane"))
        try #require(menus.validateMenuItem(toggle))
        analysis.performActionForItem(at: analysis.index(of: toggle))
        menus.menuNeedsUpdate(analysis)
        #expect(toggle.title == "Hide Analysis Pane" && toggle.representedObject as? String == EditorCommand.toggleAnalysisPane.rawValue)
        #expect(menus.performShortcut(.toggleAnalysisPane))
        menus.menuNeedsUpdate(analysis)
        #expect(toggle.title == "Show Analysis Pane" && !AnalysisWindows.paneIsOpen(document))

        let pointer = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let input = WaveformInput(frame: window.contentLayoutRect)
        input.session = editor
        window.contentView = input
        editor.select(20..<30)
        let context = try #require(input.menu(for: pointer))
        context.update()
        try inspectMenu(context)
        let similar = try #require(context.item(withTitle: EditorCommand.findSimilarSelection.title))
        let describe = try #require(context.item(withTitle: EditorCommand.describeAnalysisSelection.title))
        let captions = try #require(context.item(withTitle: EditorCommand.openAnalysisCaptions.title))
        let contextPane = try #require(context.item(withTitle: EditorCommand.toggleAnalysisPane.title))
        context.performActionForItem(at: context.index(of: contextPane))
        context.update()
        #expect(contextPane.title == "Hide Analysis Pane" && AnalysisWindows.paneIsOpen(document))
        context.performActionForItem(at: context.index(of: contextPane))
        #expect(describe.isEnabled && captions.isEnabled && !similar.isEnabled)
        editor.select(100..<6100)
        context.update()
        let mainSimilar = try #require(analysis.item(withTitle: similar.title))
        #expect(similar.isEnabled == menus.validateMenuItem(mainSimilar))
        #expect(similar.isEnabled)
        let findings = try #require(analysis.item(withTitle: "Findings"))
        let shortcuts = InterfaceShortcuts().menuActions(in: analysis, path: ["Analysis"])
        let openFindings = try #require(shortcuts.first { $0.target.title == "Analysis › Findings — Open Menu" })
        #expect(findings.isEnabled)
        editor.documentAllowsEdits = { false }
        context.update()
        #expect(!similar.isEnabled && !describe.isEnabled && !captions.isEnabled)
        #expect(!openFindings.perform() && !findings.isEnabled)
    }

    @Test func boundTrackContextCommandUsesTheClickedLaneAndKeepsTheEditingTarget() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("9", [.option, .command])
        try store.assign(chord, to: .findSimilarSelection)
        let router = InterfaceShortcuts()
        let document = TimelineDocument()
        let timeline = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        let clip = try AudioClip.silence(frames: 16_000, sampleRate: 8000, channels: 1)
        let asset = UUID(), other = TimelineTrack(name: "Empty")
        let speech = TimelineTrack(name: "Speech", regions: [.init(asset: asset, name: "Voice", start: 0, source: 0..<clip.frameCount)])
        timeline.load(.init(sampleRate: clip.sampleRate, tracks: [other, speech], assets: [asset: clip]))
        document.attach(timeline)
        defer { document.close() }
        timeline.selectTrack(other.id)
        timeline.selection = 1000..<6000
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let emptyLane = LaneResponder(session: timeline, track: other)
        let audioLane = LaneResponder(session: timeline, track: speech)
        window.contentView?.addSubview(emptyLane)
        window.contentView?.addSubview(audioLane)
        _ = window.makeFirstResponder(emptyLane)
        let pointer = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "9", charactersIgnoringModifiers: "9", isARepeat: false, keyCode: 25))
        for (lane, enabled) in [(emptyLane, false), (audioLane, true)] {
            let menu = try #require(lane.menu(for: pointer))
            let item = try #require(menu.item(withTitle: EditorCommand.findSimilarSelection.title))
            #expect(item.isEnabled == enabled)
            router.beginTracking(menu, owner: "Track", store: store)
            #expect(item.keyEquivalent == chord.menuKey)
            #expect(router.handle(event, store: store, keyWindow: window) { _ in
                Issue.record("A track menu shortcut fell through to the front document")
                return false
            })
            #expect(AnalysisWindows.paneIsOpen(document) == enabled)
        }
        let model = try #require(AnalysisWindows.openPaneModel(document))
        #expect(model.track == speech.id && model.method == .similar)
        #expect(timeline.selectedTracks == [other.id] && timeline.selection == 1000..<6000)
        model.cancel()
        await model.waitForOperation()
    }

}

@MainActor struct UpdateMenuTests {
    @Test func menuAndAssignedKeyCheckForUpdatesWithoutADocument() throws {
        let updater = MenuUpdateStub()
        try withInstalledMenus(updater) { menus, applicationMenu, store in
            let item = try #require(applicationMenu.item(withTitle: "Check for Updates…"))
            let action = try #require(item.action)
            let command = EditorCommand.checkForUpdates
            #expect(item.representedObject as? String == command.rawValue)
            #expect(store.shortcuts(for: command).isEmpty)
            let event = try assignFunctionKey("f17", to: command, in: store)
            let router = InterfaceShortcuts()

            #expect(menus.validateMenuItem(item))
            #expect(NSApp.sendAction(action, to: item.target, from: item))
            #expect(router.handle(event, store: store, keyWindow: nil))
            #expect(updater.checkCount == 2)

            // Sparkle can become busy after AppKit last validated the menu. Neither dispatch
            // route may start another check using that stale enabled state.
            updater.canCheckForUpdates = false
            #expect(!menus.validateMenuItem(item))
            _ = NSApp.sendAction(action, to: item.target, from: item)
            #expect(!router.handle(event, store: store, keyWindow: nil))
            #expect(updater.checkCount == 2)
        }
    }

    @Test func menuAndAssignedKeyToggleTheSameAutomaticCheckSetting() throws {
        let updater = MenuUpdateStub()
        try withInstalledMenus(updater) { menus, applicationMenu, store in
            let item = try #require(applicationMenu.item(withTitle: "Automatically Check for Updates"))
            let action = try #require(item.action)
            let command = EditorCommand.toggleAutomaticUpdates
            #expect(item.representedObject as? String == command.rawValue)
            #expect(store.shortcuts(for: command).isEmpty)
            let event = try assignFunctionKey("f18", to: command, in: store)

            #expect(menus.validateMenuItem(item) && item.state == .off)
            #expect(NSApp.sendAction(action, to: item.target, from: item))
            #expect(updater.automaticallyChecksForUpdates)
            #expect(menus.validateMenuItem(item) && item.state == .on)
            #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: nil))
            #expect(!updater.automaticallyChecksForUpdates)
            #expect(menus.validateMenuItem(item) && item.state == .off)
        }
    }

    @Test func menuAndCommandPaletteOmitUpdatesWithoutAnUpdater() throws {
        try withInstalledMenus(nil) { menus, applicationMenu, _ in
            for command in [EditorCommand.checkForUpdates, .toggleAutomaticUpdates] {
                #expect(applicationMenu.item(withTitle: command.title) == nil)
                #expect(!menus.paletteCommands.contains(command))
                #expect(!menus.performShortcut(command))
            }
        }
    }

    @Test func commandPaletteUsesTheUpdaterFromTheInstalledMenus() throws {
        let updater = MenuUpdateStub()
        try withInstalledMenus(updater) { menus, _, _ in
            let check = EditorCommand.checkForUpdates
            let automatic = EditorCommand.toggleAutomaticUpdates
            #expect(menus.paletteCommands.contains(check) && menus.paletteCommands.contains(automatic))
            #expect(menus.runPaletteCommand(check, in: nil))
            #expect(updater.checkCount == 1)
            #expect(menus.runPaletteCommand(automatic, in: nil))
            #expect(updater.automaticallyChecksForUpdates)
            updater.canCheckForUpdates = false
            #expect(!menus.canRunPaletteCommand(check, in: nil))
            #expect(!menus.runPaletteCommand(check, in: nil))
            #expect(updater.checkCount == 1)
        }
    }

    private func assignFunctionKey(_ key: String, to command: EditorCommand, in store: ShortcutStore) throws -> NSEvent {
        let chord = ShortcutChord(key)
        try store.assign(chord, to: command)
        let code = try #require(ShortcutChord.specialKeys.first { $0.name == chord.key }?.code)
        return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags, timestamp: 0,
            windowNumber: 0, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: code))
    }
}

@MainActor
func withInstalledMenus(
    _ updater: MenuUpdateStub?,
    perform: (ApplicationMenus, NSMenu, ShortcutStore) throws -> Void
) throws {
    // A background host can build the app menu without making a window key or sending a
    // system keyboard event. Restore its process-wide references for the other suites.
    let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
    defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
    let domain = "UpdateMenu." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = ShortcutStore(defaults: defaults)
    let menus = ApplicationMenus(shortcuts: store, softwareUpdater: updater, keyWindow: { nil })
    menus.install()
    let applicationMenu = try #require(NSApp.mainMenu?.items.first?.submenu)
    try perform(menus, applicationMenu, store)
}

@MainActor
final class MenuUpdateStub: UpdateControlling {
    var canCheckForUpdates = true
    var automaticallyChecksForUpdates = false
    private(set) var checkCount = 0

    func checkForUpdates() { checkCount += 1 }
}

extension EditorMenuLayoutTests {
    @Test func eachCommandHasOneVisibleMenuPathAndThePaletteUsesThatPath() throws {
        try withInstalledMenus(MenuUpdateStub()) { menus, _, _ in
            var paths = [EditorCommand: [String]]()
            func visit(_ menu: NSMenu, path: [String]) {
                for item in menu.items where !item.isAlternate && !item.isHidden {
                    if let child = item.submenu {
                        visit(child, path: path + [child.title])
                    } else if let id = item.representedObject as? String, let command = EditorCommand(rawValue: id) {
                        #expect(path.count <= 3)
                        paths[command, default: []].append(path.joined(separator: " → "))
                    }
                }
            }
            visit(try #require(NSApp.mainMenu), path: [])
            for command in EditorCommand.allCases {
                let menu = command.menuCommand
                #expect(paths[menu] == [menus.commandLocation(command)], "Check the visible path for \(command.title)")
                #expect(menus.paletteCommands.contains(command) == (menu == command && command != .runCommand))
            }
            #expect(menus.commandLocation(.cutAllTracks) == "Tracks → All Tracks")
            #expect(menus.commandLocation(.clipSettings) == "Tracks → Clips")
            #expect(menus.commandLocation(.reviewStagedEdits) == "Analysis → Staged Edits")
            #expect(menus.commandLocation(.previewCut) == "Transport")
            #expect(menus.commandLocation(.waveHighpass) == "Effects → Filters and EQ")
            #expect(menus.commandLocation(.trimSilence) == "Effects → Silence")
            #expect(EditorCommand.waveHighpass.helpTopic(menu: "Effects → Filters and EQ") == "more-effects")
            #expect(EditorCommand.processorLoudness.helpTopic(menu: "Effects → Volume and Fades") == "volume-filters-and-stereo-effects")
            #expect(EditorCommand.processorPitch.helpTopic(menu: "Effects → Time and Pitch") == "processing-effects")
        }
    }

    @Test func menuOnlyCommandsRetainTheIdentifiersInExistingKeyboardLayouts() throws {
        try withInstalledMenus(nil) { menus, _, store in
            let targets: [(EditorCommand, String)] = [
                (.mixAutomation, "Edit › Tracks"), (.timecodeReference, "View"), (.readSMPTE, "View"),
                (.commandMacros, "Edit › Macros"), (.floatEditorWindow, "Window")
            ]
            for (command, context) in targets {
                let old = ShortcutTarget(kind: "menu", context: context, name: command.title, action: "Choose")
                #expect(old.id == command.rawValue)
                #expect(menus.paletteCommands.contains(command))
                #expect(!menus.canRunPaletteCommand(command, in: nil))
                #expect(!menus.performShortcut(command))
            }
            let chord = ShortcutChord("f19")
            try store.assign(chord, to: .copySelectionToFile)
            #expect(EditorCommand.exportSelection.menuShortcuts(in: store).contains(chord))
            #expect(store.command(for: chord) == .copySelectionToFile)
            #expect(EditorCommand.exportSelection.shortcutTarget(in: store) == ShortcutTarget(.copySelectionToFile))
        }
    }

    @Test func runCommandAndAnExistingFloatBindingActOnTheInvokingWindow() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let document = SoundDocument()
        document.fileType = "com.microsoft.waveform-audio"
        document.makeWindowControllers()
        defer { document.close() }
        let window = try #require(document.windowControllers.first?.window)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { window })
        menus.install()
        window.level = .normal
        let chord = ShortcutChord("f19")
        let existing = ShortcutTarget(kind: "menu", context: "Window", name: "Float Editor Window", action: "Choose")
        try store.assign(chord, to: existing)
        let command = try #require(store.command(for: chord))
        let responder = WaveformInput(frame: .zero)
        let editor = try #require(document.session)
        responder.session = editor
        responder.shortcuts = store
        let key = try #require(ShortcutChord.specialKeys.first { $0.name == chord.key })
        func press(_ repeated: Bool) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
                charactersIgnoringModifiers: chord.menuKey, isARepeat: repeated, keyCode: key.code))
            responder.keyDown(with: event)
        }
        #expect(command == .floatEditorWindow)
        try press(false)
        #expect(window.level == .floating)
        try press(true)
        #expect(window.level == .floating)
        #expect(menus.runPaletteCommand(.floatEditorWindow, in: window))
        #expect(window.level == .normal)
        #expect(!menus.canRunPaletteCommand(.mixAutomation, in: window))
        #expect(menus.unavailableReason(.mixAutomation, in: window) == CommandGuidance.project)
        #expect(menus.unavailableReason(.readSMPTE, in: window) == CommandGuidance.audio)
    }
}

extension EditorMenuLayoutTests {
    /// Lay out NSMenuItemCell labels in a non-key window. Opening the
    /// tracking menu itself would take mouse and keyboard ownership away
    /// from the person working in the foreground.
    @Test func inspectMenuLabelsShortcutsAndSeparatorsInBothAppearances() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        try withInstalledMenus(MenuUpdateStub()) { _, _, _ in
            let bar = try #require(NSApp.mainMenu)
            let menus = bar.items.compactMap(\.submenu)
            let submenus = menus.flatMap { $0.items.compactMap(\.submenu) }
            for menu in menus + submenus where !menu.title.isEmpty && menu.title != "Services" {
                try inspectMenu(menu)
            }
        }
    }

    func inspectMenu(_ menu: NSMenu, suffix: String = "") throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let display = MenuPreview(menu: menu)
        let window = NSWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = display
        let group = menu.title == "Selection" ? (menu.supermenu?.title ?? "") + "-" : ""
        let title = group.lowercased() + menu.title.replacingOccurrences(of: " ", with: "-").lowercased() + suffix
        try captureQualityWindow(window, name: "menu-" + title, appearance: .aqua)
        try captureQualityWindow(window, name: "menu-" + title + "-dark", appearance: .darkAqua)
    }

    private final class MenuPreview: NSView {
        override var isFlipped: Bool { true }
        let cells: [NSMenuItemCell]
        init(menu: NSMenu) {
            cells = menu.items.filter { !$0.isHidden && !$0.isAlternate }.map { item in
                let cell = NSMenuItemCell(textCell: item.title)
                cell.menuItem = item
                cell.font = .menuFont(ofSize: 0)
                cell.isEnabled = item.isEnabled
                cell.calcSize()
                return cell
            }
            let width = cells.map { $0.cellSize.width }.max() ?? 160
            super.init(frame: NSRect(x: 0, y: 0, width: max(220, width + 100), height: CGFloat(max(1, cells.count)) * 23 + 8))
        }
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            for (index, cell) in cells.enumerated() {
                let box = NSRect(x: 6, y: CGFloat(index) * 23 + 4, width: bounds.width - 12, height: 23)
                guard let item = cell.menuItem else { continue }
                if item.isSeparatorItem {
                    cell.drawSeparatorItem(withFrame: box, in: self)
                    continue
                }
                // AppKit paints titles and key equivalents only in its
                // tracking window. Use the cell's font and title rect here.
                let style: [NSAttributedString.Key: Any] = [
                    .font: cell.font ?? NSFont.menuFont(ofSize: 0),
                    .foregroundColor: item.isEnabled ? NSColor.labelColor : NSColor.disabledControlTextColor
                ]
                let title = cell.titleRect(forBounds: box)
                (item.title as NSString).draw(at: title.origin, withAttributes: style)
                let shortcut: String
                if item.submenu != nil { shortcut = "›" }
                else if let scalar = item.keyEquivalent.unicodeScalars.first {
                    let key = ShortcutChord.specialKeys.first { $0.scalar == scalar.value }?.name ?? item.keyEquivalent
                    shortcut = ShortcutChord(key, ShortcutModifiers(item.keyEquivalentModifierMask)).label
                } else { continue }
                let x = box.maxX - 8 - (shortcut as NSString).size(withAttributes: style).width
                (shortcut as NSString).draw(at: .init(x: x, y: title.minY), withAttributes: style)
            }
        }
    }
}
