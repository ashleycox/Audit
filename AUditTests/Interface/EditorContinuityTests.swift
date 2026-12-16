import AppKit
import SwiftUI
import Testing
@testable import AUdit

/// Keep the application menu pointing at a different editor. This exposes
/// dispatch through a global window even when local validation was correct.
@MainActor struct EditorContinuityTests {
    typealias Sound = EverydayWorkflowTests.Sound

    private func withMenus(_ sound: Sound, _ body: (ApplicationMenus) throws -> Void) rethrows {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let menus = ApplicationMenus(shortcuts: sound.store, keyWindow: { sound.window })
        menus.install()
        try body(menus)
    }

    /// Walk real AppKit menus and all customisable toolbar items, including
    /// items the current toolbar configuration leaves out. Never dispatch
    /// enabled commands here, as they can open panels or use live devices.
    private func compareCommands(_ sound: Sound, menus: ApplicationMenus, state: String) throws {
        @MainActor func items(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { item in
                if let child = item.submenu { return items(child) }
                return [item]
            }
        }
        let bar = try #require(NSApp.mainMenu)
        var enabled = [EditorCommand: Bool]()
        for item in items(bar) {
            guard let raw = item.representedObject as? String, let command = EditorCommand(rawValue: raw),
                  item.target === menus else { continue }
            let available = menus.validateMenuItem(item)
            enabled[command] = available
            #expect((menus.shortcutItem(for: command) != nil) == available, "Shortcut \(raw), \(state)")
            #expect(menus.canRunPaletteCommand(command, in: sound.window) == available, "Palette \(raw), \(state)")
        }
        for command in EditorCommand.allCases where menus.offers(command) {
            #expect(enabled[command.menuCommand] != nil, "Missing \(command), \(state)")
        }
        let toolbar = try #require(sound.window.toolbar)
        let owner = try #require(toolbar.delegate as? DocumentToolbar)
        for id in Set(owner.toolbarAllowedItemIdentifiers(toolbar)) {
            guard let command = EditorCommand(rawValue: id.rawValue) else { continue }
            let item = try #require(owner.toolbar(toolbar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: false))
            #expect(owner.validateToolbarItem(item) == enabled[command], "Toolbar \(command), \(state)")
        }
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: sound.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        if let timeline = sound.document.timelineSession {
            // Selection items act on the marked range. Commands targeting
            // a clicked track deliberately use that lane's own lock state.
            for track in timeline.project.tracks {
                let lane = LaneResponder(session: timeline, track: track)
                let context = try #require(lane.menu(for: click))
                for item in items(context) where item.target === lane {
                    if let command = EditorCommand.contextMenuCommand(for: item) {
                        #expect(item.isEnabled == timeline.canPerformTrackMenuCommand(command, trackID: track.id))
                    } else if let raw = item.representedObject as? String, let command = EditorCommand(rawValue: raw),
                              item.menu !== context || command == .previewCut {
                        #expect(item.isEnabled == enabled[command], "Track selection \(command), \(state)")
                    }
                }
            }
            return
        }
        let input = try Sound.waveform(in: sound.window)
        try #require(input.session === sound.editor)
        input.shortcuts = sound.store
        try #require(sound.window.makeFirstResponder(input))
        let menu = try #require(input.menu(for: click))
        for item in items(menu) {
            guard item.target === input, let raw = item.representedObject as? String,
                  let command = EditorCommand(rawValue: raw) else { continue }
            #expect(input.validateMenuItem(item) == enabled[command.menuCommand], "Waveform \(command), \(state)")
        }
    }

    @Test func menusShortcutsToolbarAndContextFollowDocumentTransitions() throws {
        let sound = try Sound()
        defer { sound.close() }
        try withMenus(sound) { menus in
            try compareCommands(sound, menus: menus, state: "waveform")
            sound.editor.select(1..<4)
            try compareCommands(sound, menus: menus, state: "selection")
            let allows = sound.editor.documentAllowsEdits
            sound.editor.documentAllowsEdits = { false }
            try compareCommands(sound, menus: menus, state: "busy waveform")
            sound.editor.documentAllowsEdits = allows
            let oldToolbar = try #require(sound.window.toolbar)
            let previous = try #require(oldToolbar.delegate as? DocumentToolbar)
            let oldCut = try #require(previous.toolbar(oldToolbar, itemForItemIdentifier: .init(EditorCommand.cut.rawValue),
                                                        willBeInsertedIntoToolbar: false))
            try #require(menus.performShortcut(.addMonoTrack))
            let timeline = try #require(sound.document.timelineSession)
            #expect(!previous.validateToolbarItem(oldCut))
            try compareCommands(sound, menus: menus, state: "tracks")
            let file = try #require(NSApp.mainMenu?.item(withTitle: "File")?.submenu)
            file.update()
            try EditorMenuLayoutTests().inspectMenu(file, suffix: "-layered")
            let selected = try #require(timeline.selectedTrack)
            timeline.updateTrack(selected.id, action: "Lock track") { $0.locked = true }
            try compareCommands(sound, menus: menus, state: "locked track")
            sound.manager.undo()
            timeline.busy = true
            try compareCommands(sound, menus: menus, state: "busy tracks")
            timeline.busy = false
            timeline.captureStarting = true
            try compareCommands(sound, menus: menus, state: "capture start")
            timeline.captureStarting = false
            sound.manager.undo()
            try #require(sound.document.session === sound.editor)
            try compareCommands(sound, menus: menus, state: "undo")
        }
    }

    @Test func toolbarAndShortcutsEditTheFocusedFieldWithoutTouchingAudio() throws {
        let sound = try Sound()
        defer { sound.close() }
        try withMenus(sound) { menus in
            let field = NSTextField(string: "Take 12")
            field.frame = .init(x: 5, y: 5, width: 140, height: 28)
            // A native field editor needs an AppKit container. Keep the
            // document controller and its actual toolbar installed.
            let original = sound.window.contentViewController
            let container = NSViewController()
            container.view = NSView(frame: .init(x: 0, y: 0, width: 480, height: 320))
            container.view.addSubview(field)
            sound.window.contentViewController = container
            defer { sound.window.contentViewController = original }
            try #require(sound.window.makeFirstResponder(field))
            let text = try #require(sound.window.firstResponder as? NSTextView)
            text.enabledTextCheckingTypes = 0
            text.setSelectedRange(.init(location: 4, length: 0))
            #expect(menus.shortcutItem(for: .cut) == nil)
            #expect(menus.shortcutItem(for: .copy) == nil)
            #expect(!menus.performShortcut(.addMonoTrack))
            let toolbar = try #require(sound.window.toolbar)
            let owner = try #require(toolbar.delegate as? DocumentToolbar)
            let cut = try #require(owner.toolbar(toolbar, itemForItemIdentifier: .init(EditorCommand.cut.rawValue),
                                                  willBeInsertedIntoToolbar: false))
            #expect(!owner.validateToolbarItem(cut))
            text.setSelectedRange(.init(location: 0, length: 4))
            #expect(owner.validateToolbarItem(cut))
            #expect(menus.canRunPaletteCommand(.copy, in: sound.window))
            #expect(menus.performShortcut(.selectAll))
            #expect(text.selectedRange() == NSRange(location: 0, length: 7))
            #expect(sound.document.session === sound.editor && !sound.manager.canUndo)
        }
    }

    @Test func trackSettingsWithoutEditsMakesNoUndoEntry() throws {
        let sound = try Sound()
        defer { sound.close() }
        let session = try #require(sound.document.presentTimeline())
        let track = try #require(session.project.tracks.first)
        let version = session.revision
        let view = TrackInspector(session: session, track: track).defaultAppStorage(sound.defaults)
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        sheet.setContentSize(NSSize(width: 500, height: 660))
        sheet.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: sheet)
        let done = try #require(controls.first { $0.target.title.contains(" › Done — Activate") })
        try #require(done.perform())
        #expect(session.revision == version)
        session.finishTrackPresentation?()
        #expect(sound.document.session === sound.editor && !sound.manager.canUndo)
    }

    @Test func waveformArmingRequiresAConfiguredAndMappedRoute() throws {
        let sound = try Sound()
        defer { sound.close() }
        try withMenus(sound) { menus in
            let defaults = sound.defaults
            @MainActor func unavailable() {
                #expect(sound.document.canPerformTrackCommand(.armTracks) == false)
                #expect(!menus.performShortcut(.armTracks))
                #expect(!menus.runPaletteCommand(.armTracks, in: sound.window))
                #expect(sound.document.session === sound.editor)
                #expect(!sound.manager.canUndo)
            }
            unavailable()
            let input = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
            defaults.set(try JSONEncoder().encode(input), forKey: "recordingInput")
            defaults.set(true, forKey: "projectRecordingOwnInput")
            unavailable()
            for bad in [RecordingRoute(source: .role(UUID()), firstChannel: 0, channels: 1),
                        RecordingRoute(source: .system, firstChannel: -1, channels: 2)] {
                defaults.set(try JSONEncoder().encode(bad), forKey: "projectRecordingInput")
                unavailable()
            }
            defaults.set(false, forKey: "projectRecordingOwnInput")
            try #require(menus.performShortcut(.armTracks))
            let track = try #require(sound.document.timelineSession?.selectedTrack)
            #expect(track.armed && track.input == input)
        }
    }

    @Test func paletteChangesOnlyTheWindowThatInvokedIt() throws {
        let first = try Sound()
        defer { first.close() }
        let second = try Sound()
        defer { second.close() }
        withMenus(first) { menus in
            #expect(menus.runPaletteCommand(.addStereoTrack, in: second.window))
            #expect(first.document.session === first.editor)
            #expect(second.document.timelineSession?.project.tracks.count == 2)
            #expect(menus.paletteTitle(.saveDocument, in: second.window) == "Save Mix")
            #expect(menus.paletteTitle(.saveAs, in: second.window) == "Save Mix or Project As…")
            #expect(menus.paletteTitle(.saveAs, in: first.window) == "Save As…")
        }
    }

    @Test func cancelledFirstImportRestoresAudioSelectionFocusAndUndo() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let window = try #require(sound.window as? DocumentWindow)
        window.applyInitialFocus(in: sound.defaults)
        sound.editor.select(1..<4)
        sound.document.importIntoSound([sound.file], replacing: false)
        let session = try #require(sound.document.timelineSession)
        let worker = try #require(session.operation)
        worker.cancel()
        await worker.value
        #expect(sound.document.session === sound.editor)
        #expect(sound.editor.selection == 1..<4)
        #expect(sound.editor.notices.latest == nil)
        #expect(!sound.document.needsProjectDestination && !sound.manager.canUndo)
        #expect((window.firstResponder as? WaveformInput)?.session === sound.editor)
        #expect(!window.isVisible)
    }

    @Test func cancelledInitialSplitCanRetryUsingTheNewTrackIdentity() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let ledger = ActivityLedger.shared
        defer { ledger.clear(ledger.entries(for: sound.document)) }
        sound.document.performTrackCommand(.splitTrackToMono)
        let first = try #require(sound.document.timelineSession)
        let operation = try #require(first.operation)
        operation.cancel()
        await operation.value
        try #require(sound.document.session === sound.editor && !sound.manager.canUndo)
        let cancelled = try #require(ledger.entries(for: sound.document).first)
        #expect(cancelled.state == .cancelled)
        cancelled.retry()
        let second = try #require(sound.document.timelineSession)
        #expect(second !== first)
        let retry = try #require(second.operation)
        await retry.value
        #expect(second.project.tracks.map(\.format) == [.mono, .mono])
        #expect(second.duration == sound.left.count)
        #expect(!cancelled.canRetry)
    }

    @Test func failedFirstImportCanRetryFromTheUnchangedWaveform() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let missing = sound.folder.appending(path: "restored.wav")
        sound.document.importIntoSound([missing], replacing: false)
        let first = try #require(sound.document.timelineSession?.operation)
        await first.value
        try #require(sound.document.session === sound.editor)
        let ledger = ActivityLedger.shared
        defer { ledger.clear(ledger.entries(for: sound.document)) }
        let issue = try #require(ledger.entries(for: sound.document).first)
        #expect(issue.canRetry && issue.state == .failed)
        #expect(sound.editor.notices.latest?.contains(issue.message) == true)
        try FileManager.default.copyItem(at: sound.file, to: missing)
        issue.retry()
        let retry = try #require(sound.document.timelineSession?.operation)
        await retry.value
        #expect(sound.document.timelineSession?.project.tracks.count == 2)
        #expect(!issue.canRetry)
    }

    @Test func savingIsUnavailableUntilCaptureAndThePreviousWriteFinish() throws {
        let document = TimelineDocument()
        defer { document.close() }
        let session = TimelineSession()
        document.attach(session)
        #expect(document.canSaveAudioDocument)
        session.captureStarting = true
        #expect(!document.canSaveAudioDocument)
        session.captureStarting = false
        session.finishingRecording = true
        #expect(!document.canSaveAudioDocument)
        session.finishingRecording = false
        document.undoHistory.documentIsSaving = true
        #expect(!document.canSaveAudioDocument)
        document.undoHistory.documentIsSaving = false
        #expect(document.canSaveAudioDocument)
    }

    @Test func removingFocusedTracksPreservesIndependentEditSelection() {
        let tracks = (1...5).map { TimelineTrack(name: "Track \($0)") }
        let session = TimelineSession()
        defer { session.close() }
        session.load(TimelineProject(tracks: tracks))
        session.selectedTracks = [tracks[0].id]
        session.requestTrackFocus(tracks[2].id)
        session.removeTracks([tracks[2].id, tracks[3].id])
        #expect(session.keyboardFocusTrack == tracks[4].id)
        #expect(session.selectedTracks == [tracks[0].id])
        session.removeTracks([tracks[4].id])
        #expect(session.keyboardFocusTrack == tracks[1].id)
        #expect(session.selectedTracks == [tracks[0].id])
    }

    @Test func fieldReturnRejectsRemovedControlsAndOtherWindows() throws {
        let field = NSTextField(string: "Narration")
        let owner = NSWindow(contentRect: .init(x: 0, y: 0, width: 260, height: 160), styleMask: .titled, backing: .buffered, defer: false)
        let other = NSWindow(contentRect: owner.frame, styleMask: .titled, backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        other.isReleasedWhenClosed = false
        defer { owner.close(); other.close() }
        field.frame = .init(x: 8, y: 8, width: 200, height: 24)
        owner.contentView?.addSubview(field)
        try #require(WindowFocus.focusFirstControl(in: owner))
        let text = try #require(owner.firstResponder as? NSTextView)
        text.enabledTextCheckingTypes = 0
        let range = NSRange(location: 1, length: 3)
        text.setSelectedRange(range)
        let origin = WindowFocus(owner)
        owner.makeFirstResponder(nil)
        #expect(!origin.restore(in: other))
        #expect(origin.restore(in: owner))
        #expect((owner.firstResponder as? NSTextView)?.selectedRange() == range)
        owner.makeFirstResponder(nil)
        field.isEnabled = false
        #expect(!origin.restore(in: owner))
        field.removeFromSuperview()
        #expect(!origin.restore(in: owner))
    }
}
