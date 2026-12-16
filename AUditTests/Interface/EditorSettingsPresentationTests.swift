import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct EditorSettingsPresentationTests {
    @Test func savedLayoutsRoundTripNumericAndMarkerPreferencesAndRestoreEarlierFiles() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "openingZoomCustom")
        defaults.set(1.125, forKey: "openingZoomSeconds")
        defaults.set(3, forKey: "markerWidth")
        defaults.set("amber", forKey: "finishMarkerColour")
        let data = try JSONEncoder().encode(WaveformWindowLayout(defaults: defaults))
        defaults.removePersistentDomain(forName: suite)
        try JSONDecoder().decode(WaveformWindowLayout.self, from: data).apply(to: defaults)
        #expect(defaults.bool(forKey: "openingZoomCustom") && defaults.double(forKey: "openingZoomSeconds") == 1.125)
        #expect(defaults.integer(forKey: "markerWidth") == 3 && defaults.string(forKey: "finishMarkerColour") == "amber")
        // An older layout only carries the shared marker color and overview flag. Loading it should apply
        // those choices and clear newer overrides that were absent from the saved layout.
        let earlier = Data(#"{"preferences":{"markerColour":"jade","showOverview":"false"}}"#.utf8)
        try JSONDecoder().decode(WaveformWindowLayout.self, from: earlier).apply(to: defaults)
        #expect(defaults.string(forKey: "markerColour") == "jade" && !defaults.bool(forKey: "showOverview"))
        #expect(defaults.object(forKey: "markerWidth") == nil && !defaults.bool(forKey: "openingZoomCustom"))
    }

    @Test func expandedEditingControlsAppearInTheShortcutCatalogue() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("editing", forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        window.setContentSize(.init(width: 1000, height: 720))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: window)
        func hasTarget(_ name: String) -> Bool {
            let verbs = ["Activate", "Focus", "Show Menu", "Open Menu"]
            return verbs.contains { verb in
                let target = ShortcutTarget(kind: "control", context: "AUdit Settings", name: name, action: verb)
                return controls.contains { $0.target == target }
            }
        }
        #expect(hasTarget("editing.selectAllTracksOnOpen"))
        #expect(hasTarget("snapSearchMS"))
        #expect(hasTarget("snapReference"))
        #expect(hasTarget(NavigationDistance.fineEdge.unitKey))
        #expect(hasTarget(NavigationDistance.fineEdge.key(.interval)))
        #expect(hasTarget(NavigationDistance.coarseEdge.key(.percent)))
    }

    @Test func fineNudgeSettingsSearchShowsTheDurationAndItsUnits() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entries = SettingEntry.catalogue(in: defaults)
        let store = ShortcutStore(defaults: defaults)
        let distance = NavigationDistance.fineEdge
        let unit = try #require(entries.first { $0.key == distance.unitKey })
        let interval = try #require(entries.first { $0.key == distance.key(.interval) })
        // Use a nondefault interval so catalogue summaries must read the current stored value as well as the
        // selected unit.
        defaults.set(NudgeInterval.minute.rawValue, forKey: interval.key)
        #expect(unit.summary(in: defaults, shortcuts: store)?.contains("Time interval") == true)
        #expect(interval.summary(in: defaults, shortcuts: store)?.contains("1 minute") == true)
        defaults.set(4, forKey: distance.key(.percent))
        #expect(unit.summary(in: defaults, shortcuts: store)?.contains("Percent of view") == true)
    }

    @Test func differentMarkerStylesRenderAtTheMinimumWaveformSize() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("amber", forKey: "markerColour")
        defaults.set("blue", forKey: "finishMarkerColour")
        defaults.set(4, forKey: "markerWidth")
        defaults.set(64, forKey: "overviewHeight")
        let samples: [Float] = (0..<1800).map { frame in
            let time = Double(frame)
            let amplitude = 0.15 + 0.6 * abs(sin(time / 147))
            return Float(sin(time * 0.21) * amplitude)
        }
        let clip = try AudioClip(samples: [samples], sampleRate: 1000)
        let session = EditorSession(clip: clip, displayName: "Waveform appearance", defaults: defaults)
        defer { session.close() }
        session.select(450..<1350)
        session.perform(.nudgeStartLater)
        session.perform(.snapBothBracketsToZeroCrossings)
        await session.awaitRecordingEdit()
        #expect(session.selection == 464..<1347)
        let view = EditorView(session: session).background(Color(nsColor: .windowBackgroundColor)).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let preview = ProcessInfo.processInfo.environment["AUDIT_EDITOR_PREVIEWS"].map { URL(filePath: $0) }
        for (size, appearance) in [(NSSize(width: 420, height: 320), NSAppearance.Name.darkAqua),
                                   (.init(width: 1000, height: 580), .aqua),
                                   (.init(width: 1440, height: 900), .darkAqua)] {
            window.setContentSize(size)
            window.appearance = NSAppearance(named: appearance)
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            // Waiting for the measurement signals also lets the asynchronous drawings reach the hosting view.
            let deadline = ContinuousClock.now + .seconds(5)
            var ready = false
            while !ready && ContinuousClock.now < deadline {
                await Task.yield()
                content.layoutSubtreeIfNeeded()
                ready = completedWaveforms(in: content) == 2
            }
            #expect(ready)
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            #expect(data.count > 1000)
            if let preview { try data.write(to: preview.appending(path: "waveform-\(Int(size.width)).png")) }
        }

        if let preview {
            defaults.set(true, forKey: "snapMarkersToZero")
            defaults.set(false, forKey: "cutPreviewLinked")
            for pane in [SettingsPane.editing, .transport, .accessibility, .display] {
                defaults.set(pane.rawValue, forKey: "lastSettingsPane")
                let settings = SettingsWindowController(defaults: defaults)
                let panel = try #require(settings.window)
                defer { panel.close() }
                for (name, size, appearance) in [
                    ("compact", NSSize(width: 760, height: 400), NSAppearance.Name.darkAqua),
                    ("standard", NSSize(width: 900, height: 620), .aqua),
                    ("large", NSSize(width: 1280, height: 960), .darkAqua)
                ] {
                    panel.setContentSize(size)
                    panel.appearance = NSAppearance(named: appearance)
                    let view = try #require(panel.contentView)
                    view.layoutSubtreeIfNeeded()
                    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    let image = try #require(bitmap.representation(using: .png, properties: [:]))
                    try image.write(to: preview.appending(path: pane.rawValue + "-" + name + ".png"))
                    if pane == .editing, name == "compact" {
                        let scroll = try #require(settingsFormScrollView(in: view))
                        let offscreen = scroll.contentView
                        let original = offscreen.bounds.origin
                        let offset: CGFloat = scroll.documentView?.isFlipped == true ? 155 : -155
                        offscreen.scroll(to: NSPoint(x: original.x, y: original.y + offset))
                        scroll.reflectScrolledClipView(offscreen)
                        view.layoutSubtreeIfNeeded()
                        let revealed = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                        view.cacheDisplay(in: view.bounds, to: revealed)
                        let scrolled = try #require(revealed.representation(using: .png, properties: [:]))
                        try scrolled.write(to: preview.appending(path: "editing-compact-fine-nudge.png"))
                        offscreen.scroll(to: original)
                        scroll.reflectScrolledClipView(offscreen)
                    }
                }
            }
        }
    }

    private func settingsFormScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.bounds.width > 300 { return scroll }
        for child in view.subviews {
            if let scroll = settingsFormScrollView(in: child) { return scroll }
        }
        return nil
    }

    private func completedWaveforms(in root: NSView) -> Int {
        if let waveform = root as? WaveformInput,
           let children = waveform.accessibilityChildren() as? [NSAccessibilityElement],
           children.contains(where: { ($0.accessibilityValue() as? String)?.hasPrefix("First sample above") == true }) {
            return 1
        }
        return root.subviews.reduce(0) { $0 + completedWaveforms(in: $1) }
    }
}

extension EditorSettingsPresentationTests {
    @Test func savedProjectLayoutAndRestoreVisibleControlsLeaveOtherProjectsAlone() throws {
        let suite = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        app.set(false, forKey: "showEditorTransport")
        app.set(false, forKey: "trackHeader.mute")
        app.set(false, forKey: "showSelectionControls")
        app.set("hidden", forKey: "transportLayout")
        app.set(true, forKey: WaveformWindowLayout.overview)
        app.set(true, forKey: WaveformWindowLayout.inspector)
        let a = ProjectPreferences(application: app, suite: suite)
        let session = TimelineSession(preferences: a)
        session.load(TimelineProject())
        let layout = WaveformWindowLayout(defaults: a.defaults)
        app.set(true, forKey: "showEditorTransport")
        app.set(true, forKey: "trackHeader.mute")
        app.set(false, forKey: WaveformWindowLayout.inspector)
        layout.apply(to: a.defaults)
        let payload = try #require(session.project.preferences)
        let b = ProjectPreferences(application: app, suite: suite)
        let second = TimelineSession(preferences: b)
        second.load(TimelineProject())
        #expect(b.defaults.bool(forKey: "trackHeader.mute"))
        #expect(b.defaults.bool(forKey: "showEditorTransport"))
        #expect(!b.defaults.bool(forKey: WaveformWindowLayout.inspector))
        let reopened = ProjectPreferences(application: app, suite: suite)
        let editor = TimelineSession(preferences: reopened)
        var saved = TimelineProject()
        saved.preferences = payload
        editor.load(saved)
        #expect(!editor.defaults.bool(forKey: "trackHeader.mute"))
        #expect(!editor.defaults.bool(forKey: "showEditorTransport"))
        #expect(editor.defaults.bool(forKey: WaveformWindowLayout.inspector))
        #expect(ShortcutPreset.factory.bindings[EditorCommand.restoreVisibleControls.rawValue]?.count == 1)
        #expect(editor.canPerform(.restoreVisibleControls))
        editor.perform(.restoreVisibleControls)
        #expect(editor.defaults.bool(forKey: "trackHeader.mute"))
        #expect(editor.defaults.bool(forKey: "showEditorTransport"))
        #expect(editor.defaults.string(forKey: "transportLayout") == "bottom")
        #expect(editor.trackHeadersVisible && editor.panels.overview)
        #expect(!b.defaults.bool(forKey: "showSelectionControls"))
        #expect(app.string(forKey: "transportLayout") == "hidden")
    }

    @Test func anOversizeLayoutFitsTheCurrentScreen() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 700, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let screen = try #require(window.screen ?? NSScreen.main)
        var layout = WaveformWindowLayout(defaults: defaults)
        layout.size = .init(width: 12_000, height: 8_000)
        layout.apply(to: defaults, window: window)
        #expect(screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(window.frame))
        #expect(!window.isVisible)
    }
}

extension EditorSettingsPresentationTests {
    @Test func selectionEntryShowsItsClockAndRetainsOneFrameOnApply() async throws {
        var saved: Range<Int>?
        let form = NavigationFields(rate: 44_100, frameCount: 441_000, origin: "Project", clock: ProgrammeTimecode(),
                                    entry: .selection(44_100..<44_101) { saved = $0 }, onClose: {})
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(form))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        try captureQualityWindow(window, name: "selection-time", appearance: .aqua)
        try captureQualityWindow(window, name: "selection-time-dark", appearance: .darkAqua)
        let go = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.contains("Apply — Activate") })
        #expect(go.perform())
        #expect(saved == 44_100..<44_101)
    }
}

extension EditorSettingsPresentationTests {
    @Test func aSingleSampleSurvivesEveryPositionDisplayAcrossMidnight() {
        let clock = ProgrammeTimecode(rate: .ntscDrop, origin: ProgrammeTimecode.Rate.ntscDrop.day - 1)
        let first = 44_100 * 60 * 60 * 25 + 61
        for original in [first, first + 1] {
            var position = FramePosition(original, rate: 44_100, clock: clock)
            for unit in [FramePosition.Unit.picture, .seconds, .time, .frames] {
                position.convert(to: unit)
                #expect(position.unit == unit)
                #expect(position.exact == original)
            }
            #expect(position.text == String(original))
        }
    }

    @Test func offsetsAreRelativeToOneOriginalBoundary() {
        var field = FramePosition(44_101, rate: 44_100)
        field.edit("+5")
        #expect(field.exact == 44_106)
        field.edit("−1s")
        #expect(field.exact == 1)
        field.edit("1:02:03")
        #expect(field.exact == 3_723 * 44_100)
        field.edit("-0:01")
        #expect(field.exact == 1)
        field.convert(to: .time)
        field.edit("60f")
        #expect(field.exact == 60)
        let clock = ProgrammeTimecode(rate: .pal, origin: 25)
        field = FramePosition(0, rate: 48_000, clock: clock)
        field.edit("00:00:02:00")
        #expect(field.exact == 48_000)
    }

    @Test func invalidDraftDoesNotChangeUnitOrTrapAtAnIntegerLimit() {
        for value in ["4oops5s", "3.5.1s", "1:−0", "--1", "+-4", "0:62", "1:60:00", "-2", "NaNs", "00:00:00:01", "0:", "s", "1:2;3"] {
            var field = FramePosition(1, rate: 44_100)
            field.edit(value)
            field.convert(to: .seconds)
            #expect(field.text == value && field.exact == nil && field.unit == .frames)
        }
        #expect(FramePosition(Int.max, rate: 44_100).parse("+1") == nil)
        #expect(FramePosition(0, rate: .nan).parse("1") == nil)
    }
}

extension EditorSettingsPresentationTests {
    @Test func independentProjectToolbarsRoundTripWithoutSynchronisingWindows() throws {
        // Give AppKit real document widths. A zero-width fixture cannot
        // accommodate even the title margins of a unified toolbar.
        let windows = [420, 1000].map { width in
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 320),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "audit-demo.audit"
            window.isReleasedWhenClosed = false
            return window
        }
        defer { for window in windows { window.close() } }
        let bars = windows.map { DocumentToolbar(window: $0, waveform: false) }
        let first = try #require(windows[0].toolbar)
        let second = try #require(windows[1].toolbar)
        #expect(!first.autosavesConfiguration && first.identifier != second.identifier)
        let before = second.itemIdentifiers
        let items = [EditorCommand.copy.rawValue, "unsupported", EditorCommand.copy.rawValue, EditorCommand.paste.rawValue]
        bars[0].restore(try JSONEncoder().encode(items))
        #expect(first.itemIdentifiers.map(\.rawValue) == [EditorCommand.copy.rawValue, EditorCommand.paste.rawValue])
        #expect(second.itemIdentifiers == before)
        bars[0].restore(nil)
        #expect(first.itemIdentifiers == before)
    }

    @Test func waveformExampleUsesTheOwningColourAndBracketDefaults() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("amber", forKey: "finishMarkerColour")
        defaults.set(3, forKey: "markerWidth")
        let form = Form { WaveformAppearanceSettings(showing: true) }
            .formStyle(.grouped).defaultAppStorage(defaults)
        try inspectEditSheet(form, "waveform-colours", 526, 420)
        defaults.set(true, forKey: EditorDisplay.Key.strongGuides)
        try inspectEditSheet(form, "bracket-contrast", 540, 420)
        #expect(defaults.string(forKey: "finishMarkerColour") == "amber")
        #expect(defaults.integer(forKey: "markerWidth") == 3)
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        controller.navigation.show(.display)
        window.setContentSize(.init(width: 900, height: 552))
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try #require(window.contentView)
        let scroll = try #require(settingsFormScrollView(in: root))
        let content = try #require(scroll.documentView)
        scroll.contentView.scroll(to: .init(x: 0, y: content.isFlipped ? max(0, content.frame.height - scroll.contentView.bounds.height) : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try captureQualityWindow(window, name: "saved-layouts", appearance: .aqua)
        try captureQualityWindow(window, name: "saved-layouts-dark", appearance: .darkAqua)
    }
}
