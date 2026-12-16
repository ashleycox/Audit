import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TrackHeaderInterfaceTests {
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
            try await waitForWaveform(in: window, track: track, visible: session.visibleRange)
            if firstOnly { break }
        }
    }

    private func waitForWaveform(in window: NSWindow, track: TimelineTrack, visible: Range<Int>) async throws {
        let content = try #require(window.contentView)
        let region = try #require(track.regions.first)
        func lane(in view: NSView) -> LaneResponder? {
            if let input = view as? LaneResponder, input.track.id == track.id { return input }
            return view.subviews.lazy.compactMap { lane(in: $0) }.first
        }
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            await Task.yield()
            content.layoutSubtreeIfNeeded()
            guard let input = lane(in: content), input.bounds.width > 10,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.convert(input.bounds, from: input)) else { continue }
            content.cacheDisplay(in: content.convert(input.bounds, from: input), to: bitmap)
            let first = (region.start + region.source.count / 5 - visible.lowerBound) * bitmap.pixelsWide / visible.count
            let last = (region.start + region.source.count * 2 / 5 - visible.lowerBound) * bitmap.pixelsWide / visible.count
            let columns = (first..<last).clamped(to: 0..<bitmap.pixelsWide)
            if timelineWaveformIsDrawn(bitmap, in: input, channels: 2, columns: columns) { return }
        } while ContinuousClock.now < deadline
        Issue.record("The FM waveform did not render offscreen.")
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
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(TrackStatusView(session: session)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 530, height: 410))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "track-status", appearance: .aqua)
        try captureQualityWindow(window, name: "track-status-dark", appearance: .darkAqua)
        let controls = InterfaceShortcuts().controls(in: window)
        let found = Set(controls.map(\.target))
        #expect(TrackStatusView.targets.isSubset(of: found), "\(TrackStatusView.targets.subtracting(found).map(\.title))")
        let solo = try #require(controls.first { $0.target == ShortcutTarget(kind: "control", context: TrackStatusView.title,
                                                                           name: "status.solo", action: "Activate") })
        try #require(solo.enabled && solo.perform())
        #expect(!session.project.tracks[0].solo)
        #expect(!TrackStatus(session).rows[1].excluded)
    }
}

extension TrackHeaderInterfaceTests {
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
        try captureQualityWindow(window, name: "project-inspector-compact", appearance: .accessibilityHighContrastDarkAqua)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(ProjectInspector(session: session), sizing: []))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 290, height: 480))
        panel.identifier = .init("AUdit.Surface." + ProjectInspector.title)
        session.panels.inspector = .detached
        try captureQualityWindow(panel, name: "project-inspector-window", appearance: .aqua)
        let controls = found.union(InterfaceShortcuts().controls(in: panel).map(\.target))
        #expect(ProjectInspector.targets.isSubset(of: controls), "\(ProjectInspector.targets.subtracting(controls).map(\.title))")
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
        panel.setContentSize(.init(width: 988, height: 394))
        await Task.yield()
        func controls() -> [InterfaceShortcuts.Action] {
            panel.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: panel)
        }
        let found = Set(controls().map(\.target))
        #expect(MixerView.targets.isSubset(of: found), "\(MixerView.targets.subtracting(found).map(\.title))")
        func activate(_ id: String, _ command: String = "Activate") async throws {
            let target = ShortcutTarget(kind: "control", context: MixerPanel.title, name: id, action: command)
            let action = try #require(controls().first { $0.target == target })
            try #require(action.enabled && action.perform())
            await Task.yield()
        }
        try await activate("mixer.next")
        #expect(session.selectedTrack?.id == project.tracks[1].id)
        try await activate("strip.solo")
        #expect(session.selectedTrack?.solo == true)
        try await activate("strip.arm")
        #expect(session.selectedTrack?.armed == true)
        try await activate("strip.gain.slider", "Decrease")
        #expect((session.selectedTrack?.gainDB ?? 0) < 0)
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
        #expect(session.selectedTrack?.id == project.tracks[4].id)
        try await activate("mixer.bankBack")
        #expect(session.selectedTrack?.id == project.tracks[0].id)
        panel.setContentSize(.init(width: 446, height: 264))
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
