import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct ClipboardSlotsTests {
    @Test func persistentSlotsKeepSamplesAndRefuseStaleWrites() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = ClipboardLibrary(folder: directory)
        var clip = try AudioClip(samples: [[0.5, -0.25], [0.1, 0.3]], sampleRate: 48000)
        clip.cuePoints = [.init(frame: 1, name: "Entrance")]
        let one = try await bank.save(.init(audio: clip, timeline: TimelineClipboard(audio: clip)), id: 1,
                                      name: "Piano", replacing: nil)
        let two = try await bank.save(.init(audio: clip.sliced(0..<1), timeline: nil), id: 2, name: "Chord", replacing: nil)
        let secondWindow = ClipboardLibrary(folder: directory)
        let newName = try await secondWindow.rename(one, to: "Introduction")
        await #expect(throws: ToolFailure.self) { try await bank.remove(one) }
        let reopened = try await bank.read(newName)
        #expect(reopened.timeline?.tracks.first?.first?.source == 0..<2)
        #expect(reopened.audio.cuePoints == clip.cuePoints)
        #expect(reopened.audio.interleaved(0..<2) == clip.interleaved(0..<2))
        try await bank.remove(newName)
        #expect(try await bank.item(1) == nil)
        #expect(try await bank.read(two).audio.frameCount == 1)
    }

    @Test func clearingADamagedIndexCannotRemoveANewerWorkingSlot() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = ClipboardLibrary(folder: directory)
        let slot = directory.appending(path: "3", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        try await bank.removeUnreadable(3)
        let clip = try AudioClip(samples: [[0.25]], sampleRate: 48000)
        let item = try await bank.save(.init(audio: clip, timeline: nil), id: 3, name: "New", replacing: nil)
        await #expect(throws: ToolFailure.self) { try await bank.removeUnreadable(3) }
        #expect(try await bank.read(item).audio.frameCount == 1)
    }

    @Test func recallKeepsClipsAcrossRatesAndMixAddsANewTrackAtTheKeyPress() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let previous = AudioClipboard.shared.reference
        defer {
            defaults.removePersistentDomain(forName: domain)
            AudioClipboard.shared.replace(with: previous)
            try? FileManager.default.removeItem(at: directory)
        }
        let source = try AudioClip(samples: [[Float](repeating: 0.25, count: 4800)], sampleRate: 48000)
        let asset = UUID()
        let part = TimelineRegion(asset: asset, name: "Room", start: 200, source: 100..<4100)
        let layout = TimelineClipboard(tracks: [[part], []], media: [asset: source], frames: 4800, rate: 48000)
        let bank = ClipboardLibrary(folder: directory)
        AudioClipboard.shared.replace(with: nil, timeline: layout)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let player = SilentTimelinePlayback()
        let session = TimelineSession(speech: speech, defaults: defaults, transport: player)
        defer { session.close() }
        session.load(.init(sampleRate: 24000))
        let slots = ClipboardSlots(target: .project(session), storage: bank, player: SilentPlayback())
        defer { slots.close() }
        await slots.refresh()
        slots.name = "Ambience"
        slots.store()
        await slots.waitForOperation()
        try #require(slots.items[1]?.tracks == 2)
        slots.use(.paste) {}
        await slots.waitForOperation()
        await session.operation?.value
        #expect(session.duration == 2400)
        #expect(AudioClipboard.shared.reference.timeline?.tracks.count == 2)
        session.load(.init(sampleRate: 48000))
        session.pasteRange(at: 0)
        #expect(session.project.tracks.count == 2 && session.duration == 4800)
        #expect(session.project.tracks.first?.regions.first?.start == 200)
        session.play(1, from: 400)
        await session.playbackRequest?.value
        try #require(player.isRunning)
        slots.use(.mix) {}
        player.currentFrame = 600
        await slots.waitForOperation()
        await session.operation?.value
        await session.pendingContinuation?.value
        await session.playbackRequest?.value
        #expect(session.project.tracks.count == 3)
        #expect(session.project.tracks.last?.name == "Ambience")
        #expect(session.project.tracks.last?.regions.first?.start == 400)
        #expect(player.isRunning && player.bounds.lowerBound == 600)
    }

    @Test func auditionLeavesActiveClipboardAloneAndPasteUsesTheSelectedSlot() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let saved = AudioClipboard.shared.reference
        defer {
            defaults.removePersistentDomain(forName: domain)
            AudioClipboard.shared.replace(with: saved)
            try? FileManager.default.removeItem(at: directory)
        }
        let bank = ClipboardLibrary(folder: directory)
        let music = (0..<48000).map { i in Float(0.25 * sin(Double(i) * 0.04 + 2 * sin(Double(i) * 0.12))) }
        let sound = try AudioClip(samples: [music], sampleRate: 48000)
        let editor = EditorSession(clip: sound, displayName: "audit-demo.wav",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(200..<400)
        editor.perform(.copy)
        let clip = try #require(EditorSession.clipboard)
        let player = SilentPlayback()
        let model = ClipboardSlots(target: .waveform(editor), storage: bank, player: player)
        await model.refresh()
        model.name = "Piano"
        model.store()
        await model.waitForOperation()
        #expect(model.items[1]?.frames == 200)
        _ = try await bank.save(.init(audio: sound, timeline: nil), id: 2, name: "Room tone", replacing: nil)
        _ = try await bank.save(.init(audio: sound, timeline: nil), id: 5, name: "Closing theme", replacing: nil)
        await model.refresh()
        #expect(AudioClipboard.shared.reference.activeSlot?.id == 1)
        #expect(model.rows(matching: "theme", order: .name) == [5])
        #expect(Array(model.rows(matching: "", order: .name).prefix(3)) == [5, 1, 2])
        model.selected = 5
        model.use(.reveal) { Issue.record("Revealing the waveform closed the browser.") }
        await model.waitForOperation()
        #expect(model.revealed?.frameCount == sound.frameCount)
        #expect(AudioClipboard.shared.reference.activeSlot?.id == 1)
        #expect(editor.selection == 200..<400 && editor.position == 0)
        model.selected = 1
        #expect(model.revealed == nil)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(ClipboardSlotsView(model: model) {}
            .shortcutScope(EditingSheetShortcuts.clipboards)
            .background(Color(nsColor: .windowBackgroundColor))))
        panel.isReleasedWhenClosed = false
        defer { panel.close(); model.close() }
        for (width, height, appearance) in [(640, 550, NSAppearance.Name.aqua), (760, 580, .darkAqua)] {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
            try captureQualityWindow(panel, name: "clipboards-\(width)", appearance: appearance)
        }
        EditorSession.clipboard = sound
        #expect(AudioClipboard.shared.reference.activeSlot == nil)
        let catalogue = EditingSheetShortcuts.targets.union(WaveformShortcutCatalogue.targets).filter { $0.applies(toScope: EditingSheetShortcuts.clipboards) }
        let discovered = Set(InterfaceShortcuts().controls(in: panel).map(\.target))
        #expect(catalogue.isSubset(of: discovered), "Missing \(catalogue.subtracting(discovered).map(\.title))")
        let keys = EditingSheetKeys(panel, defaults)
        try keys.press("p", 35)
        await model.waitForOperation()
        #expect(player.isRunning && player.clip.frameCount == 200)
        #expect(EditorSession.clipboard?.sampleIdentity == sound.sampleIdentity)
        try keys.press("p", 35)
        #expect(!player.isRunning)
        try keys.press("i", 34)
        await model.waitForOperation()
        #expect(editor.clip.frameCount == 48200)
        #expect(editor.clip.interleaved(200..<400) == clip.interleaved(0..<200))
        #expect(editor.selection == 200..<400)
    }
}

/// Deliver key events to the same offscreen controls as the sheet. This
/// avoids the desktop event queue and the user's shortcut preferences.
@MainActor struct EditingSheetKeys {
    let window: NSWindow
    let router = InterfaceShortcuts()
    let store: ShortcutStore

    init(_ window: NSWindow, _ defaults: UserDefaults) {
        self.window = window
        self.store = ShortcutStore(defaults: defaults)
    }

    func press(_ key: String, _ code: UInt16) throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        try #require(router.handle(event, store: store, keyWindow: window))
    }
}
