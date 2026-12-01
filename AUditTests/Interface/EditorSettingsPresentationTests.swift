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
