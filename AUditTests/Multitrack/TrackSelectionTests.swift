import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TrackSelectionTests {
    private func fixture() throws -> TimelineSession {
        let id = UUID()
        let audio = try AudioClip(samples: [[0, 0.5, 0, -0.5], [0.1, 0.2, 0.3, 0.4]], sampleRate: 48_000)
        let tracks = ["Voice", "Music", "Room"].map { name in
            TimelineTrack(name: name, regions: [TimelineRegion(asset: id, name: name, start: 0, source: 0..<4)])
        }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        session.load(TimelineProject(tracks: tracks, assets: [id: audio]))
        session.selectTrack(tracks[0].id)
        session.selection = 1..<3
        session.position = 2
        return session
    }

    @Test func assignedKeyExtendsSelectionFromTheTimelineLane() throws {
        let session = try fixture()
        defer { session.close() }
        let defaultsName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let store = ShortcutStore(defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let lane = LaneResponder(session: session, track: session.project.tracks[0])
        lane.shortcuts = store
        window.contentView = lane
        window.makeFirstResponder(lane)
        // Send the actual selection chord from the lane's first responder. A direct session call would bypass
        // the focus and shortcut routing that select the command's target.
        let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .shift], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125))
        lane.keyDown(with: event)
        #expect(session.selectedTracks == Set(session.project.tracks.prefix(2).map(\.id)))
        #expect(session.position == 2)
        #expect(session.selection == 1..<3)
    }

    @Test func focusingAnotherLaneCanAddANonAdjacentTrackWithoutMovingMarkers() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        let lane = LaneResponder(session: session, track: tracks[2])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = lane
        #expect(window.makeFirstResponder(lane))
        #expect(session.perform(.toggleFocusedTrack))
        #expect(session.selectedTracks == [tracks[0].id, tracks[2].id])
        #expect(session.selection == 1..<3)
    }

    @Test func headerSelectionKeepsTheExistingTargetsAndCancelsPendingLaneFocus() async throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = LaneResponder(session: session, track: tracks[0])
        let pending = LaneResponder(session: session, track: tracks[1])
        window.contentView?.addSubview(first)
        window.contentView?.addSubview(pending)
        try #require(window.makeFirstResponder(first))
        session.requestTrackFocus(tracks[1].id)
        let pendingFocus = try #require(pending.applyFocusRequest(session.keyboardFocusRequest))

        session.selectTrackFromHeader(tracks[2].id)
        await pendingFocus.value
        #expect(session.selectedTracks == [tracks[0].id, tracks[2].id])
        #expect(session.keyboardFocusTrack == tracks[2].id)
        #expect(window.firstResponder === first)
        #expect(session.selection == 1..<3 && session.position == 2)

        session.selectTrackFromHeader(tracks[2].id)
        #expect(session.selectedTracks == [tracks[0].id])
    }

    @Test func headerSelectOnlyTargetsOneTrackInPlace() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        session.selectTrackFromHeader(tracks[2].id)
        session.selectOnlyTrackFromHeader(tracks[1].id)
        #expect(session.selectedTracks == [tracks[1].id])
        #expect(session.keyboardFocusTrack == tracks[1].id && session.keyboardFocusRequest == nil)
        #expect(session.trackSelectionAnchor == tracks[1].id)
    }

    @Test func headerSelectionLetsAnInputCheckReadTheChosenTrackLevel() throws {
        let session = try fixture()
        defer { session.close() }
        let track = session.project.tracks[1]
        session.checkingInputs = true
        session.trackLevels[track.id] = 0.5
        #expect(!session.canPerform(.readLevels))

        session.selectTrackFromHeader(track.id)

        #expect(session.canPerform(.readLevels))
        #expect(session.keyboardFocusRequest == nil)
        #expect(session.checkingInputs)
    }

    @Test func laneAccessibilityPressMovesFocusAndKeepsTheEditTargets() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        session.selectTrackFromHeader(tracks[2].id)
        let lane = LaneResponder(session: session, track: tracks[1])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = lane

        #expect(lane.accessibilityPerformPress())
        #expect(window.firstResponder === lane)
        #expect(session.selectedTracks == [tracks[0].id, tracks[2].id])
        #expect(session.keyboardFocusRequest == nil)

        session.busy = true
        #expect(!lane.accessibilityPerformPress())
    }

    @Test func extendingThenShrinkingTrackSelectionKeepsTimeAndPosition() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        #expect(session.perform(.extendTrackDown))
        #expect(session.perform(.extendTrackDown))
        #expect(session.perform(.extendTrackUp))
        #expect(session.selectedTracks == [tracks[0].id, tracks[1].id])
        #expect(session.selection == 1..<3)
        #expect(session.position == 2)
    }

    @Test func selectionInCollapsedFolderIncludesEveryMember() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        session.selectTrackFromHeader(tracks[2].id)
        session.createFolder(named: "Dialogue")
        let folder = try #require(session.project.folders.first)
        session.collapsedFolders.insert(folder.id)
        session.selectTrack(tracks[1].id)
        session.selectFolder(folder.id)
        #expect(session.selectedTracks == [tracks[0].id, tracks[2].id])
        #expect(session.collapsedFolders.contains(folder.id))
        #expect(session.visibleTrackIDs == [tracks[1].id])
        #expect(session.selection == 1..<3)
    }

    @Test func nestedFolderSelectionIncludesHiddenTracksAndPreventsCycles() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        session.createFolder(named: "Voices")
        let parent = try #require(session.project.folders.first)
        session.selectTrack(tracks[1].id)
        session.createFolder(named: "Guests", inside: parent.id)
        let child = try #require(session.project.folders.last)
        session.moveFolder(parent.id, into: child.id)
        #expect(session.project.folders.first?.parentID == nil)
        session.collapsedFolders.insert(parent.id)
        session.selectFolder(parent.id)
        #expect(session.selectedTracks == [tracks[0].id, tracks[1].id])
        #expect(session.visibleTrackIDs == [tracks[2].id])
        #expect(session.folderPath(child.id) == "Voices / Guests")
    }

    @Test func headerMuteLeavesSelectionAndArmingAlone() throws {
        let session = try fixture()
        defer { session.close() }
        let voice = session.project.tracks[0], music = session.project.tracks[1]
        // Mute a track outside the current edit target. The header action changes its own track while
        // preserving the selected track, time range, and armed state.
        session.toggle(.muteTracks, tracks: [music])
        #expect(session.project.tracks[1].muted)
        #expect(session.project.tracks.allSatisfy { !$0.armed })
        #expect(session.selectedTracks == [voice.id])
        #expect(session.selection == 1..<3)
    }

    @Test func splitUsesEverySelectedLaneAndRefusesALockedMember() throws {
        let session = try fixture()
        defer { session.close() }
        let tracks = session.project.tracks
        session.selectTrackFromHeader(tracks[2].id)
        session.updateTrack(tracks[2].id, action: "Lock") { $0.locked = true }
        #expect(!session.canSplitAtPlayhead)
        session.splitAtPlayhead()
        #expect(session.project.tracks.map { $0.regions.count } == [1, 1, 1])
        session.updateTrack(tracks[2].id, action: "Unlock") { $0.locked = false }
        #expect(session.canSplitAtPlayhead)
        session.splitAtPlayhead()
        #expect(session.project.tracks.map { $0.regions.count } == [2, 1, 2])
    }

    @Test func positionFieldsAndSlidersHaveNamedAssignableActions() throws {
        let session = try fixture()
        defer { session.close() }
        let track = session.project.tracks[0]
        let host = ShortcutSurface.hosting(TrackInspector(session: session, track: track))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 400, height: 400))
        host.view.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        for axis in [TrackPositionAxis.pan, .depth] {
            let field = ShortcutTarget(kind: "control", context: "Track Settings", name: axis.key + ".percent", action: "Focus")
            let increase = ShortcutTarget(kind: "control", context: "Track Settings", name: axis.key + ".slider", action: "Increase")
            let focus = try #require(actions.first { $0.target == field })
            #expect(focus.target.title.contains(axis.title))
            #expect(focus.perform())
            let adjust = try #require(actions.first { $0.target == increase })
            #expect(adjust.target.title.contains(axis.title))
            #expect(adjust.perform())
        }
        let done = try #require(actions.first { $0.target.title == "Track Settings › Done — Activate" })
        #expect(done.perform())
        #expect(abs(session.project.tracks[0].pan - 0.01) < 0.0001)
        #expect(abs(session.project.tracks[0].depth - 0.01) < 0.0001)
    }

    @Test func monoWaveformUsesAudioFromBothSourceChannels() async throws {
        let id = UUID()
        let audio = try AudioClip(samples: [[0, 0], [0.8, -0.4]], sampleRate: 48_000)
        let region = TimelineRegion(asset: id, name: "Right microphone", start: 50, source: 0..<2)
        let track = TimelineTrack(name: "Mono", regions: [region], format: .mono)
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        let rows = try await RegionDrawing.bins(for: region, track: track, project: project, visible: 50..<52, width: 2)
        #expect(rows.count == 1)
        #expect(rows[0].map(\.high) == [0.4, 0])
        #expect(rows[0].map(\.low) == [0, -0.2])
    }

    @Test func newTracksFromPasteKeepTheCopiedTrackFormat() throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let session = try fixture()
        defer { session.close() }
        let id = UUID()
        let mono = try AudioClip(samples: [[0, 0.5, 0]], sampleRate: 48_000)
        let region = TimelineRegion(asset: id, name: "Voice", start: 0, source: 0..<3)
        let track = TimelineTrack(name: "Stereo", regions: [region], format: .stereo)
        session.load(TimelineProject(tracks: [track], assets: [id: mono]))
        #expect(session.perform(.copy))
        session.load(TimelineProject())
        #expect(session.perform(.paste))
        #expect(session.project.tracks.first?.format == .stereo)
    }

    @Test func importingNewTracksSetsNativeMonoAndStereoFormats() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mono = directory.appending(path: "Mono.caf")
        let stereo = directory.appending(path: "Stereo.caf")
        try TimelinePCM.write(AudioClip(samples: [[0, 0.5]], sampleRate: 48_000), to: mono)
        try TimelinePCM.write(AudioClip(samples: [[0.5, 0], [-0.5, 0]], sampleRate: 48_000), to: stereo)
        let session = try fixture()
        defer { session.close() }
        session.load(TimelineProject())
        session.importFiles([mono, stereo])
        await session.operation?.value
        #expect(session.errorMessage == nil)
        #expect(session.project.tracks.map(\.format) == [.mono, .stereo])
    }

    @Test func undoRestoresTargetRevisionAndChannels() throws {
        let session = try fixture()
        defer { session.close() }
        let revision = session.revision
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        session.passageChannel = .right
        undo.beginUndoGrouping()
        #expect(session.perform(.addMonoTrack))
        undo.endUndoGrouping()
        #expect(session.passageChannel == .both)
        undo.undo()
        #expect(session.passageChannel == .right)
        #expect(session.revision == revision)
    }

    @Test func selectingAnOverlapWithoutBrowsingUsesTheFrontmostDrawnClip() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close() }
        let asset = UUID(), audio = try AudioClip(samples: [[0, 0, 0, 0]], sampleRate: 48_000)
        let back = TimelineRegion(asset: asset, name: "Back", start: 2, source: 0..<4)
        let front = TimelineRegion(asset: asset, name: "Front", start: 0, source: 0..<4)
        let track = TimelineTrack(name: "Dialogue", regions: [back, front])
        session.load(TimelineProject(tracks: [track], assets: [asset: audio]))
        session.seek(3)
        #expect(session.perform(.selectClipRange))
        #expect(session.selectedRegion == front.id && session.selection == 0..<4)
    }

    @Test func readingAnEmptyLaneAnnouncesTheGapAcrossTheProject() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set("frames", forKey: "spokenTimeUnits")
        var lastMessage = ""
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in lastMessage = text })
        let session = TimelineSession(speech: speech, defaults: defaults)
        defer { session.close() }
        // The focused lane has no media while another track gives the project a length. Announcing the empty
        // lane still needs to describe the gap across that full timeline.
        let lane = TimelineTrack(name: "Foley")
        session.load(TimelineProject(tracks: [lane, TimelineTrack(name: "Guide", retainedEnd: 20)]))
        session.selectTrack(lane.id)
        #expect(session.perform(.readClipAtPlayhead))
        #expect(lastMessage == "Foley, gap from 0 frames to 20 frames.")
        #expect(!session.canPerform(.previousClip) && !session.canPerform(.selectClipRange))
    }

    @Test func assignedClipKeyBrowsesLockedOverlapsAndKeepsTheMarkedRangeUntilSelected() async throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set("frames", forKey: "spokenTimeUnits")
        var announced: [String] = []
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in announced.append(text) })
        let session = TimelineSession(speech: speech, defaults: defaults)
        defer { session.close() }
        let asset = UUID(), audio = try AudioClip(samples: [[0, 0.5, 0.3, 0]], sampleRate: 48_000)
        let first = TimelineRegion(asset: asset, name: "Pickup", start: 7, source: 0..<4)
        let second = TimelineRegion(asset: asset, name: "Room tone", start: 7, source: 0..<2)
        let track = TimelineTrack(name: "Dialogue", regions: [first, second], locked: true)
        session.load(TimelineProject(tracks: [track], assets: [asset: audio]))
        session.selectTrack(track.id)
        session.selection = 1..<5
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("y"), to: .nextClip)
        let lane = LaneResponder(session: session, track: track)
        lane.shortcuts = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = lane
        #expect(window.makeFirstResponder(lane))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "y", charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16))
        #expect(session.perform(.readClipAtPlayhead) && announced.last?.contains("gap from 0 frames to 7 frames") == true)
        #expect(!session.canPerform(.selectClipRange))
        lane.keyDown(with: event)
        #expect(session.selectedRegion == first.id && session.position == 7 && session.selection == 1..<5)
        #expect(session.perform(.readClipAtPlayhead) && announced.last?.contains("2 overlapping clips") == true)
        lane.keyDown(with: event)
        #expect(session.selectedRegion == second.id && session.selection == 1..<5)
        #expect(!session.canPerform(.nextClip))
        #expect(session.perform(.selectClipRange) && session.selection == 7..<9)
        #expect(session.perform(.previousClip) && session.selectedRegion == first.id && session.selection == 7..<9)
        if let folder = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"] {
            let host = ShortcutSurface.hosting(TimelineView(session: session).defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)))
            let renderWindow = NSWindow(contentViewController: host)
            renderWindow.isReleasedWhenClosed = false
            defer { renderWindow.close() }
            let view = host.view
            for (suffix, size, appearance) in [("compact", NSSize(width: 420, height: 320), NSAppearance.Name.darkAqua),
                                               ("large", NSSize(width: 1150, height: 720), .aqua)] {
                renderWindow.setContentSize(size)
                renderWindow.appearance = NSAppearance(named: appearance)
                view.layoutSubtreeIfNeeded()
                let deadline = ContinuousClock.now + .seconds(3)
                func lane(in root: NSView) -> LaneResponder? {
                    if let lane = root as? LaneResponder { return lane }
                    return root.subviews.lazy.compactMap { lane(in: $0) }.first
                }
                let input = try #require(lane(in: view))
                let bounds = view.convert(input.bounds, from: input)
                // The final tenth of the lane contains the first clip, outside the selected range.
                func renderedClip() throws -> Bool {
                    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
                    view.cacheDisplay(in: bounds, to: rep)
                    let y = rep.pixelsHigh / 4
                    let left = try #require(rep.colorAt(x: rep.pixelsWide / 20, y: y)?.usingColorSpace(.sRGB))
                    let right = try #require(rep.colorAt(x: rep.pixelsWide * 19 / 20, y: y)?.usingColorSpace(.sRGB))
                    return abs(left.greenComponent - right.greenComponent) + abs(left.redComponent - right.redComponent) > 0.04
                }
                while try !renderedClip(), ContinuousClock.now < deadline {
                    await Task.yield()
                    view.layoutSubtreeIfNeeded()
                }
                #expect(try renderedClip(), "The offscreen timeline must show the clip outline and fill.")
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try #require(bitmap.representation(using: .png, properties: [:])).write(to:
                    URL(filePath: folder).appending(path: "clip-navigation-" + suffix + ".png"))
            }
        }
        session.seek(session.duration)
        #expect(session.perform(.readClipAtPlayhead) && announced.last?.contains("end of project, 11 frames") == true)
        session.busy = true
        #expect(!session.canPerform(.selectClipRange) && !session.perform(.readClipAtPlayhead))
    }
}
