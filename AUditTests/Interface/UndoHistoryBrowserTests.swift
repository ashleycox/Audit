import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct UndoHistoryBrowserTests {
    @MainActor private struct Fixture {
        let domain = UUID().uuidString
        let defaults: UserDefaults
        let document = SoundDocument()
        let editor: EditorSession
        let browser: UndoHistoryBrowserModel
        let window: NSWindow

        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
            let audio = try Self.recording()
            let preferences = defaults
            document.fileType = "com.microsoft.waveform-audio"
            document.makeWaveformEditor = { _, _ in
                EditorSession(clip: audio, displayName: "Field recording", speech: speech, defaults: preferences, audio: SilentPlayback())
            }
            document.makeWindowControllers()
            editor = try #require(document.session)
            let manager = try #require(document.undoManager)
            manager.groupsByEvent = false
            editor.select(14_000..<29_000)
            manager.beginUndoGrouping()
            editor.perform(.mute)
            manager.endUndoGrouping()
            editor.select(42_000..<50_000)
            manager.beginUndoGrouping()
            editor.perform(.deleteSelection)
            manager.endUndoGrouping()
            browser = UndoHistoryBrowserModel(document: document, history: document.undoHistory,
                                              preview: HistoryPreview(player: SilentPlayback()))
            window = UndoHistoryWindows.makeWindow(browser)
        }

        func close() {
            window.close()
            document.close()
            defaults.removePersistentDomain(forName: domain)
        }

        static func recording() throws -> AudioClip {
            let left = (0..<96_000).map { frame in
                let time = Double(frame) / 8_000
                let envelope = 0.15 + pow(abs(sin(time * 0.85)), 5) * 0.65
                return Float(envelope * sin(time * 440))
            }
            let right = left.enumerated().map { index, sample in
                sample * Float(0.45 + sin(Double(index) / 15_000) * 0.3)
            }
            return try AudioClip(samples: [left, right], sampleRate: 8_000)
        }
    }

    @Test func savedUndoHistoryFocusBindingsReachTheSearchFieldAndFilteredEditsList() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let previous = ShortcutStore(defaults: fixture.defaults)
        // Write shortcuts using the former control identifiers before loading a fresh store. The local event
        // must resolve the migrated binding through today's history controls.
        let oldSearch = ShortcutTarget(kind: "control", context: UndoHistoryWindows.scope, name: "Search Edits", action: "Focus")
        let oldEdits = ShortcutTarget(kind: "control", context: UndoHistoryWindows.scope, name: "Outline", action: "Focus")
        try previous.assign(.init("b", .command), to: oldSearch)
        try previous.assign(.init("i", .command), to: oldEdits)
        let store = ShortcutStore(defaults: fixture.defaults)
        #expect(store.shortcuts(for: oldSearch).isEmpty)
        #expect(store.shortcuts(for: oldEdits).isEmpty)
        let router = InterfaceShortcuts()
        fixture.window.contentView?.layoutSubtreeIfNeeded()

        func press(_ character: String, code: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
            try #require(router.handle(event, store: store, keyWindow: fixture.window))
        }

        try press("b", code: 11)
        let search = try #require(fixture.window.firstResponder as? NSTextView)
        try captureQualityWindow(fixture.window, name: "history-shortcut-search", appearance: .aqua, includesTitlebar: true)
        search.insertText("starting", replacementRange: search.selectedRange())
        await Task.yield()
        #expect(fixture.browser.visibleEntries.count == 1)
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        try press("i", code: 34)
        #expect(fixture.window.firstResponder is NSTableView)
        fixture.window.setContentSize(.init(width: 740, height: 540))
        try captureQualityWindow(fixture.window, name: "history-shortcut-edits", appearance: .darkAqua, includesTitlebar: true)
    }

    @Test func filteringAndRestoringThroughTheWindowKeepLaterVersionsAsRedo() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let browser = fixture.browser
        let current = try #require(browser.history.currentID)
        let starting = try #require(browser.history.entries.first)
        let router = InterfaceShortcuts()
        let store = ShortcutStore(defaults: fixture.defaults)
        let restore = try #require(UndoHistoryWindows.shortcutTargets.first { $0.title.hasSuffix("Restore Version — Activate") })
        try store.assign(.init("b", .command), to: restore)

        func action(_ suffix: String) throws -> InterfaceShortcuts.Action {
            fixture.window.contentView?.layoutSubtreeIfNeeded()
            let target = try #require(UndoHistoryWindows.shortcutTargets.first { $0.title.hasSuffix(suffix) })
            let controls = router.controls(in: fixture.window)
            return try #require(controls.first { $0.target == target },
                                "Missing \(suffix). Found \(controls.map { ShortcutTarget(id: $0.target.id)?.title ?? $0.target.title }).")
        }

        _ = try action("Edits — Focus")
        _ = try action("Preview Start — Increase")
        #expect(try !action("Restore Version — Activate").perform())
        try #require(try action("Search Edits — Focus").perform())
        let search = try #require(fixture.window.firstResponder as? NSTextView)
        search.insertText("starting", replacementRange: search.selectedRange())
        await Task.yield()
        #expect(browser.visibleEntries.map(\.id) == [starting.id])
        #expect(browser.selectedID == starting.id)
        #expect(browser.history.currentID == current && fixture.editor.clip.frameCount == 88_000)
        try #require(try action("Show Current — Activate").perform())
        await Task.yield()
        #expect(browser.search.isEmpty && browser.selectedID == current)

        browser.selectedID = starting.id
        await Task.yield()
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil,
            characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        browser.history.documentIsSaving = true
        await Task.yield()
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        #expect(router.handle(event, store: store, keyWindow: fixture.window))
        #expect(browser.history.currentID == current)
        browser.history.documentIsSaving = false
        await Task.yield()
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        try #require(router.handle(event, store: store, keyWindow: fixture.window))
        #expect(browser.history.currentID == starting.id)
        #expect(fixture.editor.clip.frameCount == 96_000)
        #expect(fixture.document.undoManager?.canRedo == true)
        #expect(browser.stateLabel(at: 2, currentIndex: 0) == "Redo")
    }

    @Test func editMenuOffersHistoryForAnOpenEmptyDocumentWithoutADefaultBinding() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        // The menu test installs native application menus without assigning a keyboard equivalent. Restore
        // the process-wide state afterward because later tests can install their own menu set.
        let old = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = old }
        let store = ShortcutStore(defaults: fixture.defaults)
        let document = SoundDocument()
        document.fileType = "com.microsoft.waveform-audio"
        document.makeWaveformEditor = { clip, name in
            EditorSession(clip: clip, displayName: name, speech: fixture.editor.speech, defaults: fixture.defaults, audio: SilentPlayback())
        }
        document.makeWindowControllers()
        defer { document.close() }
        var front = document.windowControllers.first?.window
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { front })
        menus.install()
        let item = try #require(NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Undo History…"))
        #expect(item.representedObject as? String == EditorCommand.browseUndoHistory.rawValue)
        #expect(store.shortcuts(for: .browseUndoHistory).isEmpty)
        #expect(menus.validateMenuItem(item))
        #expect(document.session?.clip.frameCount == 0 && document.undoHistory.entries.count == 1)
        front = nil
        #expect(!menus.validateMenuItem(item))
    }

    @Test func openingACopyKeepsTheLiveDocumentAndItsSelectionUntouched() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let browser = fixture.browser
        let before = fixture.editor.selection
        let live = fixture.editor.clip.sampleIdentity
        let starting = try #require(browser.history.entries.first)
        browser.selectedID = starting.id
        #expect(browser.canOpenCopy)
        #expect(browser.difference?.summary.contains("+1 s") == true)
        let copy = try starting.snapshot.makeCopy(named: "audit-demo")
        defer { copy.close() }
        let editor = try #require((copy as? SoundDocument)?.session)
        #expect(editor.clip.frameCount == 96_000)
        #expect(editor.selection == starting.snapshot.historySelection)
        #expect(fixture.editor.clip.sampleIdentity == live && fixture.editor.selection == before)
        #expect(copy.fileURL == nil && copy.windowControllers.allSatisfy { $0.window?.isVisible != true })
    }

    @Test func renderWaveformAndProjectHistoryOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let fixture = try Fixture()
        defer { fixture.close() }
        let muted = try #require(fixture.browser.history.entries.dropFirst().first)
        try #require(!muted.snapshot.historySelection.isEmpty)
        fixture.browser.selectedID = muted.id
        try await render(fixture.window, name: "waveform-history", graph: "Waveform overview", graphValue: "2 channels")
        fixture.browser.showCurrent()
        fixture.window.setContentSize(.init(width: 740, height: 540))
        await Task.yield()
        try captureQualityWindow(fixture.window, name: "waveform-history-current", appearance: .darkAqua)
        fixture.browser.search = "Unmatched edit name"
        await Task.yield()
        try captureQualityWindow(fixture.window, name: "waveform-history-no-results", appearance: .aqua)

        let document = TimelineDocument()
        document.fileType = SoundDocument.projectType
        let timeline = TimelineSession(speech: fixture.editor.speech, defaults: fixture.defaults, transport: SilentTimelinePlayback())
        let clip = try Fixture.recording()
        let media = UUID()
        let voice = TimelineTrack(name: "Narration", regions: [
            .init(asset: media, name: "Intro", start: 0, source: 0..<50_000),
            .init(asset: media, name: "Interview", start: 57_000, source: 0..<35_000)
        ])
        let bed = TimelineTrack(name: "Room tone", regions: [
            .init(asset: media, name: "Room tone", start: 10_000, source: 0..<56_000)
        ])
        timeline.load(.init(sampleRate: clip.sampleRate, tracks: [voice, bed], assets: [media: clip]))
        document.attach(timeline)
        defer { document.close() }
        let manager = try #require(document.undoManager)
        manager.groupsByEvent = false
        var project = timeline.project
        project.tracks[1].muted = true
        manager.beginUndoGrouping()
        try #require(timeline.commit(project, action: "Mute Tracks"))
        manager.endUndoGrouping()
        let browser = UndoHistoryBrowserModel(document: document, history: document.undoHistory, preview: HistoryPreview(player: SilentPlayback()))
        browser.selectedID = browser.history.entries.first?.id
        let window = UndoHistoryWindows.makeWindow(browser)
        defer { window.close() }
        try await render(window, name: "project-history", graph: "Track and clip overview", graphValue: "2 tracks")
    }

    private func render(_ window: NSWindow, name: String, graph: String, graphValue: String) async throws {
        let view = try #require(window.contentView)
        let sizes = [NSSize(width: 740, height: 540), NSSize(width: 920, height: 640), NSSize(width: 1360, height: 850)]
        func overviews(in root: AnyObject) -> [String] {
            var visited: [ObjectIdentifier: AnyObject] = [:]
            func collect(_ element: AnyObject) -> [String] {
                let identifier = ObjectIdentifier(element)
                guard visited[identifier] == nil else { return [] }
                visited[identifier] = element
                if AUditControlString(element, "AXIdentifier") == "history.overview" {
                    let labels = ["AXDescription", "AXTitle"].map { AUditControlString(element, $0) }
                    let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
                    let value = (element as? NSObject).flatMap {
                        $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? String : nil
                    } ?? AUditControlString(element, "AXValue")
                    return [labels.joined(separator: " ") + " " + value]
                }
                return AUditControlChildren(element).flatMap { collect($0 as AnyObject) }
            }
            return collect(root)
        }
        for size in sizes {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.setContentSize(size)
                window.appearance = NSAppearance(named: appearance)
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                var plots: [String]
                repeat {
                    await Task.yield()
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    plots = overviews(in: view)
                } while plots.filter({ $0.contains(graphValue) }).count < 2 && ContinuousClock.now < deadline
                try captureQualityWindow(window, name: "\(name)-\(Int(size.width))-\(appearance.rawValue)", appearance: appearance, includesTitlebar: true)
                #expect(view.bounds.size == size)
                #expect(plots.filter { $0.contains(graph) && $0.contains(graphValue) }.count >= 2, "Overview accessibility: \(plots)")
            }
        }
    }
}
