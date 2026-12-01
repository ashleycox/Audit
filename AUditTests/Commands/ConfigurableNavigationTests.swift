import AppKit
import Testing
@testable import AUdit

@MainActor struct ConfigurableNavigationTests {
    private let suite = UUID().uuidString
    private let defaults: UserDefaults

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    @Test func fineAndCoarseCommandsUseTheirOwnUnitsInWaveformsAndProjects() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("frames", forKey: NavigationDistance.seek.unitKey)
        defaults.set(3, forKey: NavigationDistance.seek.key(.frames))
        defaults.set(0.25, forKey: "skipSeconds")
        defaults.set("frames", forKey: NavigationDistance.fineEdge.unitKey)
        defaults.set(2, forKey: NavigationDistance.fineEdge.key(.frames))
        defaults.set("milliseconds", forKey: NavigationDistance.coarseEdge.unitKey)
        // At 100 Hz the coarse 200 ms setting is 20 frames, distinct from the two-frame fine step and three-
        // frame seek step. Use the same rate in both editors to compare results.
        defaults.set(200, forKey: NavigationDistance.coarseEdge.key(.milliseconds))
        let clip = try AudioClip.silence(frames: 100, sampleRate: 100, channels: 1)
        let muted = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let sound = EditorSession(clip: clip, displayName: "Steps", speech: muted, defaults: defaults)
        let timeline = TimelineSession(speech: muted, defaults: defaults)
        defer { sound.close(); timeline.close() }
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Audio", start: 0, source: 0..<100)
        timeline.load(.init(sampleRate: 100, tracks: [.init(name: "Voice", regions: [region])], assets: [asset: clip]))
        for command: EditorCommand in [.seekForward, .skipForward, .nudgeStartLater, .coarseFinishEarlier] {
            #expect(sound.canPerform(command) && timeline.canPerform(command))
            sound.perform(command)
            #expect(timeline.perform(command))
        }
        #expect(sound.position == 28 && timeline.position == 28)
        #expect(sound.selection == 2..<80 && timeline.selection == 2..<80)
        let empty = EditorSession(clip: .empty, displayName: "Empty", speech: muted, defaults: defaults)
        defer { empty.close() }
        #expect(!empty.canPerform(.coarseFinishLater))
        sound.documentAllowsEdits = { false }
        #expect(!sound.canPerform(.coarseFinishEarlier))
    }

    @Test func projectAndTrackCuesShareWaveformIntervalAndBracketSemantics() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var audio = try AudioClip.silence(frames: 200, sampleRate: 100, channels: 1)
        audio.cuePoints = [.init(frame: 24, name: "Take"), .init(frame: 70, name: "Credit")]
        let id = UUID()
        let track = TimelineTrack(name: "Host", regions: [.init(asset: id, name: "Interview", start: 6, source: 10..<110)])
        var project = TimelineProject(sampleRate: 100, tracks: [track], assets: [id: audio])
        project.projectCues = [.init(frame: 20, name: "Opening"), .init(frame: 50, name: "Chapter")]
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let timeline = TimelineSession(speech: speech, defaults: defaults)
        defer { timeline.close() }
        #expect(!timeline.canPerform(.nextCueRange))
        timeline.load(project)
        timeline.selectedTracks = []
        timeline.selection = 0..<0
        let lane = LaneResponder(session: timeline, track: track)
        lane.shortcuts = ShortcutStore(defaults: defaults)
        try lane.shortcuts.assign(.init("b"), to: .nextCueRange)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        lane.keyDown(with: key)
        #expect(timeline.selection == 0..<20)
        #expect(timeline.perform(.nextCueRange) && timeline.selection == 20..<50)
        #expect(timeline.perform(.previousCueRange) && timeline.selection == 0..<20)
        #expect(timeline.perform(.startToNextCue) && timeline.selection == 20..<20)
        #expect(timeline.perform(.startToNextCue) && timeline.selection == 50..<106)
        #expect(timeline.perform(.finishToPreviousCue) && timeline.selection == 50..<66)
        #expect(timeline.perform(.finishToPreviousCue) && timeline.selection == 50..<50)
        #expect(timeline.perform(.finishToPreviousCue) && timeline.selection == 0..<20)
        #expect(!timeline.canPerform(.startToPreviousCue))
        #expect(timeline.perform(.finishToNextCue) && timeline.selection == 0..<50)
        #expect(timeline.position == 0 && timeline.project.projectCues == project.projectCues)
        timeline.busy = true
        #expect(!timeline.canPerform(.nextCueRange) && !timeline.perform(.finishToNextCue))
    }

    @Test func spokenCueContextIncludesCoincidentNamesAndReflectsTrackSelection() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var main = try AudioClip.silence(frames: 100, sampleRate: 100, channels: 1)
        var safety = main
        main.cuePoints = [.init(frame: 20, name: "Question")]
        safety.cuePoints = [.init(frame: 30, name: "Backup marker")]
        let a = UUID(), b = UUID()
        let one = TimelineTrack(name: "Host", regions: [.init(asset: a, name: "Interview", start: 0, source: 0..<100)])
        var two = TimelineTrack(name: "Backup", regions: [.init(asset: b, name: "Safety", start: 0, source: 0..<100)])
        two.muted = true
        var project = TimelineProject(sampleRate: 100, tracks: [one, two], assets: [a: main, b: safety])
        project.projectCues = [.init(frame: 20, name: "Opening")]
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let timeline = TimelineSession(speech: speech, defaults: defaults)
        defer { timeline.close() }
        timeline.load(project)
        timeline.selectedTracks = []
        #expect(speech.positionContext?(19, .cue) == nil)
        #expect(speech.positionContext?(65, .cue) == "Marker Opening, Marker Question")
        timeline.selectedTracks = [two.id]
        #expect(speech.positionContext?(25, .cue) == "Marker Opening")
        #expect(speech.positionContext?(65, .cue) == "Marker Backup marker")
        project.projectCues[0].name = "Introductions"
        timeline.load(project)
        #expect(speech.positionContext?(25, .cue) == "Marker Introductions, Marker Question")
    }

    @Test func assigningACoarseEdgeShortcutMovesTheBoundaryThroughTheWaveformResponder() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("frames", forKey: NavigationDistance.coarseEdge.unitKey)
        defaults.set(5, forKey: NavigationDistance.coarseEdge.key(.frames))
        let clip = try AudioClip.silence(frames: 40, sampleRate: 100, channels: 1)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: clip, displayName: "Coarse shortcut", speech: speech, defaults: defaults)
        defer { editor.close() }
        let bindings = ShortcutStore(defaults: defaults)
        // Give the coarse finish edit a dedicated chord and route it through the waveform responder. This
        // exercises the configured five-frame step in the same path a keyboard user takes.
        try bindings.assign(.init("b"), to: .coarseFinishEarlier)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 220), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let surface = WaveformInput(frame: window.contentLayoutRect)
        surface.session = editor
        surface.shortcuts = bindings
        window.contentView = surface
        try #require(window.makeFirstResponder(surface))
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        surface.keyDown(with: key)
        #expect(editor.selection == 0..<35 && editor.position == 0)
        editor.documentAllowsEdits = { false }
        #expect(!editor.canPerform(.coarseFinishEarlier) && !window.isVisible)
    }

    @Test func snappingUsesTheChosenChannelWithinTheChosenRadius() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip(samples: [[-1, 1, 1, 1, 1, 1], [-1, -1, -1, -1, 1, 1]], sampleRate: 1000)
        defaults.set(true, forKey: "snapMarkersToZero")
        defaults.set(2, forKey: "snapReference")
        defaults.set(1.0, forKey: "snapSearchMS")
        let session = EditorSession(clip: clip, displayName: "Snap", defaults: defaults)
        defer { session.close() }
        #expect(session.markerFrame(2) == 2)
        defaults.set(2.0, forKey: "snapSearchMS")
        #expect(session.markerFrame(2) == 4)
        defaults.set(9, forKey: "snapReference")
        #expect(session.markerFrame(2) == 1)
    }

    @Test func unlinkedCutPreviewUsesIndependentAmountsOfAudioOnEachSide() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(0.2, forKey: "cutPreviewBefore")
        defaults.set(0.4, forKey: "cutPreviewAfter")
        defaults.set(false, forKey: "cutPreviewLinked")
        let clip = try AudioClip.silence(frames: 80, sampleRate: 10, channels: 1)
        let playback = SilentPlayback()
        let session = EditorSession(clip: clip, displayName: "Preview", defaults: defaults, audio: playback)
        defer { session.close() }
        session.select(20..<30)
        session.perform(.previewCut)
        #expect(playback.sequence?.ranges == [18..<20, 30..<34])
    }

    @Test func fixedOpeningZoomAndScrollingLeaveSelectionIntact() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "openingZoomCustom")
        defaults.set(0.5, forKey: "openingZoomSeconds")
        defaults.set("fixed", forKey: "followPlayhead")
        let clip = try AudioClip.silence(frames: 100, sampleRate: 100, channels: 1)
        let session = EditorSession(clip: clip, displayName: "View", defaults: defaults)
        defer { session.close() }
        #expect(session.visibleRange == 0..<50)
        session.seek(to: 60)
        #expect(session.visibleRange == 0..<50 && session.selection == 0..<100)
        defaults.set("centre", forKey: "followPlayhead")
        session.seek(to: 60)
        #expect(session.visibleRange == 35..<85)
    }
}
