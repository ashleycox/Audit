import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TimelineBrowserTests {
    private let domain = UUID().uuidString
    private let defaults: UserDefaults
    private let player = SilentTimelinePlayback()
    private let session: TimelineSession

    init() throws {
        defaults = try #require(UserDefaults(suiteName: domain))
        session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                  defaults: defaults, transport: player)
    }

    private func close() {
        session.close()
        defaults.removePersistentDomain(forName: domain)
    }

    private func project() throws -> TimelineProject {
        let speechID = UUID(), bedID = UUID()
        let rate = 1_000.0
        var speech = try AudioClip(samples: [Array(repeating: 0.25, count: 2_000)], sampleRate: rate)
        speech.cuePoints = [.init(frame: 200, name: "Cut point"), .init(frame: 2_000, name: "Tail")]
        let bed = try AudioClip(samples: [Array(repeating: 0.5, count: 2_000)], sampleRate: rate)
        let folder = TrackFolder(name: "Interview Group")
        let narration = TimelineTrack(name: "Narration", regions: [
            .init(asset: speechID, name: "Lead-in", start: 100, source: 100..<600),
            .init(asset: speechID, name: "Guest excerpt", start: 100, source: 600..<2_000)
        ], pan: -1, folderID: folder.id)
        let music = TimelineTrack(name: "Music", regions: [
            .init(asset: bedID, name: "Music bed", start: 0, source: 0..<2_000)
        ], pan: 1, muted: true, locked: true)
        return .init(sampleRate: rate, tracks: [narration, music], assets: [speechID: speech, bedID: bed], folders: [folder],
                     projectCues: [.init(frame: 400, name: "Chapter"), .init(frame: 2_000, name: "End")])
    }

    @Test func browsingKeepsThePlayheadSelectionAndTrackTarget() throws {
        defer { close() }
        let project = try project()
        session.load(project)
        let source = project.tracks[0]
        let music = project.tracks[1]
        let folder = try #require(source.folderID)
        // Collapse the source track's folder before opening the browser. Its clips must remain discoverable
        // while the playhead, edit range, and lane focus remain independent.
        session.collapsedFolders = [folder]
        session.position = 21
        session.selection = 12..<42
        let focus = session.keyboardFocusTrack
        defaults.set(TimelineBrowserFilter.clips.rawValue, forKey: TimelineBrowserState.filterKey)
        defaults.set(false, forKey: TimelineBrowserState.searchFocusKey)
        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcuts(for: .browseClipsAndCues).isEmpty)
        try store.assign(.init("j"), to: .browseClipsAndCues, replacingConflict: true)
        let lane = LaneResponder(session: session, track: source)
        lane.shortcuts = store
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38))
        lane.keyDown(with: key)
        #expect(session.browser.visible && session.browser.filter == .clips && session.browser.focus == .list)
        let rows = TimelineBrowserEntry.visible(session.browserEntries, query: "locked music", filter: .clips, order: .position)
        let item = try #require(rows.first)
        #expect(rows.count == 1 && item.trackID == music.id)
        session.browser.query = "locked music"
        session.browser.selectedID = item.id
        #expect(session.position == 21 && session.selection == 12..<42)
        #expect(session.selectedTracks == [source.id] && session.keyboardFocusTrack == focus)
        #expect(session.collapsedFolders == [folder])
    }

    @Test func sourceCueFramesAreMappedThroughTheClipTrimAndPosition() throws {
        defer { close() }
        session.load(try project())
        let sourceCues = TimelineBrowserEntry.visible(session.browserEntries, query: "interview group", filter: .cues, order: .position)
        #expect(sourceCues.map(\.name) == ["Cut point", "Tail"])
        #expect(sourceCues.map(\.start) == [200, 1_500])
        #expect(sourceCues.allSatisfy { $0.finish == nil })
    }

    @Test func missingMediaStaysBrowsableWithoutEnablingPlaybackOrSettings() throws {
        defer { close() }
        var project = try project()
        let id = project.tracks[0].regions[0].asset
        let removedAsset = project.assets.removeValue(forKey: id)
        let removed = try #require(removedAsset)
        project.missingMedia[id] = .init(frames: removed.frameCount, channels: removed.channelCount, cues: removed.cuePoints)
        try project.validate(allowMissingMedia: true)
        session.load(project)
        #expect(session.perform(.browseClipsAndCues))
        let rows = TimelineBrowserEntry.visible(session.browserEntries, query: "missing media", filter: .all, order: .name)
        #expect(rows.map(\.name) == ["Cut point", "Guest excerpt", "Lead-in", "Tail"])
        #expect(rows.allSatisfy { !session.canAuditionBrowserEntry($0) && session.browserClipSettingsTarget($0) == nil })
        let first = try #require(rows.first)
        #expect(session.goToBrowserEntry(first) && session.position == first.start)
    }

    @Test func selectingAClipRangeTargetsTheExactClipAndTrackWithNoSeek() throws {
        defer { close() }
        let project = try project()
        session.load(project)
        session.position = 19
        let track = project.tracks[1], clip = try #require(track.regions.first)
        let entry = try #require(session.browserEntry(.clip(clip.id)))
        #expect(session.selectBrowserEntry(entry))
        #expect(session.position == 19 && session.selection == clip.start..<clip.end)
        #expect(session.selectedTracks == [track.id] && session.selectedRegion == clip.id)
        #expect(!session.canPerform(.deleteSelection) && session.browserClipSettingsTarget(entry) == nil)
    }

    @Test func settingsAndUndoKeepTheSecondClipSelectedAtAnOverlappingStart() throws {
        defer { close() }
        let project = try project()
        session.load(project)
        let track = project.tracks[0]
        // Select the second clip despite its overlapping start. Settings and undo must preserve the
        // selected clip's identity when start frames alone are ambiguous.
        let clip = track.regions[1]
        session.position = 27
        session.selection = 4..<10
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        #expect(session.perform(.browseClipsAndCues))
        let entry = try #require(session.browserEntry(.clip(clip.id)))
        session.browser.selectedID = entry.id
        #expect(session.openBrowserClipSettings(entry))
        #expect(session.trackDialog == .clipSettings(track: track.id, region: clip))
        let changed = try #require(clip.editing(start: 600, lower: 600, upper: 2_000, fadeIn: 0, fadeOut: 0, gainDB: -3, mediaFrames: 2_000))
        undo.beginUndoGrouping()
        #expect(session.applyClipEdit(changed, replacing: clip, on: track.id))
        undo.endUndoGrouping()
        session.trackDialog = nil
        session.restoreBrowserFocusAfterSheet()
        #expect(session.browser.focus == .list && session.browser.selectedID == entry.id)
        #expect(session.browserEntry(entry.id)?.start == 600)
        #expect(!session.canGoToBrowserEntry(entry))
        let focusBeforeUndo = session.browser.focusRequest
        undo.undo()
        #expect(session.browser.selectedID == entry.id && session.browserEntry(entry.id) == entry)
        #expect(session.browser.focusRequest != focusBeforeUndo)
        #expect(session.selection == 4..<10 && session.position == 27)
    }

    @Test func clipAuditionPlaysOnlyTheChosenClipAndPreservesTheEditState() async throws {
        defer { close() }
        let project = try project()
        session.load(project)
        session.position = 71
        session.selection = 12..<42
        let track = project.tracks[1], clip = try #require(track.regions.first)
        let entry = try #require(session.browserEntry(.clip(clip.id)))
        session.auditionBrowserEntry(entry)
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(player.bounds == clip.start..<clip.end)
        #expect(player.samples[0].allSatisfy { $0 == 0 } && player.samples[1].allSatisfy { $0 == 0.5 })
        player.currentFrame = 140
        #expect(session.currentPosition() == 71 && session.selection == 12..<42 && session.selectedTracks == [project.tracks[0].id])
        session.stopBrowserAudition()
        #expect(!player.isRunning && session.status == "Stopped")
    }

    @Test func cueAtProjectEndAuditionsThePrecedingConfiguredDuration() async throws {
        defer { close() }
        defaults.set(1, forKey: TimelineBrowserState.cueSecondsKey)
        session.load(try project())
        let entry = try #require(session.browserEntry(.projectCue(session.duration)))
        session.auditionBrowserEntry(entry)
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(player.bounds == 1_000..<2_000)
        #expect(!session.canSelectBrowserEntry(entry))
    }

    @Test func browserCommandIsDisabledForEmptyAndBusyProjects() throws {
        defer { close() }
        #expect(!session.canPerform(.browseClipsAndCues))
        session.load(try project())
        session.busy = true
        #expect(!session.canPerform(.browseClipsAndCues) && !session.perform(.browseClipsAndCues))
    }

    @Test func offscreenBrowserExposesShortcutActionsAtCompactAndWideSizes() async throws {
        defer { close() }
        let project = try project()
        session.load(project)
        session.position = 27
        session.selection = 4..<10
        defaults.set(false, forKey: TimelineBrowserState.searchFocusKey)
        #expect(session.perform(.browseClipsAndCues))
        session.browser.selectedID = .clip(project.tracks[0].regions[1].id)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: session)
            .background(Color(nsColor: .windowBackgroundColor)), sizing: []))
        window.identifier = .init("AUdit.Surface.Multitrack")
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try #require(window.contentView)
        var controls: [InterfaceShortcuts.Action] = []
        for size in [NSSize(width: 420, height: 320), .init(width: 1280, height: 670)] {
            window.setContentSize(size)
            for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                await Task.yield()
                root.layoutSubtreeIfNeeded()
                root.displayIfNeeded()
                controls = InterfaceShortcuts().controls(in: window)
                let available = Set(controls.map(\.target))
                for target in TimelineBrowser.shortcutTargets {
                    #expect(available.contains(target), "Missing \(target.title). Controls: \(controls.map(\.target.title))")
                }
                try captureQualityWindow(window, name: "clips-cues-\(Int(size.width))-\(appearance.rawValue)", appearance: appearance)
            }
        }
        let goTarget = ShortcutTarget(kind: "control", context: "Multitrack", name: "timelineBrowser.go", action: "Activate")
        let go = try #require(controls.first { $0.target == goTarget })
        #expect(go.perform())
        #expect(session.position == 100 && session.selection == 4..<10)
        let selectedID = session.browser.selectedID
        #expect(selectedID == .clip(project.tracks[0].regions[1].id))
        session.busy = true
        await Task.yield()
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        let busyGo = InterfaceShortcuts().controls(in: window).first { $0.target == goTarget }
        #expect(busyGo?.perform() != true)
    }
}

extension TimelineBrowserTests {
    @Test func clearingAnEmptySearchRestoresTheRememberedClipAndFilter() throws {
        defer { close() }
        session.load(try project())
        let browser = session.browser
        let row = try #require(session.browserEntries.first)
        browser.selectedID = row.id
        browser.filter = .cues
        browser.query = "Unmatched search"
        let view = TimelineBrowser(session: session, browser: browser).defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.identifier = .init("AUdit.Surface.Multitrack")
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 420, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "empty-filtered-clips", appearance: .aqua)
        let clear = ShortcutTarget(kind: "control", context: "Multitrack", name: "timelineBrowser.clear", action: "Activate")
        let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == clear })
        try #require(action.perform())
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(browser.filter == .all && browser.query.isEmpty && browser.selectedID == row.id)
        #expect(!InterfaceShortcuts().controls(in: window).contains { $0.target == clear && $0.enabled })
    }
}
