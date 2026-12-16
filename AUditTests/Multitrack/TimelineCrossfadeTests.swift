import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TimelineCrossfadeTests {
    private let domain = UUID().uuidString
    private let defaults: UserDefaults
    private let player = SilentTimelinePlayback()
    private let session: TimelineSession

    init() throws {
        defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "cutPreviewLinked")
        defaults.set(0.002, forKey: "cutPreviewBefore")
        defaults.set(0.002, forKey: "cutPreviewAfter")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        session = TimelineSession(speech: speech, defaults: defaults, transport: player)
    }

    private func close() {
        session.close()
        defaults.removePersistentDomain(forName: domain)
    }

    private func cutProject() throws -> TimelineProject {
        let leftID = UUID(), rightID = UUID(), musicID = UUID()
        let rate = 1_000.0
        let left = try AudioClip(samples: [Array(repeating: 0.25, count: 12)], sampleRate: rate)
        let right = try AudioClip(samples: [Array(repeating: 0.75, count: 12)], sampleRate: rate)
        let music = try AudioClip(samples: [Array(repeating: 0.125, count: 16)], sampleRate: rate)
        let dialogue = TimelineTrack(name: "Dialogue", regions: [
            .init(asset: leftID, name: "First phrase", start: 0, source: 2..<8),
            .init(asset: rightID, name: "Second phrase", start: 6, source: 4..<10)
        ], pan: -1)
        let bed = TimelineTrack(name: "Music", regions: [.init(asset: musicID, name: "Bed", start: 0, source: 0..<16)], pan: 1)
        return TimelineProject(sampleRate: rate, tracks: [dialogue, bed], assets: [leftID: left, rightID: right, musicID: music],
                               projectCues: [.init(frame: 10, name: "Continue")])
    }

    @Test func projectPreviewMatchesTheEditAndOneUndoRestoresTheCut() async throws {
        defer { close() }
        let original = try cutProject()
        session.load(original)
        session.position = 6
        session.selection = 3..<5
        let previousRevision = session.revision
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        try #require(session.perform(.crossfadeAtCut))
        guard case .crossfade(let draft) = session.trackDialog else { Issue.record("Crossfade did not open"); return }

        // Start audition from the uncommitted draft. Capturing the played samples before apply provides the
        // reference for the later render and helps detect a preview that changes the project too early.
        session.previewCrossfade(draft, frames: 4)
        await session.playbackRequest?.value
        try #require(player.isRunning)
        #expect(session.status == "Previewing crossfade" && session.speechState == .playing)
        #expect(player.bounds == 2..<10)
        let heard = player.samples
        player.currentFrame = 8
        #expect(session.currentPosition() == 6)
        #expect(session.revision == previousRevision && !undo.canUndo)
        #expect(session.project.tracks[0].regions == original.tracks[0].regions)

        undo.beginUndoGrouping()
        try #require(session.applyCrossfade(draft, frames: 4))
        undo.endUndoGrouping()
        #expect(!player.isRunning && session.position == 6 && session.selection == 3..<5)
        #expect(undo.undoActionName == "Crossfade at Cut")
        let changed = session.project
        #expect(changed.duration == original.duration && changed.projectCues == original.projectCues)
        #expect(changed.tracks[1].regions == original.tracks[1].regions)
        #expect(changed.assets.mapValues(\.sampleIdentity) == original.assets.mapValues(\.sampleIdentity))
        let mixed = try await TimelineMixer.render(changed, within: player.bounds)
        #expect(heard == (0..<2).map { mixed.samples(channel: $0, in: 0..<mixed.frameCount) })
        #expect(heard[1] == Array(repeating: 0.125, count: 8))
        let left: [Float] = [0.25, 0.25, 0.25, 5.0 / 12, 7.0 / 12, 0.75, 0.75, 0.75]
        #expect(zip(heard[0], left).allSatisfy { abs($0 - $1) < 0.000_001 })

        session.trackDialog = nil
        undo.undo()
        #expect(session.project.tracks[0].regions == original.tracks[0].regions && !undo.canUndo)
        #expect(!session.applyCrossfade(draft, frames: 4))
    }

    @Test func crossfadePersistsWhenTheProjectReopens() async throws {
        defer { close() }
        let original = try cutProject()
        let join = try #require(original.cutJoin(at: 6, on: original.tracks[0].id))
        let changed = try #require(original.crossfading(join, frames: 4))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Interview.auditproject")
        try TimelineArchive.write(changed, to: url)
        let reopened = try TimelineArchive.read(from: url)
        #expect(reopened.tracks[0].regions == changed.tracks[0].regions)
        let audio = try await TimelineMixer.render(changed)
        let saved = try await TimelineMixer.render(reopened)
        for channel in 0..<2 {
            #expect(saved.samples(channel: channel, in: 0..<saved.frameCount) == audio.samples(channel: channel, in: 0..<audio.frameCount))
        }
    }

    @Test func draggingAnEligibleJoinSetsTheSheetDurationWithoutChangingAudioUntilApply() async throws {
        defer { close() }
        let original = try cutProject()
        let track = original.tracks[0]
        session.load(original)
        session.position = 3
        session.selection = 3..<5
        session.selectedRegion = track.regions[0].id
        session.visibleRange = 0..<16
        let lane = LaneResponder(session: session, track: track)
        lane.frame = CGRect(x: 0, y: 0, width: 480, height: 100)
        let layout = TimelineClipGeometry(size: lane.bounds.size, visible: session.visibleRange, labelHeight: lane.labelHeight)
        let handle = try #require(layout.crossfadeHandle(at: 6))
        let start = CGPoint(x: handle.midX, y: handle.midY)
        let finish = CGPoint(x: start.x + 60, y: start.y)
        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: lane.convert(point, to: nil), modifierFlags: [], timestamp: 1,
                                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        var preview: TimelineClipDragPreview?
        lane.previewClip = { preview = $0 }
        lane.mouseDown(with: try event(.leftMouseDown, at: start))
        lane.mouseDragged(with: try event(.leftMouseDragged, at: finish))
        let join = try #require(original.cutJoin(at: 6, on: track.id))
        #expect(preview?.edit == .crossfade(join, frames: 4))
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                 windowNumber: 0, context: nil, characters: "\u{1b}",
                                                 charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        lane.keyDown(with: escape)
        lane.mouseUp(with: try event(.leftMouseUp, at: finish))
        #expect(preview == nil && session.trackDialog == nil && session.project.tracks[0].regions == track.regions)

        lane.mouseDown(with: try event(.leftMouseDown, at: start))
        lane.mouseUp(with: try event(.leftMouseUp, at: finish))
        guard case .crossfade(let draft) = session.trackDialog else { Issue.record("Crossfade did not open"); return }
        #expect(draft.join == join && draft.initialFrames == 4 && session.project.tracks[0].regions == track.regions)
        #expect(session.position == 3 && session.selection == 3..<5)
        #expect(session.applyCrossfade(draft, frames: 4))
        #expect(session.project.tracks[0].regions == original.crossfading(join, frames: 4)?.tracks[0].regions)
        #expect(session.project.tracks[1].regions == original.tracks[1].regions)
        try await captureDirectJoin(in: original)
    }

    private func captureDirectJoin(in project: TimelineProject) async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        session.trackDialog = nil
        session.load(project)
        let track = project.tracks[0]
        session.selectedRegion = track.regions[0].id
        session.position = 3
        session.visibleRange = 0..<16
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: session)
            .defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        func findLane(_ view: NSView) -> LaneResponder? {
            if let lane = view as? LaneResponder, lane.track.id == track.id { return lane }
            return view.subviews.lazy.compactMap(findLane).first
        }
        for (label, size, appearance) in [
            ("compact", NSSize(width: 420, height: 320), NSAppearance.Name.aqua),
            ("wide", NSSize(width: 1_440, height: 900), .accessibilityHighContrastDarkAqua)
        ] {
            defaults.set(label == "wide", forKey: EditorDisplay.Key.strongGuides)
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            let lane = try #require(findLane(content))
            let layout = TimelineClipGeometry(size: lane.bounds.size, visible: session.visibleRange, labelHeight: lane.labelHeight)
            let handle = try #require(layout.crossfadeHandle(at: 6))
            let start = CGPoint(x: handle.midX, y: handle.midY)
            let end = CGPoint(x: start.x + lane.bounds.width / 8, y: start.y)
            func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: lane.convert(point, to: nil), modifierFlags: [], timestamp: 1,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            lane.mouseDown(with: try event(.leftMouseDown, at: start))
            lane.mouseDragged(with: try event(.leftMouseDragged, at: end))
            await Task.yield()
            try captureQualityWindow(window, name: "crossfade-handle-\(label)", appearance: appearance)
            lane.mouseUp(with: try event(.leftMouseUp, at: start))
        }
    }

    @Test func crossfadeCanFitOnOneSideAndKeepsTheOuterFades() throws {
        defer { close() }
        var original = try cutProject()
        original.tracks[0].regions[0].fadeIn = 3
        // The right clip begins at its source start, so the overlap has to fit after the cut. The outside
        // fade ramps should keep their original sample ranges.
        original.tracks[0].regions[1].setSource(0..<6, fadeIn: 0, fadeOut: 3)
        let track = original.tracks[0]
        let join = try #require(original.cutJoin(at: 6, on: track.id))
        #expect(join.maximumFrames == 4 && join.overlap(frames: 4) == 6..<10)
        #expect(original.crossfading(join, frames: 5) == nil)
        let edited = try #require(original.crossfading(join, frames: 4)).tracks[0]
        #expect(edited.regions[0].fadeInRange == track.regions[0].fadeInRange)
        #expect(edited.regions[1].fadeOutRange == track.regions[1].fadeOutRange)
        #expect(edited.regions[0].end == 10 && edited.regions[1].start == 6)
    }

    @Test func joinedClipsNeedUnambiguousHandlesAndAnUnlockedTrack() throws {
        defer { close() }
        var original = try cutProject()
        let trackID = original.tracks[0].id
        original.tracks[0].regions[0].fadeOut = 3
        original.tracks[0].regions[1].fadeIn = 2
        let join = try #require(original.cutJoin(at: 6, on: trackID))
        #expect(join.minimumFrames == 5 && join.overlap(frames: 5) == 3..<8)
        // Move the second region one frame away to invalidate the direct join. The minimum overlap above
        // comes from the two facing fade lengths at the original adjacent cut.
        original.tracks[0].regions[1].start = 7
        #expect(original.cutJoin(at: 6, on: trackID) == nil)
        original.tracks[0].regions[1].start = 6
        var overlapping = original.tracks[0].regions[1]
        overlapping.id = UUID()
        overlapping.start = 5
        original.tracks[0].regions.append(overlapping)
        #expect(original.cutJoin(at: 6, on: trackID) == nil)
        original.tracks[0].regions.removeLast()

        original.tracks[0].locked = true
        session.load(original)
        session.position = 6
        #expect(!session.canPerform(.crossfadeAtCut))
        let lane = LaneResponder(session: session, track: original.tracks[0])
        #expect(lane.accessibilityCustomActions()?.contains { $0.name == EditorCommand.crossfadeAtCut.title } == false)
    }

    @Test func keyboardAndAccessibilityOpenTheSameCrossfadeAndValidateDuration() async throws {
        defer { close() }
        let project = try cutProject()
        session.load(project)
        session.position = 6
        let lane = LaneResponder(session: session, track: project.tracks[0])
        let action = try #require(lane.accessibilityCustomActions()?.first { $0.name == EditorCommand.crossfadeAtCut.title })
        try #require(action.handler?() == true)
        let first = try #require(session.trackDialog)
        session.trackDialog = nil
        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcuts(for: .crossfadeAtCut).isEmpty)
        try store.assign(.init("b"), to: .crossfadeAtCut)
        lane.shortcuts = store
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        lane.keyDown(with: key)
        #expect(session.trackDialog == first)

        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TrackDialogView(session: session, dialog: first)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 420, height: 260))
        let content = try #require(window.contentView)
        let router = InterfaceShortcuts()
        func control(_ label: String) throws -> InterfaceShortcuts.Action {
            content.layoutSubtreeIfNeeded()
            let known = try #require(TimelineCrossfadeSheet.shortcutTargets.first { $0.title.hasSuffix(label) })
            let controls = router.controls(in: window)
            return try #require(controls.first { $0.target == known }, "Missing \(label) in \(controls.map(\.target))")
        }
        for label in ["Units — Activate", "Stop Preview — Activate", "Cancel — Activate"] { _ = try control(label) }
        try #require(try control("Duration — Focus").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("900", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        #expect(try !control("Apply — Activate").perform())
        #expect(try !control("Preview — Activate").perform())
        try captureQualityWindow(window, name: "crossfade-invalid-compact-light", appearance: .aqua)
        try #require(try control("Reset Duration — Activate").perform())
        await Task.yield()
        #expect(try control("Apply — Activate").enabled)
        try #require(try control("Duration — Focus").perform())
        let restored = try #require(window.firstResponder as? NSTextView)
        restored.insertText("4", replacementRange: NSRange(location: 0, length: restored.string.utf16.count))
        await Task.yield()
        try captureQualityWindow(window, name: "crossfade-valid-compact-dark", appearance: .darkAqua)
        window.setContentSize(NSSize(width: 620, height: 340))
        try captureQualityWindow(window, name: "crossfade-valid-large-light", appearance: .aqua)
        try #require(try control("Apply — Activate").perform())
        #expect(session.project.tracks[0].regions[0].fadeOut == 4)
        session.trackDialog = nil
        try await captureEditedTimeline()
    }

    private func captureEditedTimeline() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TimelineView(session: session)
            .defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        func findLane(_ view: NSView) -> LaneResponder? {
            (view as? LaneResponder) ?? view.subviews.lazy.compactMap(findLane).first
        }
        for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (1_000, 580, .darkAqua)] {
            window.setContentSize(NSSize(width: width, height: height))
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            let lane = try #require(findLane(content))
            func regionsAreDrawn() throws -> Bool {
                let bounds = content.convert(lane.bounds, from: lane)
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: bounds))
                content.cacheDisplay(in: bounds, to: bitmap)
                let overlap = try #require(bitmap.colorAt(x: bitmap.pixelsWide * 5 / 16, y: bitmap.pixelsHigh / 4)?.usingColorSpace(.sRGB))
                let gap = try #require(bitmap.colorAt(x: bitmap.pixelsWide * 7 / 8, y: bitmap.pixelsHigh / 4)?.usingColorSpace(.sRGB))
                return abs(overlap.redComponent - gap.redComponent) + abs(overlap.greenComponent - gap.greenComponent) > 0.04
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while try !regionsAreDrawn(), ContinuousClock.now < deadline { await Task.yield() }
            #expect(try regionsAreDrawn())
            try captureQualityWindow(window, name: "crossfade-timeline-\(width)", appearance: appearance)
        }
    }
}

extension TimelineCrossfadeTests {
    @Test func equalPowerCrossfadeChangesBothRampsOnlyAtTheChosenJoin() throws {
        defer { close() }
        let project = try cutProject()
        let join = try #require(project.cutJoin(at: 6, on: project.tracks[0].id))
        let result = try #require(project.crossfading(join, frames: 5, equalPower: true))
        let pair = result.tracks[0].regions
        #expect(pair[0].fadeOutShape == .equalPower)
        #expect(pair[1].fadeInShape == .equalPower)
        #expect(result.tracks[1].regions == project.tracks[1].regions)
        let mix = try TimelineMixer.renderTrack(result.tracks[0], in: result, within: 4..<9)
        #expect(abs(mix[0][2] - sqrt(0.5)) < 0.000001)
    }
}
