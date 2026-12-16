import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TrackHeaderInterfaceTests {
    @Test func aRecreatedLaneCannotReclaimFocusFromAnotherControl() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let track = session.project.tracks[1]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                              styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        let lane = LaneResponder(session: session, track: track)
        let control = NSTextField(string: "Outside Tracks")
        content.addSubview(lane)
        content.addSubview(control)
        session.requestTrackFocus(track.id)
        let jump = try #require(lane.applyFocusRequest(session.keyboardFocusRequest))
        await jump.value
        #expect(window.firstResponder === lane)
        #expect(session.keyboardFocusRequest == nil)
        try #require(window.makeFirstResponder(control))
        let editor = window.firstResponder
        // Scrolling offscreen and back can produce a different NSView for
        // the same project track. It must respect the new editing location.
        lane.removeFromSuperview()
        let replacement = LaneResponder(session: session, track: track)
        content.addSubview(replacement)
        await replacement.applyFocusRequest(session.keyboardFocusRequest)?.value
        #expect(window.firstResponder === editor)
        #expect(session.keyboardFocusTrack == track.id)

        // A deliberate request for this same track remains effective.
        session.requestTrackFocus(track.id)
        let next = try #require(replacement.applyFocusRequest(session.keyboardFocusRequest))
        await next.value
        #expect(window.firstResponder === replacement)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func movingToAFieldSupersedesAQueuedTrackJump() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let track = session.project.tracks[1]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                              styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        let lane = LaneResponder(session: session, track: track)
        let control = NSTextField(string: "Outside Tracks")
        content.addSubview(lane)
        content.addSubview(control)
        session.requestTrackFocus(track.id)
        let jump = try #require(lane.applyFocusRequest(session.keyboardFocusRequest))
        try #require(window.makeFirstResponder(control))
        let editor = window.firstResponder
        await jump.value
        #expect(window.firstResponder === editor)
        #expect(session.keyboardFocusRequest == nil)
    }

    @Test func keyboardTrackNavigationReachesAnOffscreenRowWithoutChangingTime() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        let folder = TrackFolder(name: "Ambience")
        project.folders = [folder]
        project.tracks += (1...30).map { TimelineTrack(name: "Room \($0)", folderID: folder.id) }
        session.load(project)
        let last = try #require(project.tracks.last)
        session.collapsedFolders.insert(folder.id)
        session.selection = 2..<8
        session.position = 4
        let window = fixture.window(size: .init(width: 420, height: 320))
        defer { window.close() }
        _ = try await focusedLane(project.tracks[0].id, in: window)
        session.selectTrack(last.id)
        let lane = try await focusedLane(last.id, in: window)
        #expect(!session.collapsedFolders.contains(folder.id))
        #expect(!lane.visibleRect.isEmpty)
        #expect(session.keyboardFocusRequest == nil)
        // Send Option-Up through the native key handler on a recycled row.
        lane.shortcuts = ShortcutStore(defaults: fixture.defaults)
        let arrow = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 126))
        lane.keyDown(with: key)
        let previous = project.tracks[project.tracks.count - 2].id
        _ = try await focusedLane(previous, in: window)
        #expect(session.selectedTracks == [previous])
        #expect(session.keyboardFocusRequest == nil)
        #expect(session.position == 4 && session.selection == 2..<8)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    private func focusedLane(_ id: UUID, in window: NSWindow) async throws -> LaneResponder {
        let content = try #require(window.contentView)
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            content.layoutSubtreeIfNeeded()
            if let lane = window.firstResponder as? LaneResponder, lane.track.id == id, !lane.visibleRect.isEmpty { return lane }
            await withCheckedContinuation { continuation in
                RunLoop.main.perform { continuation.resume() }
            }
        } while ContinuousClock.now < deadline
        throw FocusFailure.unreachableLane
    }

    @Test func selectingADistantStripRevealsAndFocusesItsLaneBeforeTheNextKey() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        let folder = TrackFolder(name: "Room")
        project.folders = [folder]
        project.tracks += (3...15).map { TimelineTrack(name: "Room \($0)", folderID: folder.id) }
        let first = project.tracks[0], target = project.tracks[11], next = project.tracks[12]
        session.load(project)
        session.collapsedFolders = [folder.id]
        session.selection = 2..<8
        session.position = 4
        let window = fixture.window(size: .init(width: 760, height: 435))
        defer { window.close() }
        let mixer = MixerView(session: session).defaultAppStorage(fixture.defaults)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(mixer, sizing: []))
        panel.identifier = .init("AUdit.Surface.Mixer")
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(MixerPanel.minimumSize)
        let router = InterfaceShortcuts()
        func press(_ name: String) async throws {
            panel.contentView?.layoutSubtreeIfNeeded()
            let action = try #require(router.controls(in: panel).first { $0.target.controlName == name && $0.enabled })
            try #require(action.perform())
            await Task.yield()
        }

        let origin = try await focusedLane(first.id, in: window)
        for _ in 1..<12 { try await press("mixer.next") }
        #expect(session.selectedTracks == [first.id] && session.collapsedFolders == [folder.id])
        #expect(window.firstResponder === origin)
        let mixerResponder = panel.firstResponder
        try await press("mixer.selectInTimeline")
        let lane = try await focusedLane(target.id, in: window)
        #expect(!lane.visibleRect.isEmpty && session.collapsedFolders.isEmpty)
        #expect(session.selectedTracks == [target.id] && session.trackSelectionAnchor == target.id)
        #expect(panel.firstResponder === mixerResponder)
        try await press("mixer.return")
        #expect(window.firstResponder === lane)
        // A model-only focus change used to leave the old lane visible.
        // The next arrow then appeared to skip twelve tracks.
        lane.shortcuts = ShortcutStore(defaults: fixture.defaults)
        let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125))
        lane.keyDown(with: event)
        _ = try await focusedLane(next.id, in: window)
        #expect(session.selectedTracks == [next.id] && session.position == 4 && session.selection == 2..<8)
        #expect(!window.isVisible && !panel.isVisible)
    }

    @Test func selectingInTimelineRevealsTheEditorBehindACompactBrowser() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let first = session.project.tracks[0], second = session.project.tracks[1]
        let window = fixture.window(size: .init(width: 420, height: 320))
        defer { window.close() }
        _ = try await focusedLane(first.id, in: window)
        try #require(session.openBrowser())
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        try #require(session.browser.visible)
        session.browser.query = first.name
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let search = try #require(element("timelineBrowser.search", in: window))
        #expect(AUditControlString(search, "AXDescription") == "Search Clips & Markers")
        session.selectMixerTrackInTimeline(second.id)
        _ = try await focusedLane(second.id, in: window)
        #expect(session.selectedTracks == [second.id])
        #expect(!session.browser.visible)
        #expect(!window.isVisible)
    }

    @Test func duplicateTrackNamesIdentifyEachHeaderControlAndTimeline() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        project.tracks[0].name = "Dialogue"
        project.tracks[1].name = "Dialogue"
        session.load(project)
        let window = fixture.window(size: .init(width: 1080, height: 540))
        defer { window.close() }
        for (index, track) in project.tracks.enumerated() {
            session.requestTrackFocus(track.id)
            let lane = try await focusedLane(track.id, in: window)
            let name = "Track \(index + 1), Dialogue"
            #expect(lane.accessibilityLabel() == name + " timeline")
            for (control, title) in [("header", name + " track controls"), ("muteTracks", "Mute " + name),
                                     ("soloTracks", "Solo " + name), ("setupInput", "Set Up Input for " + name),
                                     ("settings", "Settings for " + name), ("actions", "Track Actions for " + name)] {
                let item = try #require(element("track.\(control).\(track.id)", in: window))
                // AppKit publishes the menu's accessible name as AXTitle.
                let label = control == "actions" ? AUditControlTitle(item) : AUditControlString(item, "AXDescription")
                #expect(label == title)
            }
        }
        let commands = CommandDirectory.audio(sound: nil, timeline: session).filter { $0.id.hasPrefix("track.") }
        #expect(commands.map(\.title) == ["Track 1, Dialogue", "Track 2, Dialogue"])
        #expect(Set(session.browserEntries.compactMap(\.trackName)) == Set(commands.map(\.title)))
        // The index must be invalidated by a rename and again by undo.
        let undo = UndoManager()
        session.undoManager = undo
        let first = project.tracks[0]
        session.updateTrack(first.id, action: "Rename Track") { $0.name = "Narration" }
        #expect(session.trackNames[project.tracks[1]] == "Dialogue")
        undo.undo()
        #expect(session.trackNames[first] == "Track 1, Dialogue")
        #expect(session.selectedTracks == [first.id])
    }

    private enum FocusFailure: Error { case unreachableLane }

    @Test func trackRowsRemeasureAfterResizingAndKeepTheHeightGripReachable() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = fixture.window(size: .init(width: 420, height: 320))
        defer { window.close() }
        let content = try #require(window.contentView)
        let session = fixture.session
        let first = session.project.tracks[0]

        func checkRow(compact: Bool) async throws {
            let height = session.laneHeight(first, compact: compact)
            // Wait for both AppKit's estimated row height and the hosted
            // waveform to settle. They can update on different passes.
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                try Task.checkCancellation()
                content.layoutSubtreeIfNeeded()
                if let lane = window.firstResponder as? LaneResponder, lane.track.id == first.id,
                   let outline = lane.enclosingScrollView?.documentView as? NSOutlineView,
                   lane.bounds.height == height, lane.visibleRect.contains(lane.bounds),
                   outline.rect(ofRow: 0).height >= height + 10 { return }
                await withCheckedContinuation { continuation in
                    RunLoop.main.perform { continuation.resume() }
                }
            } while ContinuousClock.now < deadline
            let lane = try #require(window.firstResponder as? LaneResponder)
            let outline = try #require(lane.enclosingScrollView?.documentView as? NSOutlineView)
            #expect(lane.track.id == first.id && lane.bounds.height == height)
            #expect(lane.visibleRect.contains(lane.bounds))
            #expect(outline.rect(ofRow: 0).height >= height + 10)
        }

        try await checkRow(compact: true)
        window.setContentSize(.init(width: 1080, height: 620))
        try await checkRow(compact: false)
        session.setTrackHeight(first.id, points: 190)
        try await checkRow(compact: false)
        session.setTrackHeight(first.id, points: 72)
        try await checkRow(compact: false)
    }

    @Test func projectMenusKeepPresetKeysWithoutAnExtraControlStrip() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = fixture.window(size: .init(width: 1080, height: 450))
        defer { window.close() }
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        #expect(element("timeline.projectControls", in: content) == nil)
        #expect(element("layout.collapseProject", in: content) == nil)
        let actions = InterfaceShortcuts().controls(in: window)
        for (id, label) in [("waveform", "Tracks"), ("waveform.badge.plus", "Import")] {
            // Previous layouts identified the menus by their symbols.
            let target = ShortcutTarget(kind: "control", context: "Multitrack", name: id, action: "Activate")
            let action = try #require(actions.first { $0.target == target })
            #expect(action.target.title == "Multitrack › \(label) — Activate")
        }
        let track = fixture.session.project.tracks[0]
        let menu = try #require(element("track.actions.\(track.id)", in: content))
        #expect(AUditControlTitle(menu) == "Track Actions for \(track.name)")
        let list = ShortcutTarget(kind: "control", context: "Multitrack", name: "timeline.trackList", action: "Focus")
        let focus = try #require(actions.first { $0.target == list })
        #expect(focus.enabled && focus.perform())
        #expect(window.firstResponder is NSOutlineView)
        #expect(!actions.contains { $0.target.title.hasPrefix("Multitrack › Row") || $0.target.title.hasPrefix("Multitrack › Cell") })
        let select = ShortcutTarget(kind: "control", context: "Multitrack", name: "track.select.\(track.id)", action: "Activate")
        let action = try #require(actions.first { $0.target == select })
        #expect(action.enabled && action.perform())
        #expect(!fixture.session.selectedTracks.contains(track.id))
    }

    @Test func leavingTracksForTransportAndBackPreservesTheSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let controller = DocumentWindow.controller(for: TimelineView(session: session).defaultAppStorage(fixture.defaults),
                                                   speech: session.speech, waveform: false)
        let window = try #require(controller.window as? DocumentWindow)
        defer { window.close() }
        let content = try #require(window.contentView)
        window.applyInitialFocus(in: fixture.defaults)
        let lane = try #require(window.firstResponder as? LaneResponder)
        let selection = session.selectedTracks
        try #require(window.focusRoute.perform(.nextEditorArea))
        #expect(window.focusRoute.currentArea == .transport)
        #expect(!(window.firstResponder is LaneResponder))
        session.trackHeadersVisible.toggle()
        session.position += 1
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        #expect(!(window.firstResponder is LaneResponder))
        #expect(window.focusRoute.perform(.returnToEditorControl))
        #expect((window.firstResponder as? LaneResponder)?.track.id == lane.track.id)
        #expect(session.selectedTracks == selection)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func nativeTrackRowsOfferNamedControlsAndOneTimelineAction() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let window = fixture.window(size: .init(width: 1080, height: 450))
        defer { window.close() }
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        content.layoutSubtreeIfNeeded()

        // Inspect the exposed tree, including the table and cell boundary,
        // rather than just the NSViews which SwiftUI uses for drawing.
        func children(_ root: AnyObject, role: String) -> [AnyObject] {
            AUditControlChildren(root).map { $0 as AnyObject }.filter { AUditControlString($0, "AXRole") == role }
        }
        let scroll = try #require(children(content, role: "AXScrollArea").first)
        let outline = try #require(children(scroll, role: "AXOutline").first)
        #expect(AUditControlString(outline, "AXDescription") == "Tracks")
        let rows = children(outline, role: "AXRow")
        try #require(rows.count == 2)
        let track = session.project.tracks[1]
        let cell = try #require(children(rows[1], role: "AXCell").first)
        #expect(children(cell, role: "AXGroup").count == 1)
        let header = try #require(element("track.header.\(track.id)", in: cell))
        let select = try #require(element("track.select.\(track.id)", in: header))
        #expect(AUditControlString(select, "AXRole") == "AXCheckBox")
        #expect(children(header, role: "AXStaticText").isEmpty)
        let slider = try #require(children(cell, role: "AXSlider").first)
        #expect(AUditControlString(slider, "AXDescription") == "Height of \(track.name)")
        let height = session.laneHeight(track, compact: false)
        #expect(AUditActivateControl(slider, #selector(NSAccessibilityProtocol.accessibilityPerformIncrement)))
        #expect(session.laneHeight(track, compact: false) == height + 24)
        let timeline = try #require(children(cell, role: "AXButton").first)
        #expect(AUditControlString(timeline, "AXDescription") == track.name + " timeline")
        #expect(AUditControlChildren(timeline).isEmpty)
        let before = session.selectedTracks
        #expect(AUditActivateControl(timeline, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        let lane = try #require(window.firstResponder as? LaneResponder)
        #expect(lane.track.id == track.id)
        #expect(session.selectedTracks == before)
        // AppKit adds margins to list cells. The same horizontal position
        // must still map to the same frame on the ruler and in each row.
        func ruler(in view: NSView) -> TimelineRulerResponder? {
            if let target = view as? TimelineRulerResponder { return target }
            return view.subviews.lazy.compactMap(ruler).first
        }
        let scale = try #require(ruler(in: content))
        let audio = lane.convert(lane.bounds, to: content)
        let ticks = scale.convert(scale.bounds, to: content)
        #expect(abs(audio.minX - ticks.minX) <= 1)
        #expect(abs(audio.maxX - ticks.maxX) <= 1)
        let actions = Set(AUditControlCustomActions(timeline).map(\.name))
        #expect(actions.contains(EditorCommand.readPosition.title))
        #expect(actions.contains(EditorCommand.readEditTarget.title))
        let value = lane.accessibilityValue() as? String
        #expect(value == "Unselected, 2 clips")
        session.position += 1
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        #expect(lane.accessibilityValue() as? String == value)
        #expect(window.firstResponder === lane)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func accessibilityActivatesOneTrackWithoutLeavingItsHeader() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = fixture.window(size: .init(width: 1080, height: 450))
        defer { window.close() }
        let content = try #require(window.contentView)
        let track = fixture.session.project.tracks[1]
        let selection = fixture.session.selection
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        let responder = window.firstResponder
        // Find the header and toggle through the accessibility tree, then invoke the toggle's accessibility
        // action. The test exercises what VoiceOver can activate while preserving the responder.
        let group = try #require(element("track.header.\(track.id)", in: window))
        #expect(AUditControlString(group, "AXRole") == "AXGroup")
        #expect(AUditControlString(group, "AXDescription") == "\(track.name) track controls")
        let toggle = try #require(element("track.select.\(track.id)", in: group))
        #expect(element("track.actions.\(track.id)", in: group) != nil)
        #expect(AUditActivateControl(toggle, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        #expect(fixture.session.selectedTracks == Set(fixture.session.project.tracks.map(\.id)))
        #expect(fixture.session.keyboardFocusRequest == nil)
        #expect(window.firstResponder === responder)
        #expect(fixture.session.selection == selection)
        let updatedGroup = try #require(element("track.header.\(track.id)", in: window))
        #expect(element("track.select.\(track.id)", in: updatedGroup) != nil)
    }

    @Test func theHeaderGearOpensTheControlsSheetOnlyWhenAvailable() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = fixture.window(size: .init(width: 1080, height: 450))
        defer { window.close() }
        let command = EditorCommand.configureTimelineTrackHeaders
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let gear = try #require(element(command.rawValue, in: window))
        #expect(AUditControlEnabled(gear))
        #expect(AUditActivateControl(gear, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(fixture.session.trackDialog == .headerControls)
        fixture.session.trackDialog = nil
        fixture.session.busy = true
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let disabledGear = try #require(element(command.rawValue, in: window))
        #expect(!AUditControlEnabled(disabledGear))
        #expect(!fixture.session.perform(command))
        #expect(fixture.session.trackDialog == nil)
    }

    @Test func changingAHeaderOptionHidesOnlyTheInlineControl() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let window = fixture.window(size: .init(width: 1080, height: 450))
        defer { window.close() }
        let content = try #require(window.contentView)
        let track = fixture.session.project.tracks[0].id
        content.layoutSubtreeIfNeeded()
        let group = try #require(element("track.header.\(track)", in: window))
        #expect(element("track.muteTracks.\(track)", in: group) != nil)

        // Open the separate controls sheet before hiding one inline header option. The change should leave
        // that action available in the sheet.
        let controls = fixture.controlsWindow()
        defer { controls.close() }
        controls.contentView?.layoutSubtreeIfNeeded()
        let mute = try #require(element("trackHeader.mute", in: controls))
        #expect(AUditActivateControl(mute, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(fixture.defaults.object(forKey: "trackHeader.mute") as? Bool == false)
        await Task.yield()
        content.layoutSubtreeIfNeeded()

        let updated = try #require(element("track.header.\(track)", in: window))
        #expect(element("track.muteTracks.\(track)", in: updated) == nil)
        #expect(element("track.actions.\(track)", in: updated) != nil)
        #expect(fixture.session.project.tracks[0].muted == false)
    }

    @Test func captureTrackHeadersAtDocumentSizes() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let fixture = try Fixture(music: true)
        defer { fixture.close() }
        let initialSize = NSSize(width: 1080, height: 450)
        let window = fixture.window(size: initialSize)
        defer { window.close() }
        for (name, size, appearance) in [
            ("timeline", initialSize, NSAppearance.Name.aqua),
            ("track-headers-minimum-light", NSSize(width: 420, height: 320), .aqua),
            ("track-headers-minimum-dark", NSSize(width: 420, height: 320), .darkAqua),
            ("track-headers-minimum-extra-large", NSSize(width: 420, height: 320), .accessibilityHighContrastAqua),
            ("track-headers-full-screen-size", NSSize(width: 1728, height: 1117), .accessibilityHighContrastDarkAqua),
        ] {
            if name.hasSuffix("extra-large") || name.hasSuffix("full-screen-size") {
                fixture.defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
                fixture.session.trackLevels = [fixture.session.project.tracks[0].id: 0.5]
            }
            window.setContentSize(size)
            window.appearance = NSAppearance(named: appearance)
            try await waitForWaveforms(in: window, session: fixture.session, firstOnly: size.width == 420)
            try captureQualityWindow(window, name: name, appearance: appearance, includesTitlebar: true)
        }
        fixture.defaults.removeObject(forKey: EditorDisplay.Key.textSize)
        fixture.session.trackLevels = [:]
        fixture.session.trackHeadersVisible = false
        window.setContentSize(.init(width: 740, height: 470))
        window.appearance = NSAppearance(named: .darkAqua)
        try await waitForWaveforms(in: window, session: fixture.session)
        try captureQualityWindow(window, name: "track-headers-collapsed-dark", appearance: .darkAqua)

        fixture.session.trackHeadersVisible = true
        fixture.session.busy = true
        try await waitForWaveforms(in: window, session: fixture.session)
        try captureQualityWindow(window, name: "track-headers-busy-dark", appearance: .darkAqua)
        fixture.session.busy = false

        #expect(fixture.session.openBrowser())
        window.setContentSize(.init(width: 1110, height: 640))
        window.appearance = NSAppearance(named: .aqua)
        try await waitForWaveforms(in: window, session: fixture.session)
        try captureQualityWindow(window, name: "timeline-browser", appearance: .aqua, includesTitlebar: true)

        // Test the tightest combination of track status, controls and
        // meter text. Musical fixtures keep the scroll position obvious.
        fixture.session.closeBrowser()
        var project = fixture.session.project
        let folder = TrackFolder(name: "Rhythm")
        project.folders = [folder]
        project.tracks[0].name = "FM keys, left and right"
        project.tracks[0].locked = true
        project.tracks[0].height = 64
        project.tracks[0].armed = true
        project.tracks[0].input = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        project.tracks[1].folderID = folder.id
        project.tracks[1].solo = true
        fixture.defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        fixture.session.load(project)
        fixture.session.trackLevels = [project.tracks[0].id: 0.5]
        window.setContentSize(.init(width: 420, height: 320))
        try await waitForWaveforms(in: window, session: fixture.session, firstOnly: true)
        try captureQualityWindow(window, name: "track-headers-compact-state", appearance: .darkAqua)
        window.setContentSize(.init(width: 1080, height: 610))
        try await waitForWaveforms(in: window, session: fixture.session)
        try captureQualityWindow(window, name: "track-headers-folder", appearance: .aqua)

        let controls = fixture.controlsWindow()
        defer { controls.close() }
        for (name, appearance) in [("track-header-controls", NSAppearance.Name.aqua), ("track-header-controls-dark", .darkAqua)] {
            try captureQualityWindow(controls, name: name, appearance: appearance)
        }
    }

    private func element(_ identifier: String, in root: AnyObject) -> AnyObject? {
        var queue = [root]
        var visited: [ObjectIdentifier: AnyObject] = [:]
        while let item = queue.popLast() {
            let key = ObjectIdentifier(item)
            guard visited[key] == nil else { continue }
            visited[key] = item
            if AUditControlString(item, "AXIdentifier") == identifier { return item }
            queue.append(contentsOf: AUditControlChildren(item).map { $0 as AnyObject })
        }
        return nil
    }

    /// Lanes draw independently. At minimum size only the first lane is fully visible,
    /// so waiting for both would try to inspect pixels outside the window.
    private func waitForWaveforms(in window: NSWindow, session: TimelineSession, firstOnly: Bool = false) async throws {
        for track in session.project.tracks {
            try await waitForTimelineWaveform(in: window, track: track, visible: session.visibleRange)
            if firstOnly { break }
        }
    }

    @MainActor private struct Fixture {
        let domain = UUID().uuidString
        let defaults: UserDefaults
        let session: TimelineSession

        init(music: Bool = false) throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: SilentTimelinePlayback())
            let keys = UUID(), bass = UUID()
            let rate = 8000
            let length = music ? 26 * rate : 26
            let bar = music ? 4 * rate : 4
            var keysAudio = try AudioClip(samples: music ? Self.fmStereo(rate: rate, frames: length, bass: false)
                                                          : [Array(repeating: 0, count: length)], sampleRate: Double(rate))
            if music {
                keysAudio.cuePoints = [.init(frame: 0, name: "Intro"), .init(frame: bar, name: "Melody"),
                                        .init(frame: 2 * bar, name: "Break")]
            }
            let bassAudio = try AudioClip(samples: music ? Self.fmStereo(rate: rate, frames: length, bass: true)
                                                         : [Array(repeating: 0, count: length)], sampleRate: Double(rate))
            let tracks = [
                TimelineTrack(name: "FM keys", regions: [
                    TimelineRegion(asset: keys, name: "Intro and melody", start: 0, source: 0..<(3 * bar)),
                    TimelineRegion(asset: keys, name: "Reprise", start: 4 * bar, source: (4 * bar)..<length),
                ], format: .stereo),
                TimelineTrack(name: "FM bass", regions: [
                    TimelineRegion(asset: bass, name: "Bass entry", start: bar, source: bar..<(3 * bar)),
                    TimelineRegion(asset: bass, name: "Bass reprise", start: 4 * bar, source: (4 * bar)..<length),
                ], format: .stereo),
            ]
            session.load(.init(sampleRate: Double(rate), tracks: tracks, assets: [keys: keysAudio, bass: bassAudio]))
            session.selection = (bar + bar / 2)..<(3 * bar - bar / 2)
            session.visibleRange = 0..<length
        }

        func close() {
            session.close()
            defaults.removePersistentDomain(forName: domain)
        }

        func window(size: NSSize) -> NSWindow {
            let view = TimelineView(session: session)
                .defaultAppStorage(defaults)
                .background(Color(nsColor: .windowBackgroundColor))
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
            window.title = "audit-demo.auditproject"
            window.identifier = .init("AUdit.Surface.Multitrack")
            window.isReleasedWhenClosed = false
            window.setContentSize(size)
            return window
        }

        func controlsWindow() -> NSWindow {
            let controls = TrackHeaderControls()
                .defaultAppStorage(defaults)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = ShortcutSurface.hosting(controls)
            let window = NSWindow(contentViewController: host)
            window.isReleasedWhenClosed = false
            window.setContentSize(host.view.fittingSize)
            return window
        }

        private static func fmStereo(rate: Int, frames: Int, bass: Bool) -> [[Float]] {
            let melody = [261.63, 329.63, 392.00, 440.00, 392.00, 329.63, 293.66, 392.00]
            let roots = [65.41, 65.41, 73.42, 73.42, 82.41, 82.41, 73.42, 98.00]
            return [0.0, 0.8].map { detune in
                (0..<frames).map { frame in
                    let time = Double(frame) / Double(rate)
                    let beat = Int(time * 2)
                    let withinBeat = time - Double(beat) * 0.5
                    let notes = bass ? roots : melody
                    let freq = notes[beat % notes.count] + detune
                    let phase = 2 * Double.pi * freq * withinBeat
                    let envelope = min(1, 120 * withinBeat) * exp(-(bass ? 7 : 4) * withinBeat)
                    let accent = beat.isMultiple(of: 4) ? 0.78 : (beat.isMultiple(of: 2) ? 0.5 : 0.32)
                    return Float(envelope * accent * sin(phase + 2.2 * sin(phase * (bass ? 2 : 1.5))))
                }
            }
        }
    }
}

extension TrackHeaderInterfaceTests {
    @Test func automationControlsWriteMoveAndCommitOneUndoableDraft() async throws {
        let fixture = try Fixture(music: true)
        let session = fixture.session
        let manager = UndoManager()
        session.undoManager = manager
        let track = try #require(session.project.tracks.first)
        let content = MixAutomationView(session: session, track: track, close: {}).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
        window.title = MixAutomationView.title
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 632, height: 512))
        defer { window.close(); fixture.close() }
        await Task.yield()
        func controls() -> [InterfaceShortcuts.Action] {
            window.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: window)
        }
        let found = Set(controls().map(\.target))
        #expect(MixAutomationView.targets.isSubset(of: found), "\(MixAutomationView.targets.subtracting(found).map(\.title))")
        func press(_ id: String) async throws {
            let action = try #require(controls().first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › automation." + id + " — Activate") == true
            })
            try #require(action.enabled && action.perform())
            await Task.yield()
        }
        // Once values are present the placeholders disappear. The AX
        // names must still identify all four fields in the rotor.
        for (id, label) in [("frame", "Frame"), ("value", "Value"), ("fade", "Ramp frames"), ("level", "Send level (dB)")] {
            let field = try #require(element("automation." + id, in: window))
            #expect(AUditControlString(field, "AXDescription") == label)
        }
        let start = session.position
        try await press("write")
        try await press("later")
        try await press("read")
        try captureQualityWindow(window, name: "mix-automation", appearance: .aqua)
        try captureQualityWindow(window, name: "mix-automation-dark", appearance: .darkAqua)
        #expect(session.project.tracks.first?.automation == nil)
        try await press("apply")
        #expect(session.project.tracks.first?.automation?.gain.points.first?.frame == start + 1)
        manager.undo()
        #expect(session.project.tracks.first?.automation == nil)
    }
}

extension TrackHeaderInterfaceTests {
    @Test func hiddenArmedTracksAndSoloExclusionsAreSeparateFromEditEligibility() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        let folder = TrackFolder(name: "Overdubs")
        project.folders = [folder]
        project.tracks[0].solo = true
        let name = project.tracks[0].name
        project.tracks[1].name = name
        project.tracks[1].folderID = folder.id
        project.tracks[1].input = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        project.tracks[1].armed = true
        project.tracks.append(TimelineTrack(name: "Guide", muted: true, locked: true))
        session.load(project)
        session.collapsedFolders = [folder.id]
        session.selectedTracks = Set(project.tracks.map(\.id))
        session.selection = 2..<9
        var status = TrackStatus(session)
        #expect(status.rows[1].state == "Selected, hidden, silent due to solo, armed, Input 1–2")
        #expect(status.rows[2].state == "Selected, locked, muted")
        #expect(status.deletion == "Delete blocked by locked tracks 3. Guide")
        session.selectedTracks.remove(project.tracks[2].id)
        status = TrackStatus(session)
        #expect(status.deletion == "Delete closes the gap on 1. FM keys, 2. FM keys (hidden)")
        #expect(status.armed == "Armed for recording on 2. FM keys (hidden) · Input 1–2")
        var revealed: UUID?
        let view = TrackStatusView(session: session) { revealed = $0 }.shortcutScope(TrackStatusView.title)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 530, height: 410))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        session.panels.page = .status
        try inspectEditSheet(ProjectInspector(session: session).defaultAppStorage(session.defaults), "track-status", 350, 550)
        try inspectEditSheet(ProjectInspector(session: session).defaultAppStorage(session.defaults), "track-status-small", 290, 245)
        try captureQualityWindow(window, name: "track-status-dark", appearance: .darkAqua)
        let controls = InterfaceShortcuts().controls(in: window)
        let found = Set(controls.map(\.target))
        let done = ShortcutTarget(kind: "control", context: TrackStatusView.title, name: "status.done", action: "Activate")
        let arm = ShortcutTarget(kind: "control", context: TrackStatusView.title, name: "status.arm", action: "Activate")
        #expect(TrackStatusView.targets.subtracting([done, arm]).isSubset(of: found))
        #expect(!found.contains(arm))
        let solo = try #require(controls.first { $0.target == ShortcutTarget(kind: "control", context: TrackStatusView.title,
                                                                           name: "status.solo", action: "Activate") })
        try #require(solo.enabled && solo.perform())
        #expect(!session.project.tracks[0].solo)
        #expect(!TrackStatus(session).rows[1].excluded)
        // Only the document that owns this inspector can request focus
        // on a lane. The status page reports its destination to the owner.
        let reveal = try #require(element("status.reveal", in: window))
        let previous = session.keyboardFocusRequest
        #expect(AUditActivateControl(reveal, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        #expect(revealed == project.tracks[0].id)
        #expect(session.keyboardFocusRequest == previous)
    }
}

extension TrackHeaderInterfaceTests {
    @Test func sideBySideAnalysisLeavesRoomForOtherOpenPanes() {
        let ordinary = CGSize(width: 1100, height: 625)
        #expect(EditorPaneLayout.analysisWidth(in: ordinary, inspector: false, browser: false) == 330)
        #expect(EditorPaneLayout.analysisWidth(in: ordinary, inspector: true, browser: false) == nil)
        #expect(EditorPaneLayout.analysisWidth(in: ordinary, inspector: false, browser: true) == nil)
        #expect(EditorPaneLayout.analysisWidth(in: .init(width: 1728, height: 880), inspector: true, browser: true) == 352)
        #expect(!EditorPaneLayout.sideInspector(in: .init(width: 420, height: 320)))
        #expect(EditorPaneLayout.sideInspector(in: ordinary))
    }

    @Test func inspectorPinsIdentityAcrossReorderRenameDeletionAndUndo() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let manager = UndoManager()
        manager.groupsByEvent = false
        session.undoManager = manager
        var project = session.project
        let track = project.tracks[0]
        let clip = try #require(track.regions.first)
        session.selectedRegion = clip.id
        session.panels.pin = session.panels.target(session)
        #expect(session.panels.pin == .clip(clip.id))
        session.selectTrack(project.tracks[1].id)
        project.tracks[0].name = "Renamed"
        project.tracks.reverse()
        manager.beginUndoGrouping()
        try #require(session.commit(project, action: "Reorder"))
        manager.endUndoGrouping()
        #expect(session.panels.target(session)?.resolve(in: session.project)?.track.name == "Renamed")
        manager.beginUndoGrouping()
        session.removeTracks([track.id])
        manager.endUndoGrouping()
        #expect(session.panels.target(session)?.resolve(in: session.project) == nil)
        manager.undo()
        #expect(session.panels.target(session)?.resolve(in: session.project)?.clip == clip)
        session.panels.pin = .track(track.id)
        #expect(session.panels.target(session)?.resolve(in: session.project)?.track.id == track.id)
    }

    @Test func projectOverviewKeepsTimeSelectionAndHeadWhileRevealingBothEnds() async throws {
        let fixture = try Fixture(music: true)
        defer { fixture.close() }
        let session = fixture.session
        let track = session.project.tracks[0]
        let selection = session.selection
        let initial = session.position
        session.visibleRange = 0..<96_000
        session.centreOverview(on: session.duration)
        #expect(session.visibleRange == 112_000..<208_000)
        session.centreOverview(on: 0)
        #expect(session.visibleRange == 0..<96_000)
        #expect(session.position == initial)
        #expect(session.selection == selection)
        let clip = NSWindow(contentViewController: ShortcutSurface.hosting(
            ClipInspector(session: session, trackID: track.id, region: track.regions[0])))
        clip.isReleasedWhenClosed = false
        defer { clip.close() }
        clip.setContentSize(.init(width: 498, height: 490))
        try captureQualityWindow(clip, name: "clip-inspector", appearance: .aqua)
        try captureQualityWindow(clip, name: "clip-inspector-dark", appearance: .darkAqua)
        session.selectedRegion = track.regions[0].id
        session.panels.overview = true
        session.panels.inspector = .beside
        session.panels.pin = session.panels.target(session)
        let window = fixture.window(size: NSSize(width: 1290, height: 625))
        defer { window.close() }
        try await waitForWaveforms(in: window, session: session)
        try captureQualityWindow(window, name: "project-inspector", appearance: .aqua)
        try captureQualityWindow(window, name: "project-inspector-dark", appearance: .darkAqua)
        let found = Set(InterfaceShortcuts().controls(in: window).map(\.target))
        #expect(TimelineWorkspaceButtons.targets.isSubset(of: found),
                "\(TimelineWorkspaceButtons.targets.subtracting(found).map(\.title))")
        window.setContentSize(.init(width: 420, height: 320))
        // A narrow dock must preserve the track and the pinned clip. Only
        // opening its details temporarily replaces the timeline.
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitForWaveforms(in: window, session: session, firstOnly: true)
        try captureQualityWindow(window, name: "project-inspector-compact", appearance: .accessibilityHighContrastDarkAqua)
        let compact = InterfaceShortcuts().controls(in: window)
        let details = try #require(compact.first {
            $0.target == ShortcutTarget(kind: "control", context: "Multitrack", name: "inspector.details", action: "Activate")
        })
        try #require(details.enabled && details.perform())
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let back = try #require(element("inspector.return", in: window))
        try #require(AUditActivateControl(back, #selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        await Task.yield()
        try await waitForWaveforms(in: window, session: session, firstOnly: true)
        #expect(session.panels.inspector == .beside)
        #expect(session.panels.pin == .clip(track.regions[0].id))
        #expect(element("inspector.details", in: window) != nil)
        window.setContentSize(.init(width: 1290, height: 625))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(element("inspector.details", in: window) == nil)
        #expect(element("inspector.pin", in: window) != nil)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(ProjectInspector(session: session), sizing: []))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 290, height: 480))
        panel.identifier = .init("AUdit.Surface." + ProjectInspector.title)
        session.panels.inspector = .detached
        try captureQualityWindow(panel, name: "project-inspector-window", appearance: .aqua)
        let controls = found.union(InterfaceShortcuts().controls(in: panel).map(\.target))
        for (name, action) in [("inspector.pin", "Activate"), ("inspector.return", "Activate"),
                               ("inspector.clip.start", "Focus"), ("inspector.clipGain", "Focus"),
                               ("inspector.inShape", "Activate"), ("inspector.clip", "Activate")] {
            for scope in [ProjectInspector.title, "Multitrack"] {
                let target = ShortcutTarget(kind: "control", context: scope, name: name, action: action)
                #expect(ProjectInspector.targets.contains(target))
                #expect(controls.contains(target), "Missing \(name) in \(scope)")
            }
        }
    }
}

extension TrackHeaderInterfaceTests {
    @Test func trackAndClipDefaultsOnlyAffectNewMaterial() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let defaults = fixture.defaults
        defaults.set("stereo", forKey: "newTrack.format")
        defaults.set("Voice", forKey: "newTrack.prefix")
        defaults.set(124, forKey: "newTrack.height")
        defaults.set(true, forKey: "newTrack.linked")
        defaults.set("Smooth", forKey: "newTrack.interpolation")
        defaults.set(ClipOverlap.prevent.rawValue, forKey: "newClip.overlap")
        defaults.set(0.0005, forKey: "fade.in")
        defaults.set(0.001, forKey: "fade.out")
        defaults.set(true, forKey: "fade.logIn")
        session.addTrack()
        let new = try #require(session.selectedTrack)
        #expect(new.name == "Voice 3")
        #expect(new.height == 124)
        #expect(new.format == .stereo)
        #expect(new.initialRamp == .smooth)
        #expect(new.editGroup != nil)
        session.addTrack(format: .mono)
        #expect(session.selectedTrack?.format == .mono)
        #expect(session.selectedTrack?.editGroup == new.editGroup)
        let old = session.project.tracks[0]
        #expect(old.initialRamp == .linear)
        #expect(old.height == nil)
        #expect(old.editGroup == nil)
        let original = try #require(old.regions.first)
        let fresh = session.freshClip(original)
        #expect(fresh.fadeIn == 4 && fresh.fadeOut == 8)
        #expect(fresh.fadeInShape == .logarithmic)
        #expect(fresh.overlapBehaviour == ClipOverlap.prevent.rawValue)
        #expect(original.fadeIn == 0 && original.fadeOut == 0 && original.overlapBehaviour == nil)
        defaults.set(0, forKey: "newTrack.height")
        defaults.set("Linear", forKey: "newTrack.interpolation")
        #expect(session.laneHeight(new, compact: true) == 124)
        #expect(session.selectedTrack?.initialRamp == .smooth)
        session.groupSelection(false)
        #expect(session.selectedTrack?.editGroup == nil)
    }

    @Test func mixerBankingAndControlsReachCurrentTrackAndMaster() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        for i in 1...12 { project.tracks.append(TimelineTrack(name: "Microphone \(i)")) }
        project.tracks[1].input = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
        project.tracks[1].automation = TrackAutomation(output: project.tracks[2].id)
        session.load(project)
        session.trackLevels = [project.tracks[0].id: 0.51, project.tracks[1].id: 0.18]
        session.masterLevels = [0.52, 0.71]
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(MixerView(session: session), sizing: []))
        panel.isReleasedWhenClosed = false
        panel.identifier = .init("AUdit.Surface.Mixer")
        defer { panel.close() }
        panel.setContentSize(.init(width: 864, height: 420))
        await Task.yield()
        func controls() -> [InterfaceShortcuts.Action] {
            panel.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: panel)
        }
        let found = Set(controls().map(\.target))
        // Setup and Arm are mutually exclusive on the active strip.
        #expect(found.contains(MixerView.command("strip.setupInput", "Set Up Input…")))
        #expect(!found.contains(MixerView.command("strip.arm", "Arm for Recording")))
        func activate(_ id: String, _ command: String = "Activate") async throws {
            let target = ShortcutTarget(kind: "control", context: MixerPanel.title, name: id, action: command)
            let action = try #require(controls().first { $0.target == target })
            try #require(action.enabled && action.perform())
            await Task.yield()
        }
        let target = session.selectedTracks
        let focus = session.keyboardFocusTrack
        try await activate("mixer.next")
        #expect(session.selectedTracks == target)
        #expect(session.keyboardFocusTrack == focus)
        let all = found.union(controls().map(\.target))
        #expect(MixerView.targets.isSubset(of: all), "\(MixerView.targets.subtracting(all).map(\.title))")
        try await activate("strip.solo")
        #expect(session.project.tracks[1].solo && !session.project.tracks[0].solo)
        try await activate("strip.arm")
        #expect(session.project.tracks[1].armed && !session.project.tracks[0].armed)
        try await activate("strip.gain.slider", "Decrease")
        #expect(session.project.tracks[1].gainDB == -0.1 && session.project.tracks[0].gainDB == 0)
        try await activate("master.gain.slider", "Decrease")
        #expect(session.project.masterGainDB < 0)
        session.playbackPeakHold.update(.init(tracks: session.trackLevels, master: session.masterLevels), at: 0, profiles: .init())
        await Task.yield()
        try captureQualityWindow(panel, name: "mixer", appearance: .aqua)
        try await activate("meter.reset.master.1")
        #expect(session.playbackPeakHold.master[1] == nil && session.playbackPeakHold.master[0]?.peak == 0.52)
        let track = project.tracks[1].id
        session.playbackPeakHold.input.update(.init(values: [track: 0.82]), at: 0)
        session.checkingInputs = true
        await Task.yield()
        try await activate("strip.reset")
        #expect(session.playbackPeakHold.input.held[track] == nil && session.playbackPeakHold.tracks[track]?.peak == 0.18)
        session.checkingInputs = false
        await Task.yield()
        try await activate("mixer.bankForward")
        try await activate("strip.gain.slider", "Decrease")
        #expect(session.project.tracks[4].gainDB == -0.1)
        try await activate("mixer.bankBack")
        try await activate("strip.gain.slider", "Increase")
        #expect(session.project.tracks[0].gainDB == 0.1)
        #expect(session.selectedTracks == target)
        #expect(session.keyboardFocusTrack == focus)
        #expect(session.project.tracks[1].armed && session.project.tracks[1].solo)
        panel.setContentSize(MixerPanel.minimumSize)
        try captureQualityWindow(panel, name: "mixer-minimum-dark", appearance: .darkAqua)
        panel.setContentSize(.init(width: 1630, height: 510))
        try captureQualityWindow(panel, name: "mixer-large-dark", appearance: .accessibilityHighContrastDarkAqua)
    }
}

extension TrackHeaderInterfaceTests {
    @Test func automationMovesSelectedPointsTogetherWithoutCrossingOtherPointsOrLocks() async throws {
        let fixture = try Fixture(music: true)
        defer { fixture.close() }
        let session = fixture.session
        let manager = UndoManager()
        manager.groupsByEvent = false
        session.undoManager = manager
        let track = session.project.tracks[0]
        var envelope = MixEnvelope(points: [
            .init(frame: 24_000, value: -3, ramp: .smooth), .init(frame: 64_000, value: -22),
            .init(frame: 88_000, value: -9, ramp: .hold), .init(frame: 188_000, value: 0)
        ])
        let selection = AutomationSelection(parameter: .gain, frames: [24_000, 64_000])
        manager.beginUndoGrouping()
        try #require(session.writeLane(envelope, on: track, selection: selection))
        manager.endUndoGrouping()
        #expect(envelope.moving(selection.frames, by: 24_000, amount: 0, within: -96...24, duration: session.duration) == nil)
        #expect(envelope.moving(selection.frames, by: .max, amount: 0, within: -96...24, duration: session.duration) == nil)
        #expect(envelope.moving(selection.frames, by: 0, amount: 29, within: -96...24, duration: session.duration) == nil)
        session.toggleAutomationLane(track.id)
        let window = fixture.window(size: NSSize(width: 1160, height: 680))
        defer { window.close() }
        try await waitForWaveforms(in: window, session: session)
        try captureQualityWindow(window, name: "track-automation", appearance: .aqua)
        try captureQualityWindow(window, name: "track-automation-dark", appearance: .darkAqua)
        let controls = InterfaceShortcuts().controls(in: window)
        let found = Set(controls.map(\.target))
        #expect(AutomationLane.targets.isSubset(of: found), "\(AutomationLane.targets.subtracting(found).map(\.title))")
        let move = try #require(controls.first {
            $0.target == ShortcutTarget(kind: "control", context: "Multitrack", name: "envelope.later", action: "Activate")
        })
        manager.beginUndoGrouping()
        let moved = move.enabled && move.perform()
        manager.endUndoGrouping()
        try #require(moved)
        #expect(session.project.tracks[0].automation?.gain.points.map(\.frame) == [24_001, 64_001, 88_000, 188_000])
        manager.undo()
        #expect(session.project.tracks[0].automation?.gain == envelope)
        manager.beginUndoGrouping()
        session.updateTrack(track.id, action: "Lock") { $0.locked = true }
        manager.endUndoGrouping()
        envelope.points.removeAll()
        #expect(!session.writeLane(envelope, on: session.project.tracks[0], selection: selection))
        #expect(session.project.tracks[0].automation?.gain.points.count == 4)
    }
}

extension TrackHeaderInterfaceTests {
    @Test func sharedInspectorEditsRequireEveryTrackAndUndoAsOneOperation() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let manager = UndoManager()
        manager.groupsByEvent = false
        session.undoManager = manager
        var project = session.project
        project.tracks[1].gainDB = -8
        session.load(project)
        let ids = Set(project.tracks.map(\.id))
        session.selectedTracks = ids
        #expect(session.panels.target(session) == .tracks(ids))
        #expect(session.panels.inspector == .closed)
        let selection = session.selection
        manager.beginUndoGrouping()
        try #require(session.editInspectedTracks(ids, action: "Track Gain") { $0.gainDB = -4 })
        manager.endUndoGrouping()
        #expect(session.project.tracks.map(\.gainDB) == [-4, -4])
        #expect(session.selectedTracks == ids && session.selection == selection)
        manager.undo()
        #expect(session.project.tracks.map(\.gainDB) == [0, -8])
        #expect(!manager.canUndo)
        project.tracks[1].locked = true
        session.load(project)
        #expect(!session.editInspectedTracks(ids, action: "Pan") { $0.pan = 0.6 })
        #expect(!session.editInspectedTracks(ids.union([UUID()]), action: "Colour") { $0.colour = "Red" })
        #expect(session.project.tracks.allSatisfy { $0.pan == 0 && $0.colour == nil })
        #expect(!manager.canUndo)
    }

    @Test func inspectedClipMoveRespectsLinksAndAStaleSource() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        let group = UUID()
        for i in project.tracks.indices { project.tracks[i].editGroup = group }
        session.load(project)
        let track = project.tracks[0]
        let clip = try #require(track.regions.first)
        let previous = project.tracks[1].regions.map(\.start)
        #expect(!session.positionInspectedClip(clip, on: track.id, at: Int.max))
        try #require(session.positionInspectedClip(clip, on: track.id, at: 2))
        #expect(session.project.tracks[0].regions[0].start == 2)
        #expect(session.project.tracks[1].regions.map(\.start) != previous)
        #expect(!session.positionInspectedClip(clip, on: track.id, at: 3))
    }

    @Test func editingTrimmedSourceMarkerUsesProjectFramesAndProtectsOtherTracks() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.session
        let target = SelectionEndsTarget.project(session)
        var project = session.project
        let track = project.tracks[0]
        var region = try #require(track.regions.first)
        region.start = 5
        region.source = 3..<10
        project.tracks[0].regions = [region]
        project.assets[region.asset]?.cuePoints = [.init(frame: 4, name: "Intro"), .init(frame: 6, name: "Verse")]
        session.load(project)
        let marker = try #require(target.markers.first)
        #expect(marker.position == 6)
        #expect(!target.update(marker, name: "Intro", position: 4))
        #expect(!target.update(marker, name: "Intro", position: 8))
        try #require(target.update(marker, name: "Introduction", position: 7))
        let updated = try #require(session.project.assets[region.asset]?.cuePoints.first)
        #expect(updated.frame == 5 && updated.name == "Introduction")
        #expect(!target.update(marker, name: "Old", position: 6))
        region.id = UUID()
        project.tracks[1].regions.append(region)
        project.tracks[1].locked = true
        session.load(project)
        #expect(target.markers.allSatisfy { $0.locked })
        let locked = try #require(target.markers.first)
        #expect(!target.update(locked, name: "Locked", position: 7))
        project.tracks[1].locked = false
        let unavailable = try #require(project.assets[region.asset])
        project.assets[region.asset] = nil
        project.missingMedia[region.asset] = .init(frames: unavailable.frameCount, channels: unavailable.channelCount,
                                                   cues: unavailable.cuePoints)
        session.load(project)
        let missing = try #require(target.markers.first)
        #expect(missing.locked)
        #expect(!target.update(missing, name: "Absent", position: missing.position))
    }

    @Test func inspectorFollowsSelectionWithoutChangingItOrStealingKeyboardFocus() async throws {
        let fixture = try Fixture(music: true)
        defer { fixture.close() }
        let session = fixture.session
        var project = session.project
        project.tracks[0].gainDB = -3
        project.tracks[1].colour = "Orange"
        session.load(project)
        let window = fixture.window(size: .init(width: 1180, height: 680))
        defer { window.close() }
        try await waitForWaveforms(in: window, session: session)
        let lane = try #require(window.firstResponder as? LaneResponder)
        let time = session.selection
        try #require(session.perform(.toggleInspector))
        func requireControl(_ id: String) async throws -> AnyObject {
            let deadline = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < deadline {
                window.contentView?.layoutSubtreeIfNeeded()
                if let found = element(id, in: window) { return found }
                await withCheckedContinuation { continuation in RunLoop.main.perform { continuation.resume() } }
            }
            return try #require(element(id, in: window), "Missing \(id)")
        }
        _ = try await requireControl("inspector.trackName")
        try captureQualityWindow(window, name: "inspector-track", appearance: .aqua)
        let selected = Set(project.tracks.map(\.id))
        session.selectedTracks = selected
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        _ = try await requireControl("inspector.trackGain")
        #expect(element("inspector.trackName", in: window) == nil)
        #expect(window.firstResponder === lane)
        try captureQualityWindow(window, name: "inspector-mixed", appearance: .darkAqua)
        try #require(session.perform(.showTrackStatus))
        _ = try await requireControl("status.tracks")
        try captureQualityWindow(window, name: "inspector-status", appearance: .aqua)
        #expect(session.panels.page == .status)
        try #require(session.perform(.selectionDetails))
        _ = try await requireControl("editTarget.ripple")
        #expect(session.panels.page == .selection)
        #expect(session.selectedTracks == selected && session.selection == time)
        #expect(window.firstResponder === lane && !window.isVisible)
        let actions = InterfaceShortcuts().controls(in: window)
        let ripple = try #require(actions.first { $0.target == ShortcutTarget(kind: "control", context: EditTargetSheet.scope,
                                                                            name: "editTarget.ripple", action: "Activate") })
        let previous = session.closesGapAfterDelete
        try #require(ripple.enabled && ripple.perform())
        #expect(session.closesGapAfterDelete != previous)
        session.panels.page = .markers
        _ = try await requireControl("inspector.markerName")
        try captureQualityWindow(window, name: "inspector-markers", appearance: .accessibilityHighContrastDarkAqua)
    }
}
