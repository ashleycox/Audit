import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TrackMenuShortcutTests {
    @Test func aTrackMenuShortcutUsesItsRowAndOffersUsefulHelp() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close() }
        let voice = TimelineTrack(name: "Voice"), music = TimelineTrack(name: "Music")
        session.load(TimelineProject(tracks: [voice, music]))
        session.selectTrack(voice.id)

        // Open Music's row menu while Voice is selected. Its command must affect Music and preserve the
        // active Voice edit target.
        let menu = NSHostingMenu(rootView: TimelineTrackMenuItems(session: session, trackID: music.id))
        menu.update()
        let router = InterfaceShortcuts()
        router.beginTracking(menu, owner: "Multitrack", store: store)
        defaults.set(true, forKey: HelpTags.preference)
        HelpTags.apply(to: menu, defaults: defaults)
        let item = try #require(menu.item(withTitle: EditorCommand.trackSettings.title))
        let chord = try #require(store.availableShortcuts(for: .trackSettings).first)
        #expect(item.keyEquivalent == chord.menuKey && item.keyEquivalentModifierMask == chord.modifierFlags)
        #expect(item.toolTip == EditorCommand.trackSettings.helpTagText)
        #expect(item.accessibilityHelp() == item.toolTip)

        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 80, height: 40), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "i", charactersIgnoringModifiers: "i",
            isARepeat: false, keyCode: 34))
        #expect(router.handle(event, store: store, keyWindow: window))
        #expect(session.trackDialog == .settings(music.id))
        #expect(session.selectedTracks == [voice.id])

        defaults.set(false, forKey: HelpTags.preference)
        HelpTags.apply(to: menu, defaults: defaults)
        #expect(item.toolTip == nil && item.accessibilityHelp() == nil)
        #expect(EditorCommand.menuCommand(for: item) == .trackSettings)
    }

    @Test func trackSettingsFromAFocusedLaneWorksWithSeveralEditTargets() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close() }
        let tracks = [TimelineTrack(name: "Voice"), TimelineTrack(name: "Music")]
        session.load(TimelineProject(tracks: tracks))
        session.selectedTracks = Set(tracks.map(\.id))

        let lane = LaneResponder(session: session, track: tracks[1])
        lane.shortcuts = ShortcutStore(defaults: defaults)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 80, height: 40), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = lane
        try #require(window.makeFirstResponder(lane))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "i", charactersIgnoringModifiers: "i",
            isARepeat: false, keyCode: 34))
        lane.keyDown(with: event)
        #expect(session.trackDialog == .settings(tracks[1].id))
        #expect(session.selectedTracks == Set(tracks.map(\.id)))
        #expect(!session.canPerform(.trackSettings))
    }

    @Test func aPriorMenuAssignmentStillWorksAfterTheSelectionLabelChanges() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let owner = "Multitrack", path = [owner, "Track Actions"]
        let previousTarget = ShortcutTarget(kind: ShortcutTarget.contextMenuKind(rootPath: path),
            context: path.joined(separator: " › "), name: "Add to Track Selection", action: "Choose")
        let chord = ShortcutChord("g")
        try store.assign(chord, to: previousTarget)

        var invoked = false
        let menu = NSHostingMenu(rootView: TimelineCommandMenuItem(command: .toggleFocusedTrack, enabled: true,
            title: "Remove from Track Selection") { invoked = true })
        menu.title = path[1]
        menu.update()
        let router = InterfaceShortcuts()
        router.beginTracking(menu, owner: owner, store: store)
        let item = try #require(menu.item(withTitle: "Remove from Track Selection"))
        #expect(item.keyEquivalent == chord.menuKey)
        #expect(store.shortcuts(for: previousTarget) == [chord])

        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 80, height: 40), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "g", charactersIgnoringModifiers: "g",
            isARepeat: false, keyCode: 5))
        #expect(router.handle(event, store: store, keyWindow: window))
        #expect(invoked)
    }

    @Test func theLaneMenuSplitsItsClipsWithoutReplacingTheTrackSelection() throws {
        let audio = try AudioClip(samples: [[0.1, 0.2, 0.3, 0.4]], sampleRate: 48_000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Clip", start: 0, source: 0..<4)
        let voice = TimelineTrack(name: "Voice", regions: [region])
        let music = TimelineTrack(name: "Music", regions: [TimelineRegion(asset: asset, name: "Music", start: 0, source: 0..<4)])
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        defer { session.close() }
        session.load(TimelineProject(tracks: [voice, music], assets: [asset: audio]))
        session.selectTrack(voice.id)
        session.seek(2)
        let lane = LaneResponder(session: session, track: music)
        let pointer = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let menu = try #require(lane.menu(for: pointer))
        let split = try #require(menu.item(withTitle: EditorCommand.splitAtPlayhead.title))
        #expect(split.isEnabled && EditorCommand.menuCommand(for: split) == .splitAtPlayhead)
        menu.performActionForItem(at: menu.index(of: split))
        #expect(session.project.tracks[0].regions == [region])
        #expect(session.project.tracks[1].regions.map(\.source) == [0..<2, 2..<4])
        #expect(session.selectedTracks == [voice.id])
        session.busy = true
        let busyMenu = try #require(lane.menu(for: pointer))
        #expect(busyMenu.item(withTitle: EditorCommand.splitAtPlayhead.title)?.isEnabled == false)
        #expect(!session.perform(.splitAtPlayhead))
    }
}
