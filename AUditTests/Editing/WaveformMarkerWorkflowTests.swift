import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct WaveformMarkerWorkflowTests {
    @Test func markerNavigationUsesTheAudibleKeypressAndLeavesBracketsUntouched() throws {
        let player = SilentPlayback()
        var clip = try AudioClip.silence(frames: 30, sampleRate: 1_000, channels: 1)
        clip.cuePoints = [.init(frame: 0, name: "Start"), .init(frame: 8, name: "First"), .init(frame: 20, name: "Last")]
        let session = EditorSession(clip: clip, displayName: "Marker navigation", audio: player)
        defer { session.close() }
        session.select(2..<5)
        session.play(rate: 1, from: 0)
        // The sampled playback position is already past the final cue, while the event was heard just before
        // it. This distinguishes ordinary availability from event-aware marker navigation.
        player.elapsedFrames = 21
        player.eventFrame = 19
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45))
        #expect(!session.canPerform(.nextMarker))
        session.perform(.nextMarker, inputEvent: event)
        #expect(session.position == 20 && player.start == 20)
        session.perform(.previousMarker)
        #expect(session.position == 8 && session.selection == 2..<5)
    }

    @Test func renameLastMarkerFollowsItThroughMoveAndUndo() throws {
        let clip = try AudioClip.silence(frames: 30, sampleRate: 1_000, channels: 1)
        let session = EditorSession(clip: clip, displayName: "Last marker")
        defer { session.close() }
        let history = UndoManager()
        history.groupsByEvent = false
        session.undoManager = history
        #expect(!session.canPerform(.renameLastMarker))
        history.beginUndoGrouping()
        session.addMarker(at: 5)
        history.endUndoGrouping()
        history.beginUndoGrouping()
        session.addMarker(at: 10)
        history.endUndoGrouping()
        session.addMarker(at: 5)
        session.seek(to: 25)
        session.perform(.renameLastMarker)
        #expect(session.navigation.dialog == .renameLastMarker(10) && session.position == 25)
        history.beginUndoGrouping()
        session.editCue(at: 10, to: 15, name: "Voice")
        history.endUndoGrouping()
        session.perform(.renameLastMarker)
        #expect(session.navigation.dialog == .renameLastMarker(15))
        session.perform(.undo)
        session.perform(.renameLastMarker)
        #expect(session.navigation.dialog == .renameLastMarker(10))
        session.perform(.undo)
        session.perform(.renameLastMarker)
        #expect(session.navigation.dialog == .renameLastMarker(5))
        session.perform(.redo)
        session.perform(.renameLastMarker)
        #expect(session.navigation.dialog == .renameLastMarker(10))
    }

    @Test func auditionAroundMarkerUsesBothSidesWithinTheWaveform() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(0.3, forKey: "markerPreviewSeconds")
        let player = SilentPlayback()
        var clip = try AudioClip.silence(frames: 15, sampleRate: 10, channels: 1)
        clip.cuePoints = [.init(frame: 1, name: "Early"), .init(frame: 9, name: "Later"), .init(frame: 15, name: "End")]
        let session = EditorSession(clip: clip, displayName: "Marker audition", defaults: defaults, audio: player)
        defer { session.close() }
        session.select(4..<11)
        session.seek(to: 5)
        session.perform(.auditionAroundMarker)
        #expect(player.start == 0 && player.finish == 4)
        session.auditionAroundMarker(at: 15)
        #expect(player.start == 12 && player.finish == 15 && session.selection == 4..<11)
    }

    @Test func letterMMarksTheAudioHeardAtTheKeypressWithoutStoppingPlaybackOrRepeating() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: SpeechEvent.markerAdded.key(.playing))
        defaults.set(true, forKey: "announceTimes")
        defaults.set("frames", forKey: "spokenTimeUnits")
        var messages: [String] = []
        let player = SilentPlayback()
        let clip = try AudioClip.silence(frames: 20, sampleRate: 10, channels: 1)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in messages.append(text) })
        let session = EditorSession(clip: clip, displayName: "Markers", speech: speech, defaults: defaults, audio: player)
        defer { session.close() }
        let input = WaveformInput(frame: .zero)
        input.session = session
        input.shortcuts = ShortcutStore(defaults: defaults)
        #expect(input.shortcuts.shortcuts(for: .addCue) == [ShortcutChord("q", .control), ShortcutChord("m")])
        func press(_ repeated: Bool = false) throws {
            input.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, characters: "m", charactersIgnoringModifiers: "m", isARepeat: repeated, keyCode: 46)))
        }
        session.select(2..<18)
        session.play(rate: 1, from: 2, until: 18)
        player.eventFrame = 8
        try press()
        try press()
        player.eventFrame = 9
        try press(true)
        #expect(session.cues == [8])
        #expect(session.selection == 2..<18 && player.isRunning && player.finish == 18)
        #expect(messages == ["Marker added at 8 frames"])
        defaults.set(false, forKey: SpeechEvent.markerAdded.key(.playing))
        try press()
        #expect(session.cues == [8, 9] && messages.count == 1)
    }

    @Test func arbitraryMarkerPairsSelectExactFramesWithoutChangingTransportOrChannels() throws {
        var clip = try AudioClip.silence(frames: 100, sampleRate: 48_000, channels: 2)
        clip.cuePoints = [.init(frame: 3, name: "Intro"), .init(frame: 4, name: "Intro"), .init(frame: 100, name: "End")]
        let player = SilentPlayback()
        let session = EditorSession(clip: clip, displayName: "Marker boundaries", audio: player)
        defer { session.close() }
        session.setChannelScope(IndexSet(integer: 1))
        session.play(rate: 1, from: 2, until: 95)
        let oldPosition = session.position
        #expect(!session.selectBetweenMarkers(start: 3, finish: 3))
        #expect(!session.selectBetweenMarkers(start: 4, finish: 3))
        #expect(!session.selectBetweenMarkers(start: 5, finish: 100))
        #expect(session.canPerform(.selectBetweenMarkers))
        session.perform(.selectBetweenMarkers)
        #expect(session.navigation.dialog == .markerSelection)
        #expect(session.selectBetweenMarkers(start: 3, finish: 100))
        #expect(session.selection == 3..<100 && session.position == oldPosition)
        #expect(session.selectedChannels == [1] && player.isRunning && player.finish == 95)
        #expect(session.clip.cuePoints == clip.cuePoints)
    }

    @Test func markerListActionsAddressTheChosenMarkerAndUndoDeletes() throws {
        var clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        clip.cuePoints = [.init(frame: 5, name: "Early"), .init(frame: 65, name: "Late"), .init(frame: 100, name: "Finish")]
        let session = EditorSession(clip: clip, displayName: "Marker list")
        let history = UndoManager()
        history.groupsByEvent = false
        session.undoManager = history
        defer { session.close() }
        session.perform(.browseWaveformMarkers)
        #expect(session.navigation.dialog == .waveformMarkers)
        session.goToMarker(at: 5)
        session.editMarker(at: 65)
        #expect(session.navigation.dialog == .cue(65) && session.position == 5)
        session.setSelectionBoundary(atMarker: 65, start: true)
        #expect(session.selection == 65..<100 && session.position == 5)

        history.beginUndoGrouping()
        session.deleteMarker(at: 65)
        history.endUndoGrouping()
        #expect(session.cues == [5, 100] && history.undoActionName == "Delete Marker")
        #expect(!session.selectBetweenMarkers(start: 65, finish: 100))
        session.perform(.undo)
        #expect(session.clip.cuePoints == clip.cuePoints)
        session.perform(.redo)
        #expect(session.cues == [5, 100])
    }

    @Test func newCommandsDisableWhenMarkersOrAnEditableDocumentAreUnavailable() throws {
        let empty = EditorSession(clip: .empty, displayName: "Empty")
        defer { empty.close() }
        #expect(!empty.canPerform(.addCue) && !empty.canPerform(.selectBetweenMarkers) && !empty.canPerform(.browseWaveformMarkers))
        let clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        let session = EditorSession(clip: clip, displayName: "Busy")
        defer { session.close() }
        session.addMarker(at: 1)
        #expect(!session.canPerform(.selectBetweenMarkers) && session.canPerform(.browseWaveformMarkers))
        session.addMarker(at: 5)
        // Add a second cue before making the document busy. This distinguishes a missing marker prerequisite
        // from commands disabled by the edit lock.
        session.documentAllowsEdits = { false }
        #expect(!session.canPerform(.selectBetweenMarkers) && !session.canPerform(.browseWaveformMarkers))
        session.deleteMarker(at: 1)
        #expect(session.cues == [1, 5])
    }

    @Test func markerLaneIncludesEndOfFileAndRestrictsPointerHitsToVisibleMarkers() throws {
        var clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        clip.cuePoints = [.init(frame: 0, name: "Start"), .init(frame: 20, name: "Verse"),
                          .init(frame: 22, name: "Close to verse"), .init(frame: 100, name: "End")]
        let session = EditorSession(clip: clip, displayName: "Marker visibility")
        defer { session.close() }
        #expect(session.markers(visibleIn: 0..<100).map(\.frame) == [0, 20, 22, 100])
        #expect(session.markers(visibleIn: 20..<22).map(\.frame) == [20, 22])
        #expect(session.nearestMarker(to: 21, within: 1) == 20)
        #expect(session.nearestMarker(to: 21, within: 1, visibleIn: 22..<50) == 22)
        #expect(session.nearestMarker(to: 98, within: 1) == nil)
        #expect(session.nearestMarker(to: 100, within: 0) == 100)
    }

    @Test func clickingTheDrawnMarkerNameUsesItsFrameAndDoubleClickOpensItsEditor() throws {
        var clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        clip.cuePoints = [.init(frame: 20, name: "Opening paragraph")]
        let session = EditorSession(clip: clip, displayName: "Marker label")
        defer { session.close() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let input = WaveformInput(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        input.session = session
        input.rulerHeight = 24
        input.markerLaneHeight = 24
        window.contentView?.addSubview(input)
        let scale = WaveformTimeScale(range: session.visibleRange, width: input.bounds.width)
        let lane = WaveformMarkerLane(markers: session.markers(visibleIn: session.visibleRange), scale: scale, display: EditorDisplay())
        input.markerLabels = lane.labels(for: input.markerLaneHeight)
        let label = try #require(input.markerLabels.first)
        let middle = (label.horizontalBounds.lowerBound + label.horizontalBounds.upperBound) / 2
        try #require(middle - scale.x(at: 20) > 8)
        let location = input.convert(NSPoint(x: middle, y: 65), to: nil)
        func click(_ count: Int) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1))
                if type == .leftMouseDown { input.mouseDown(with: event) }
                else { input.mouseUp(with: event) }
            }
        }
        try click(1)
        #expect(session.position == 20 && session.selection == 0..<100)
        try click(2)
        #expect(session.navigation.dialog == .cue(20))
    }

    @Test func sheetControlsExposeUsableShortcutTargets() async throws {
        var clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        clip.cuePoints = [.init(frame: 5, name: "Introduction"), .init(frame: 50, name: "First answer"), .init(frame: 100, name: "Finish")]
        let session = EditorSession(clip: clip, displayName: "Marker selection")
        defer { session.close() }
        let router = InterfaceShortcuts()
        let chooserContent = MarkerSelectionSheet(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        let chooser = NSWindow(contentViewController: ShortcutSurface.hosting(chooserContent))
        chooser.isReleasedWhenClosed = false
        defer { chooser.close() }
        chooser.appearance = NSAppearance(named: .aqua)
        chooser.setContentSize(NSSize(width: 420, height: 220))
        chooser.contentView?.layoutSubtreeIfNeeded()
        let selectionActions = router.controls(in: chooser)
        #expect(MarkerSelectionSheet.shortcutTargets.isSubset(of: Set(selectionActions.map(\.target))))
        let apply = ShortcutTarget(kind: "control", context: MarkerSelectionSheet.scope, name: "markerSelection.apply", action: "Activate")
        try capture(chooser, name: "marker-selection")
        try #require(selectionActions.first { $0.target == apply }?.perform() == true)
        #expect(session.selection == 5..<100)

        let browserContent = WaveformMarkerList(session: session).background(Color(nsColor: .windowBackgroundColor))
        let browser = NSWindow(contentViewController: ShortcutSurface.hosting(browserContent))
        browser.isReleasedWhenClosed = false
        defer { browser.close() }
        browser.appearance = NSAppearance(named: .darkAqua)
        browser.setContentSize(NSSize(width: 420, height: 340))
        browser.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        let browserActions = router.controls(in: browser)
        #expect(WaveformMarkerList.shortcutTargets.isSubset(of: Set(browserActions.map(\.target))))
        try capture(browser, name: "marker-list")
        let search = ShortcutTarget(kind: "control", context: WaveformMarkerList.scope, name: "waveformMarkers.search", action: "Focus")
        try #require(browserActions.first { $0.target == search }?.perform() == true)
        let field = try #require(browser.firstResponder as? NSTextView)
        field.insertText("First", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        browser.contentView?.layoutSubtreeIfNeeded()
        let go = ShortcutTarget(kind: "control", context: WaveformMarkerList.scope, name: "waveformMarkers.go", action: "Activate")
        try #require(router.controls(in: browser).first { $0.target == go }?.perform() == true)
        #expect(session.position == 50 && session.selection == 5..<100)
    }

    @Test func formerCueEditorShortcutStillFocusesTheRenamedMarkerField() throws {
        var savedName: String?
        let view = NavigationFields(rate: 1_000, frameCount: 1_000,
                                    // The legacy shortcut is tested against the current hosted marker field. The save callback captures
                                    // the edited name from the same field the updated label identifies.
                                    entry: .cue(frame: 83, name: "Introduction", occupied: [83], save: { _, name in savedName = name }))
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: 360, height: 220))
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts()
        let controls = router.controls(in: window)
        let formerName = ShortcutTarget(kind: "control", context: "Add or Move Cue", name: "Cue name", action: "Focus")
        let focus = try #require(controls.first { $0.target == formerName }, "Found \(controls.map(\.target.title))")
        #expect(focus.target.title == "Add or Move Marker › Marker name — Focus")
        #expect(ShortcutTarget(id: formerName.id)?.title == focus.target.title)
        try #require(focus.perform())
        let edit = try #require(window.firstResponder as? NSTextView)
        edit.insertText("Opening", replacementRange: NSRange(location: 0, length: edit.string.utf16.count))
        window.contentView?.layoutSubtreeIfNeeded()
        let apply = try #require(router.controls(in: window).first { $0.target.title.hasSuffix("Apply — Activate") })
        try capture(window, name: "marker-edit")
        try #require(apply.perform())
        #expect(savedName == "Opening")
    }

    @Test func renderNamedMarkerLaneAtCompactAndWideSizes() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let samples: [Float] = (0..<1800).map { frame in
            let time = Double(frame)
            let amplitude = 0.15 + abs(sin(time / 125)) * 0.7
            return Float(sin(time * 0.12) * amplitude)
        }
        var clip = try AudioClip(samples: [samples], sampleRate: 1_000)
        clip.cuePoints = [.init(frame: 0, name: "Opening"), .init(frame: 390, name: "Introduction"),
                          .init(frame: 900, name: "Second passage with a long name"), .init(frame: 910, name: "Breath"),
                          .init(frame: 1_300, name: ""), .init(frame: 1_800, name: "Finish")]
        let session = EditorSession(clip: clip, displayName: "Waveform marker lane", defaults: defaults)
        defer { session.close() }
        session.select(390..<1300)
        let variations: [(CGFloat, CGFloat, NSAppearance.Name)] = [
            (300, 122, .aqua), (960, 260, .darkAqua), (960, 260, .accessibilityHighContrastDarkAqua)
        ]
        for (width, height, appearance) in variations {
            let highContrast = appearance == .accessibilityHighContrastDarkAqua
            defaults.set(highContrast, forKey: EditorDisplay.Key.strongGuides)
            defaults.set(highContrast ? "extraLarge" : "standard", forKey: EditorDisplay.Key.textSize)
            let view = VStack(spacing: 0) {
                WaveformPlot(session: session)
                WaveformPlot(session: session, overview: true).frame(height: 24)
            }.defaultAppStorage(defaults)
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(NSSize(width: width, height: height))
            window.appearance = NSAppearance(named: appearance)
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now + .seconds(5)
            while !waveformReady(in: content) && ContinuousClock.now < deadline {
                await Task.yield()
                content.layoutSubtreeIfNeeded()
            }
            try #require(waveformReady(in: content))
            try capture(window, name: "marker-lane-\(Int(width))-\(appearance.rawValue)")
        }
    }

    private func waveformReady(in view: NSView) -> Bool {
        if let waveform = view as? WaveformInput, !waveform.overview {
            let children = waveform.accessibilityChildren() as? [NSAccessibilityElement] ?? []
            return children.contains { ($0.accessibilityValue() as? String)?.hasPrefix("First sample above") == true }
        }
        return view.subviews.contains(where: waveformReady(in:))
    }

    private func capture(_ window: NSWindow, name: String) throws {
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(data.count > 1_000)
        if let path = ProcessInfo.processInfo.environment["AUDIT_EDITOR_PREVIEWS"] {
            try data.write(to: URL(filePath: path).appending(path: name + ".png"))
        }
    }
}

extension WaveformMarkerWorkflowTests {
    @Test func minimumRunHysteresisAndPaddingUseTheChosenChannel() async throws {
        let clip = try AudioClip(samples: [[0, 0.11, 0.09, 0, 0.15, 0, 0, 0, 0.2, 0, 0], Array(repeating: 0.5, count: 11)], sampleRate: 1_000)
        let options = DetectionOptions(threshold: -20, minimum: 0.004, gap: 0.002, leading: 0.002,
                                       trailing: 0.001, hysteresis: 3, channels: .one)
        let runs = try await SoundSearch.matches(in: clip, range: 0..<11, channels: [0, 1], options: options, quiet: false)
        #expect(runs == [0..<6])
        var all = options
        all.channels = .all
        let quiet = try await SoundSearch.matches(in: clip, range: 0..<11, channels: [0, 1], options: all, quiet: true)
        #expect(quiet.isEmpty)
    }

    @MainActor @Test func findingSilenceCanBeHeardAndCancelledWithoutMovingAnything() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let source = try AudioClip(samples: [[1, 0, 0, 1, 1, 0, 0, 0], Array(repeating: 1, count: 8)], sampleRate: 8_000)
        let session = EditorSession(clip: source, displayName: "audit-demo.wav",
            speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: domain) }
        let player = SilentPlayback()
        session.seek(to: 4)
        session.select(3..<5)
        let review = PassageReview(session: session, tool: .find, player: player)
        review.quiet = true
        review.settings.channels = .one
        review.search()
        await review.task?.value
        #expect(review.matches == [1..<3, 5..<8])
        #expect(review.current == 5..<8)
        review.step(-1)
        review.listen()
        #expect(player.start == 1 && player.finish == 3 && player.channels == [0])
        review.clear()
        #expect(!player.isRunning)
        #expect(session.selection == 3..<5)
        #expect(session.position == 4)
    }

    @Test func copyingDetectionSettingsKeepsAllFourProfilesIndependent() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var find = DetectionTool.find.options(defaults)
        find.threshold = -33
        find.channels = .all
        DetectionTool.find.store(find, in: defaults)
        #expect(DetectionTool.markers.options(defaults) == DetectionTool.markers.factory)
        #expect(DetectionTool.split.options(defaults) == DetectionTool.split.factory)
        #expect(DetectionTool.pauses.options(defaults) == DetectionTool.pauses.factory)
        DetectionTool.markers.store(find, in: defaults)
        find.threshold = -55
        DetectionTool.find.store(find, in: defaults)
        #expect(DetectionTool.markers.options(defaults).threshold == -33)
        #expect(DetectionTool.markers.options(defaults).channels == .all)
    }
}
