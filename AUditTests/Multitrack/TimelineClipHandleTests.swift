import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor
struct TimelineClipHandleTests {
    @MainActor private struct Fixture {
        let domain = UUID().uuidString
        let defaults: UserDefaults
        let session: TimelineSession
        let track: TimelineTrack
        let clip: TimelineRegion
        let audio: AudioClip

        init(withPlacementTargets: Bool = false) throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }), defaults: defaults)
            let asset = UUID()
            audio = try AudioClip(samples: [(0..<1_000).map { Float(sin(Double($0) * 0.12)) * 0.75 }], sampleRate: 8_000)
            clip = TimelineRegion(asset: asset, name: "Interview excerpt", start: 200, source: 100..<700, fadeIn: 200, fadeOut: 150)
            let following = TimelineRegion(asset: asset, name: "Reply", start: 900, source: 0..<80)
            track = TimelineTrack(name: "Dialogue", regions: withPlacementTargets ? [clip, following] : [clip],
                                  retainedEnd: 1_000, format: .mono)
            let markers: [AudioClip.Cue] = withPlacementTargets ? [.init(frame: 250, name: "Verse")] : []
            session.load(.init(sampleRate: audio.sampleRate, tracks: [track], assets: [asset: audio], projectCues: markers))
            session.visibleRange = 0..<1_000
            session.position = 300
            session.selection = 270..<500
            session.selectedRegion = clip.id
        }

        func close() {
            session.close()
            defaults.removePersistentDomain(forName: domain)
        }

        func lane() -> LaneResponder {
            let lane = LaneResponder(session: session, track: track)
            lane.frame = CGRect(x: 0, y: 0, width: 500, height: 80)
            return lane
        }

        func handle(_ adjustment: TimelineClipAdjustment, in lane: LaneResponder) throws -> CGPoint {
            try #require(TimelineClipGeometry(size: lane.bounds.size, visible: session.visibleRange, labelHeight: lane.labelHeight)
                .handleCenter(adjustment, for: clip))
        }

        func title(in lane: LaneResponder) throws -> CGPoint {
            let geometry = TimelineClipGeometry(size: lane.bounds.size, visible: session.visibleRange, labelHeight: lane.labelHeight)
            let box = try #require(geometry.labelBox(for: clip))
            return CGPoint(x: box.midX, y: box.midY)
        }
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint, to lane: LaneResponder,
                      modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.mouseEvent(with: type, location: lane.convert(point, to: nil),
                                                  modifierFlags: modifiers, timestamp: 1, windowNumber: lane.window?.windowNumber ?? 0,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: lane.mouseDown(with: event)
        case .leftMouseDragged: lane.mouseDragged(with: event)
        case .leftMouseUp: lane.mouseUp(with: event)
        default: Issue.record("Expected a primary mouse event")
        }
    }

    @Test func trimmingTheStartKeepsRemainingSamplesAtTheirTimelineFramesAndUndoesOnce() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let lane = fixture.lane()
        let start = try fixture.handle(.trimStart, in: lane)
        let target = CGPoint(x: start.x + 25, y: start.y)
        let undo = UndoManager()
        undo.groupsByEvent = false
        fixture.session.undoManager = undo
        var preview: TimelineClipDragPreview?
        lane.previewClip = { preview = $0 }
        try send(.leftMouseDown, at: start, to: lane)
        try send(.leftMouseDragged, at: target, to: lane)
        // Dragging updates a transient clip preview. Open the undo group only for release so the assertion
        // catches a premature edit during the drag.
        #expect(preview?.clip?.source == 150..<700)
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip] && !undo.canUndo)
        undo.beginUndoGrouping()
        try send(.leftMouseUp, at: target, to: lane)
        undo.endUndoGrouping()
        let edited = fixture.session.project.tracks[0].regions[0]
        #expect(edited.start == 250 && edited.end == fixture.clip.end && edited.source == 150..<700)
        #expect(edited.fadeInRange == fixture.clip.fadeInRange)
        #expect(try TimelineMixer.drySamples(fixture.track, in: fixture.session.project, within: 250..<300) ==
                TimelineMixer.drySamples(fixture.session.project.tracks[0], in: fixture.session.project, within: 250..<300))
        #expect(preview == nil && fixture.session.position == 300 && fixture.session.selection == 270..<500)
        #expect(undo.undoActionName == "Trim Clip")
        undo.undo()
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip] && !undo.canUndo)
    }

    @Test func trimmingTheFinishCanRevealSourcePastTheCurrentProjectEnd() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        fixture.session.visibleRange = 0..<800
        let lane = fixture.lane()
        let finish = try fixture.handle(.trimFinish, in: lane)
        try send(.leftMouseDown, at: finish, to: lane)
        try send(.leftMouseUp, at: CGPoint(x: finish.x + 250, y: finish.y), to: lane)
        let clip = fixture.session.project.tracks[0].regions[0]
        #expect(clip.start == 200 && clip.source == 100..<1_000 && clip.end == 1_100)
    }

    @Test func fadingFromTheHandleChangesOnlyThatFadeAndEscapeCancelsTheDraft() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let lane = fixture.lane()
        let fade = try fixture.handle(.fadeOut, in: lane)
        let target = CGPoint(x: fade.x - 25, y: fade.y)
        var preview: TimelineClipDragPreview?
        lane.previewClip = { preview = $0 }
        try send(.leftMouseDown, at: fade, to: lane)
        try send(.leftMouseDragged, at: target, to: lane)
        #expect(preview?.clip?.fadeOut == 200)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                 windowNumber: 0, context: nil, characters: "\u{1b}",
                                                 charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        lane.keyDown(with: escape)
        try send(.leftMouseUp, at: target, to: lane)
        #expect(preview == nil && fixture.session.project.tracks[0].regions == [fixture.clip])
        try send(.leftMouseDown, at: fade, to: lane)
        try send(.leftMouseUp, at: target, to: lane)
        var expected = fixture.clip
        expected.fadeOut = 200
        #expect(fixture.session.project.tracks[0].regions == [expected])
    }

    @Test func clipHandlesRejectAnEditThatBecomesUnavailableAndOrdinaryDragStillSelectsTime() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let lane = fixture.lane()
        let fade = try fixture.handle(.fadeIn, in: lane)
        let target = CGPoint(x: fade.x + 25, y: fade.y)
        try send(.leftMouseDown, at: fade, to: lane)
        fixture.session.busy = true
        try send(.leftMouseUp, at: target, to: lane)
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip])
        fixture.session.busy = false
        try send(.leftMouseDown, at: CGPoint(x: 150, y: 50), to: lane)
        try send(.leftMouseDragged, at: CGPoint(x: 230, y: 50), to: lane)
        try send(.leftMouseUp, at: CGPoint(x: 230, y: 50), to: lane)
        #expect(fixture.session.selection == 300..<460)
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip])
    }

    @Test func draggingASelectionBracketLeavesThePlayheadInPlaceAndEscapeRestoresTheRange() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let lane = fixture.lane()
        let start = CGPoint(x: 135, y: 40)
        let target = CGPoint(x: 105, y: 40)
        try send(.leftMouseDown, at: start, to: lane)
        try send(.leftMouseDragged, at: target, to: lane)
        #expect(fixture.session.selection == 210..<500 && fixture.session.position == 300)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                 windowNumber: 0, context: nil, characters: "\u{1b}",
                                                 charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        lane.keyDown(with: escape)
        try send(.leftMouseUp, at: target, to: lane)
        #expect(fixture.session.selection == 270..<500 && fixture.session.position == 300)
    }

    @Test func draggingAClipToAnotherLanePreservesItsSourceAndUndoesOnce() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let destination = TimelineTrack(name: "Other dialogue", format: .mono)
        var project = fixture.session.project
        project.tracks.append(destination)
        fixture.session.load(project)
        fixture.session.visibleRange = 0..<1_000
        fixture.session.position = 300
        fixture.session.selection = 270..<500
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        let sourceLane = fixture.lane()
        let destinationLane = LaneResponder(session: fixture.session, track: destination)
        destinationLane.frame = CGRect(x: 0, y: 100, width: 500, height: 80)
        let interaction = TimelineLaneInteraction()
        sourceLane.interaction = interaction
        destinationLane.interaction = interaction
        content.addSubview(sourceLane)
        content.addSubview(destinationLane)
        try #require(sourceLane.window === window && destinationLane.window === window)
        content.layoutSubtreeIfNeeded()
        let start = try fixture.title(in: sourceLane)
        let finish = sourceLane.convert(CGPoint(x: start.x + 40, y: 20), from: destinationLane)
        try #require(interaction.lane(at: sourceLane.convert(finish, to: nil), from: sourceLane) === destinationLane)
        let undo = UndoManager()
        undo.groupsByEvent = false
        fixture.session.undoManager = undo
        try send(.leftMouseDown, at: start, to: sourceLane)
        try send(.leftMouseDragged, at: finish, to: sourceLane, modifiers: .option)
        #expect(interaction.clipPlacement?.0 == destination.id)
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip])
        undo.beginUndoGrouping()
        try send(.leftMouseUp, at: finish, to: sourceLane, modifiers: .option)
        undo.endUndoGrouping()
        #expect(fixture.session.project.tracks[0].regions.isEmpty)
        let moved = try #require(fixture.session.project.tracks[1].regions.first)
        #expect(moved.start == 280 && moved.source == fixture.clip.source && moved.id == fixture.clip.id)
        #expect(fixture.session.position == 300 && fixture.session.selection == 270..<500)
        #expect(interaction.clipPlacement == nil && undo.undoActionName == "Move Clip")
        undo.undo()
        #expect(fixture.session.project.tracks[0].regions == [fixture.clip] && fixture.session.project.tracks[1].regions.isEmpty)
    }

    @Test func clickingTheRulerMovesOnlyThePlayheadAndIgnoresBusyEdits() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let ruler = TimelineRulerResponder(frame: CGRect(x: 0, y: 0, width: 500, height: 24))
        ruler.session = fixture.session
        let tracks = fixture.session.selectedTracks
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 325, y: 12),
                                                   modifierFlags: [], timestamp: 1, windowNumber: 0,
                                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        ruler.mouseDown(with: click)
        #expect(fixture.session.position == 650 && fixture.session.selection == 270..<500)
        #expect(fixture.session.selectedTracks == tracks && fixture.session.selectedRegion == fixture.clip.id)
        fixture.session.busy = true
        fixture.session.position = 500
        ruler.mouseDown(with: click)
        #expect(fixture.session.position == 500)
    }

    @Test func audioFilesPlacedOnATrackStartAtTheDropFrameAndRemainSeparateClips() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = [folder.appending(path: "First.wav"), folder.appending(path: "Second.wav")]
        try AudioFiles.write(AudioClip(samples: [[0, 0.25, 0.5]], sampleRate: fixture.audio.sampleRate), to: files[0])
        try AudioFiles.write(AudioClip(samples: [[0, -0.25]], sampleRate: fixture.audio.sampleRate), to: files[1])
        // Use a test-owned pasteboard for the file URLs. Both files can be dropped through the normal lane
        // path without overwriting the user's clipboard.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects(files.map { $0 as NSURL }))
        let urls = TimelineLaneInteraction.audioFiles(in: pasteboard)
        #expect(urls == files)
        let session = fixture.session
        session.importFiles(urls, at: 820, into: fixture.track.id)
        await session.operation?.value
        let track = try #require(session.project.tracks.first)
        #expect(session.project.tracks.count == 1)
        #expect(track.regions.map(\.start) == [200, 820, 823] && track.regions.map(\.name) == [fixture.clip.name, "First", "Second"])
        #expect(session.selection == 820..<825)
        let mix = try TimelineMixer.drySamples(track, in: session.project, within: 820..<825)
        #expect(mix == [0, 0, 0.25, 0.25, 0.5, 0.5, 0, 0, -0.25, -0.25])
    }

    @Test func preciseClipFieldsReproduceThePointerTrimThroughRegisteredShortcuts() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            ClipInspector(session: fixture.session, trackID: fixture.track.id, region: fixture.clip)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 420, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts()
        func action(_ label: String, verb: String = "Focus") throws -> InterfaceShortcuts.Action {
            let target = try #require(ClipInspector.shortcutTargets.first { $0.title.hasSuffix("› \(label) — \(verb)") })
            let controls = router.controls(in: window)
            return try #require(controls.first { $0.target == target }, "Missing \(target.title) in \(controls.map(\.target))")
        }
        for label in ["Source start (frames)", "Source finish (frames)", "Fade in (frames)", "Fade out (frames)"] {
            #expect(try action(label).perform())
        }
        for (label, value) in [("Source start (frames)", "150"), ("Timeline start (frames)", "250")] {
            try #require(try action(label).perform())
            let field = try #require(window.firstResponder as? NSTextView)
            field.insertText(value, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            await Task.yield()
        }
        try #require(try action("Apply", verb: "Activate").perform())
        let expected = TimelineClipAdjustment.trimStart.applying(50, to: fixture.clip, mediaFrames: fixture.audio.frameCount)
        #expect(fixture.session.project.tracks[0].regions.first == expected)
    }

    @Test func draggingAClipNameSnapsAndOptionBypassesWithoutMovingThePlayheadOrBrackets() throws {
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        let lane = fixture.lane()
        let title = try fixture.title(in: lane)
        let destination = CGPoint(x: title.x + 22, y: title.y)
        var preview: TimelineClipDragPreview?
        lane.previewClip = { preview = $0 }
        let undo = UndoManager()
        undo.groupsByEvent = false
        fixture.session.undoManager = undo

        try send(.leftMouseDown, at: title, to: lane)
        try send(.leftMouseDragged, at: destination, to: lane)
        guard case .move(let snapped, let target) = preview?.edit else { Issue.record("No placement preview"); return }
        #expect(snapped.start == 250 && target?.name == "Marker Verse")
        try send(.leftMouseDragged, at: destination, to: lane, modifiers: .option)
        guard case .move(let unsnapped, let bypassed) = preview?.edit else { Issue.record("No placement preview"); return }
        #expect(unsnapped.start == 244 && bypassed == nil)
        #expect(fixture.session.project.tracks[0].regions == fixture.track.regions && !undo.canUndo)
        undo.beginUndoGrouping()
        try send(.leftMouseUp, at: destination, to: lane)
        undo.endUndoGrouping()
        var expected = fixture.clip
        expected.start = 250
        #expect(fixture.session.project.tracks[0].regions == [expected, fixture.track.regions[1]])
        #expect(fixture.session.position == 300 && fixture.session.selection == 270..<500)
        #expect(fixture.session.selectedRegion == fixture.clip.id && undo.undoActionName == "Move Clip")
        undo.undo()
        #expect(fixture.session.project.tracks[0].regions == fixture.track.regions && !undo.canUndo)
    }

    @Test func placementCanSnapTheFinishAndCannotMoveBeforeTheProjectStart() throws {
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        fixture.session.position = 350
        let targets = fixture.session.clipSnapTargets(for: fixture.clip, on: fixture.track)
        let atFinish = TimelineClipPlacement(fixture.clip, delta: 104, targets: targets, tolerance: 7)
        #expect(atFinish.clip.end == 900 && atFinish.clip.start == 300)
        #expect(atFinish.snap?.name == "Start of Reply")
        let beforeStart = TimelineClipPlacement(fixture.clip, delta: Int.min, targets: targets, tolerance: 7)
        #expect(beforeStart.clip.start == 0)
        #expect(beforeStart.clip.source == fixture.clip.source)
    }

    @Test func movingTheLastClipEarlierKeepsStationaryProjectLandmarks() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        var project = fixture.session.project
        project.tracks[0].retainedEnd = 0
        project.projectCues = [.init(frame: 780, name: "End note")]
        project.namedRanges = [try #require(TimelineNamedRange(name: "Sign-off", frames: 760..<800))]
        fixture.session.load(project)
        #expect(fixture.session.moveClip(to: 0, replacing: fixture.clip, on: fixture.track.id))
        #expect(fixture.session.project.tracks[0].regions[0].start == 0)
        #expect(fixture.session.project.projectCues == project.projectCues)
        #expect(fixture.session.project.namedRanges == project.namedRanges)
        #expect(fixture.session.duration == 800)
    }

    @Test func aligningTheSelectedClipFromKeyboardAndVoiceOverUsesTheExactPlayheadFrame() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let lane = fixture.lane()
        let command = EditorCommand.alignClipStartToPlayhead
        let store = ShortcutStore(defaults: fixture.defaults)
        #expect(store.shortcuts(for: command).isEmpty)
        try store.assign(.init("g"), to: command)
        lane.shortcuts = store
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                 windowNumber: 0, context: nil, characters: "g", charactersIgnoringModifiers: "g",
                                                 isARepeat: false, keyCode: 5))
        lane.keyDown(with: event)
        #expect(fixture.session.project.tracks[0].regions[0].start == 300)
        #expect(!fixture.session.canPerform(command))
        fixture.session.position = 113
        let action = try #require(lane.accessibilityCustomActions()?.first { $0.name == command.title })
        #expect(action.handler?() == true)
        #expect(fixture.session.project.tracks[0].regions[0].start == 113)
        #expect(fixture.session.selection == 270..<500)
    }

    @Test func selectedClipRendersOffscreenAtCompactAndWideSizes() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        // Include placement targets so the selected clip renders alongside neighboring lanes. The image
        // matrix covers compact light and dark layouts and a wide high-contrast layout.
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: fixture.session)
            .defaultAppStorage(fixture.defaults).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (label, size, appearance) in [
            ("compact-light", NSSize(width: 420, height: 320), NSAppearance.Name.aqua),
            ("compact-dark", NSSize(width: 420, height: 320), .darkAqua),
            ("wide-contrast", NSSize(width: 1_728, height: 1_117), .accessibilityHighContrastDarkAqua)
        ] {
            fixture.defaults.set(label == "wide-contrast", forKey: EditorDisplay.Key.strongGuides)
            window.setContentSize(size)
            window.appearance = NSAppearance(named: appearance)
            try await waitForClipWaveform(in: window)
            try captureQualityWindow(window, name: "clip-handles-\(label)", appearance: appearance)
            let content = try #require(window.contentView)
            let lane = try #require(findLane(in: content))
            let title = try fixture.title(in: lane)
            let target = CGPoint(x: title.x + lane.bounds.width * 0.046, y: title.y)
            try send(.leftMouseDown, at: title, to: lane)
            try send(.leftMouseDragged, at: target, to: lane)
            await Task.yield()
            try captureQualityWindow(window, name: "clip-snap-\(label)", appearance: appearance)
            try send(.leftMouseUp, at: title, to: lane)
        }
    }

    @Test func projectTimelineRendersExpandedAndCollapsedHeadersOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        var project = fixture.session.project
        var reply = fixture.clip
        reply.id = UUID()
        reply.start = 360
        reply.name = "Interview reply"
        let track = TimelineTrack(name: "Guest microphone", regions: [reply], format: .mono)
        project.tracks.append(track)
        fixture.session.load(project)
        fixture.session.position = 380
        fixture.session.selection = 270..<500
        fixture.session.visibleRange = 150..<850
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: fixture.session)
            .defaultAppStorage(fixture.defaults).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 420, height: 320))
        window.appearance = NSAppearance(named: .aqua)
        try await waitForClipWaveform(in: window)
        try captureQualityWindow(window, name: "project-headers-compact-light", appearance: .aqua)
        window.setContentSize(NSSize(width: 1_280, height: 760))
        window.appearance = NSAppearance(named: .darkAqua)
        try await waitForClipWaveform(in: window)
        try captureQualityWindow(window, name: "project-headers-expanded-dark", appearance: .darkAqua)
        fixture.session.trackHeadersVisible = false
        fixture.session.setTrackHeight(track.id, points: 132)
        try await waitForClipWaveform(in: window)
        try captureQualityWindow(window, name: "project-headers-collapsed-dark", appearance: .darkAqua)
    }

    private func findLane(in view: NSView) -> LaneResponder? {
        (view as? LaneResponder) ?? view.subviews.lazy.compactMap { findLane(in: $0) }.first
    }

    private func waitForClipWaveform(in window: NSWindow) async throws {
        let content = try #require(window.contentView)
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            if let lane = findLane(in: content) {
                let bounds = content.convert(lane.bounds, from: lane)
                if let bitmap = content.bitmapImageRepForCachingDisplay(in: bounds) {
                    content.cacheDisplay(in: bounds, to: bitmap)
                    let pixels = (bitmap.pixelsWide * 41 / 100)..<(bitmap.pixelsWide * 46 / 100)
                    if timelineWaveformIsDrawn(bitmap, in: lane, channels: 1, columns: pixels) { return }
                }
            }
            await Task.yield()
        }
        Issue.record("The selected clip waveform did not render.")
    }
}

extension TimelineClipHandleTests {
    @Test func linkedRippleMovePreviewsEveryLaneAndRejectsALockedMember() throws {
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        let group = UUID()
        project.tracks[0].editGroup = group
        project.tracks[0].regions[0].overlapBehaviour = ClipOverlap.ripple.rawValue
        let clip = project.tracks[0].regions[0]
        let partner = TimelineRegion(asset: clip.asset, name: "Room", start: 190, source: 0..<600)
        let room = TimelineTrack(name: "Room", regions: [partner], locked: true, editGroup: group)
        project.tracks.append(room)
        session.load(project)
        let owner = project.tracks[0].id
        #expect(!session.moveClip(to: 280, replacing: clip, on: owner))
        #expect(session.project.tracks[1].regions == [partner])
        project.tracks[1].locked = false
        session.load(project)
        session.selectedRegion = clip.id
        session.position = 300
        session.selection = 270..<500
        let lane = LaneResponder(session: session, track: project.tracks[0])
        lane.frame = NSRect(x: 0, y: 0, width: 500, height: 80)
        let interaction = TimelineLaneInteraction()
        lane.interaction = interaction
        let start = try fixture.title(in: lane)
        let end = CGPoint(x: start.x + 40, y: start.y)
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        try send(.leftMouseDown, at: start, to: lane)
        try send(.leftMouseDragged, at: end, to: lane, modifiers: .option)
        let plan = try #require(interaction.movePlan)
        #expect(plan.count == 3)
        #expect(plan.changed[room.id]?.first?.start == 270)
        #expect(plan.changed[owner]?.map(\.start) == [280, 980])
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                  windowNumber: 0, context: nil, characters: "\u{1b}",
                                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        lane.keyDown(with: escape)
        try send(.leftMouseUp, at: end, to: lane)
        #expect(interaction.movePlan == nil && !undo.canUndo)
        #expect(session.project.tracks[0].regions == project.tracks[0].regions)
        try send(.leftMouseDown, at: start, to: lane)
        try send(.leftMouseDragged, at: end, to: lane, modifiers: .option)
        undo.beginUndoGrouping()
        try send(.leftMouseUp, at: end, to: lane, modifiers: .option)
        undo.endUndoGrouping()
        #expect(session.project.tracks.map(\.regions) == plan.project.tracks.map(\.regions))
        undo.undo()
        #expect(session.project.tracks.map(\.regions) == project.tracks.map(\.regions))
    }

    @Test func overlapPolicyTracksGapAndPreventsNewOverlapsOnlyWhenChosen() throws {
        let fixture = try Fixture(withPlacementTargets: true)
        defer { fixture.close() }
        var project = fixture.session.project
        let id = fixture.track.id
        let mixed = try TimelineMovePlan(project, moving: fixture.clip, to: 330, from: id, into: id)
        #expect(mixed.overlaps == [900..<930])
        let separated = try TimelineMovePlan(project, moving: fixture.clip, to: 230, from: id, into: id)
        #expect(separated.gaps == [830..<900])
        project.tracks[0].regions[0].overlapBehaviour = ClipOverlap.prevent.rawValue
        let protected = project.tracks[0].regions[0]
        #expect(throws: TimelineFailure.self) {
            try TimelineMovePlan(project, moving: protected, to: 330, from: id, into: id)
        }
    }

    @Test func onePixelClipsKeepSeparateTrimFadeAndMoveHandles() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let geometry = TimelineClipGeometry(size: CGSize(width: 180, height: 72), visible: 0..<200_000, labelHeight: 18)
        let grip = try #require(geometry.moveGrip(for: fixture.clip))
        for adjustment in TimelineClipAdjustment.allCases {
            let centre = try #require(geometry.handleCenter(adjustment, for: fixture.clip))
            #expect(geometry.adjustment(at: centre, for: fixture.clip) == adjustment)
            #expect(!grip.contains(centre))
        }
    }
}
