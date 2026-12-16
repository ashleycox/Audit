import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct WaveformVisualEditingTests {
    @Test func timeGridStaysAlignedWhenTheViewPans() {
        func majorTicks(in range: Range<Int>) -> [Double] {
            EditorTimeRuler.ticks(range: range, rate: 1_000, frames: false, width: 800, labelSpacing: 110)
                .filter(\.major).map { ($0.value * 1_000).rounded() }
        }

        #expect(majorTicks(in: 0..<1_000) == [0, 200, 400, 600, 800, 1_000])
        // Shift the viewport by a fraction of one tick. Interior ticks should stay on the same document-time
        // grid, with only the first tick leaving the visible range.
        #expect(majorTicks(in: 25..<1_025) == [200, 400, 600, 800, 1_000])
    }

    @Test func draggingOverviewBodyPansWithoutSeeking() throws {
        try editor(overview: true) { session, input, window in
            session.seek(to: 320)
            session.setVisibleRange(250..<650)
            session.select(305..<378)

            try drag(input, window: window, from: 180, to: 220)

            #expect(session.visibleRange == 350..<750)
            #expect(session.navigation.previousZoom == 250..<650)
            #expect(session.position == 320)
            #expect(session.selection == 305..<378)
        }
    }

    @Test func draggingOverviewEdgeChangesOnlyThatEdge() throws {
        try editor(overview: true) { session, input, window in
            session.setVisibleRange(250..<650)

            try drag(input, window: window, from: 100, to: 160)

            #expect(session.visibleRange == 400..<650)
            #expect(session.position == 0)
        }
    }

    @Test func clickingOverviewStillSeeksWithinTheViewport() throws {
        try editor(overview: true) { session, input, window in
            session.setVisibleRange(200..<800)

            input.mouseDown(with: try event(.leftMouseDown, x: 180, window: window))
            input.mouseUp(with: try event(.leftMouseUp, x: 180, window: window))

            #expect(session.position == 450)
            #expect(session.visibleRange == 200..<800)
        }
    }

    @Test func draggingBracketSnapsToNearbyMarkerAndClearsFeedbackOnRelease() throws {
        try editor(overview: false) { session, input, window in
            session.defaults.set(true, forKey: "snapSelectionToMarkers")
            session.setCues([220])
            session.select(180..<320)

            input.mouseDown(with: try event(.leftMouseDown, x: 72, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 85, window: window))

            #expect(session.selection == 220..<320)
            #expect(session.navigation.snappedSelectionMarker == 220)
            #expect(session.navigation.isDraggingSelection)
            input.mouseUp(with: try event(.leftMouseUp, x: 85, window: window))
            #expect(session.navigation.snappedSelectionMarker == nil)
            #expect(!session.navigation.isDraggingSelection)
        }
    }

    @Test func horizontalPanAndMomentumShareOnePreviousZoom() throws {
        try editor(overview: false) { session, _, _ in
            session.seek(to: 350)
            session.select(320..<420)
            session.setVisibleRange(200..<600)
            let gestures = TimeViewportGestures()
            @MainActor func pan(_ horizontal: CGFloat, _ vertical: CGFloat, _ phase: NSEvent.Phase, momentum: NSEvent.Phase = []) throws {
                let update = gestures.pan(horizontal: horizontal, vertical: vertical, phase: phase, momentum: momentum,
                                          range: session.visibleRange, duration: session.clip.frameCount, width: 400)
                session.applyViewportGesture(try #require(update))
            }

            try pan(-20, 0, .began)
            try pan(-40, 60, .changed)
            try pan(0, 0, .ended)
            try pan(-10, 0, [], momentum: .began)
            try pan(0, 0, [], momentum: .ended)

            #expect(session.visibleRange == 270..<670)
            #expect(session.position == 350 && session.selection == 320..<420)
            session.perform(.previousZoom)
            #expect(session.visibleRange == 200..<600)
        }
    }

    @Test func verticalScrollKeepsItsRoutingWhenTheGestureChangesDirection() {
        let gestures = TimeViewportGestures()
        #expect(gestures.pan(horizontal: 1, vertical: 20, phase: .began, range: 200..<600, duration: 1_000, width: 400) == nil)
        #expect(gestures.pan(horizontal: 20, vertical: 1, phase: .changed, range: 200..<600, duration: 1_000, width: 400) == nil)
    }

    @Test func horizontalScrollEventReachesTheWaveformViewport() throws {
        try editor(overview: false) { session, input, _ in
            session.setVisibleRange(200..<600)
            // Populate the second scroll axis and send the event directly to the waveform. The viewport should
            // advance while Previous Zoom still points at the original range.
            let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -20, wheel3: 0))
            let event = try #require(NSEvent(cgEvent: wheel))

            input.scrollWheel(with: event)

            #expect(session.visibleRange == 220..<620)
            #expect(session.navigation.previousZoom == 200..<600)
        }
    }

    @Test func pinchKeepsItsOriginalSampleUnderThePointer() throws {
        try editor(overview: false) { session, _, _ in
            session.seek(to: 280)
            session.select(220..<460)
            session.setVisibleRange(200..<600)
            let gestures = TimeViewportGestures()
            for (amount, phase, x) in [(0.25, NSEvent.Phase.began, 100.0), (0.75, .changed, 150.0), (0, .ended, 150.0)] {
                let update = try #require(gestures.magnify(by: amount, phase: phase, at: x, range: session.visibleRange,
                                                           duration: session.clip.frameCount, width: 400))
                session.applyViewportGesture(update)
            }

            #expect(session.visibleRange == 250..<450)
            #expect(session.position == 280 && session.selection == 220..<460)
            session.perform(.previousZoom)
            #expect(session.visibleRange == 200..<600)
        }
    }

    @Test func escapingAnEdgeScrollRestoresTheSelectionViewportAndHistory() throws {
        try editor(overview: false) { session, input, window in
            session.seek(to: 350)
            session.setVisibleRange(200..<600)
            session.select(320..<360)
            let previousZoom = session.navigation.previousZoom
            let previousSelection = session.navigation.previousSelection

            input.mouseDown(with: try event(.leftMouseDown, x: 200, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 392, window: window))
            #expect(input.scrollRangeDrag(by: 40))
            #expect(session.selection == 400..<632)
            #expect(session.visibleRange == 240..<640)
            input.keyDown(with: try escape(in: window))
            input.mouseUp(with: try event(.leftMouseUp, x: 392, window: window))

            #expect(session.selection == 320..<360 && session.position == 350)
            #expect(session.visibleRange == 200..<600 && !session.navigation.isHoldingViewport)
            #expect(session.navigation.previousZoom == previousZoom && session.navigation.previousSelection == previousSelection)
            #expect(!input.scrollRangeDrag(by: 40))
        }
    }

    @Test func previewToolCommitsItsOwnRangeOnRelease() throws {
        try editor(overview: false) { session, input, window in
            session.seek(to: 320)
            session.select(300..<450)
            session.setPreviewRange(500..<600)
            session.perform(.togglePreviewRangeTool)

            input.mouseDown(with: try event(.leftMouseDown, x: 80, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 120, window: window))
            #expect(session.navigation.previewDragRange == 200..<300 && session.previewRange == 500..<600)
            input.mouseUp(with: try event(.leftMouseUp, x: 120, window: window))

            #expect(session.navigation.previewDragRange == nil && session.previewRange == 200..<300)
            #expect(session.selection == 300..<450 && session.position == 320)
        }
    }

    @Test func escapeDiscardsTheNewPreviewAndKeepsTheExistingOne() throws {
        try editor(overview: false) { session, input, window in
            session.setPreviewRange(500..<600)
            session.perform(.togglePreviewRangeTool)

            input.mouseDown(with: try event(.leftMouseDown, x: 80, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 120, window: window))
            input.keyDown(with: try escape(in: window))
            input.mouseUp(with: try event(.leftMouseUp, x: 120, window: window))

            #expect(session.navigation.previewDragRange == nil && session.previewRange == 500..<600)
            #expect(session.position == 0)
        }
    }

    @Test func classicMouseClickMarkingResumesWhenThePreviewToolCloses() throws {
        try editor(overview: false) { session, input, window in
            session.defaults.set(true, forKey: "classicMouse")
            session.select(300..<450)
            session.perform(.togglePreviewRangeTool)
            try drag(input, window: window, from: 80, to: 120)
            session.perform(.togglePreviewRangeTool)

            input.mouseDown(with: try event(.leftMouseDown, x: 80, window: window))
            input.mouseUp(with: try event(.leftMouseUp, x: 80, window: window))
            input.rightMouseDown(with: try event(.rightMouseDown, x: 120, window: window))

            #expect(session.selection == 200..<300)
            #expect(session.previewRange == 200..<300 && session.position == 0)
        }
    }

    @Test func capturePreviewRangeDragAtCompactAndWideSizes() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let clip = try AudioClip(samples: [(0..<8_000).map { Float(sin(Double($0) * 0.021) * 0.8) }], sampleRate: 8_000)
        let session = EditorSession(clip: clip, displayName: "Preview range", speech:
            EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        session.select(1_200..<3_500)
        session.seek(to: 2_000)
        session.perform(.togglePreviewRangeTool)
        session.navigation.previewDragRange = 2_600..<6_200
        let content = WaveformPlot(session: session).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close(); defaults.removePersistentDomain(forName: name) }

        for (suffix, width, height, appearance) in [
            ("compact", 300.0, 125.0, NSAppearance.Name.aqua),
            ("wide-dark", 900.0, 260.0, .darkAqua),
            ("high-contrast", 600.0, 190.0, .accessibilityHighContrastAqua)
        ] {
            window.setContentSize(.init(width: width, height: height))
            let content = try #require(window.contentView)
            let deadline = ContinuousClock.now + .seconds(3)
            while !hasRenderedSamples(in: content), ContinuousClock.now < deadline {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect(hasRenderedSamples(in: content))
            #expect(!window.isVisible)
            try captureQualityWindow(window, name: "waveform-preview-drag-" + suffix, appearance: appearance)
        }
    }

    private func hasRenderedSamples(in view: NSView) -> Bool {
        if let input = view as? WaveformInput, let elements = input.accessibilityChildren() as? [NSAccessibilityElement] {
            return elements.contains { ($0.accessibilityValue() as? String)?.hasPrefix("First sample above") == true }
        }
        return view.subviews.contains { hasRenderedSamples(in: $0) }
    }

    private func editor(overview: Bool, _ body: (EditorSession, WaveformInput, NSWindow) throws -> Void) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let clip = try AudioClip(samples: [Array(repeating: 0.25, count: 1_000)], sampleRate: 8_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: clip, displayName: "Visual Editing", speech: speech, defaults: defaults)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            session.close()
            defaults.removePersistentDomain(forName: suite)
        }
        let input = WaveformInput(frame: window.contentView?.bounds ?? .zero)
        input.session = session
        input.overview = overview
        window.contentView = input
        try body(session, input, window)
        #expect(!window.isVisible)
    }

    private func event(_ type: NSEvent.EventType, x: CGFloat, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: .init(x: x, y: 50), modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func escape(in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    }

    private func drag(_ input: WaveformInput, window: NSWindow, from start: CGFloat, to finish: CGFloat) throws {
        input.mouseDown(with: try event(.leftMouseDown, x: start, window: window))
        input.mouseDragged(with: try event(.leftMouseDragged, x: finish, window: window))
        input.mouseUp(with: try event(.leftMouseUp, x: finish, window: window))
    }
}

extension WaveformVisualEditingTests {
    @Test func priorityBreaksCompetingSnapTiesWithoutChangingTypedEdits() throws {
        try editor(overview: false) { session, input, window in
            let prefs = session.defaults
            prefs.set(true, forKey: "snapSelectionToMarkers")
            prefs.set(true, forKey: "snap.timeGrid")
            prefs.set(25.0, forKey: "snap.gridMS")
            session.setCues([210])
            let scale = WaveformTimeScale(range: 0..<1000, width: 400)
            func snap(_ priority: EditSnap.Priority, bypass: Bool = false) -> EditSnap.Match? {
                prefs.set(priority.rawValue, forKey: "snap.priority")
                return EditSnap(defaults: prefs).resolve(frame: 202, scale: scale, rate: 8_000, markers: [210],
                    edges: [203], zero: 205, bypass: bypass)
            }
            #expect(snap(.automatic)?.frame == 210)
            #expect(snap(.nearest)?.frame == 203)
            #expect(snap(.grid)?.frame == 200)
            #expect(snap(.zero)?.frame == 205)
            #expect(snap(.grid, bypass: true) == nil)
            session.select(202..<330)
            #expect(session.selection == 202..<330)
            input.mouseDown(with: try event(.leftMouseDown, x: 81, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 85, window: window))
            #expect(session.navigation.snapLabel == "Time grid")
            #expect(session.selection == 200..<330)
            let release = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: .init(x: 85, y: 50),
                modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            input.mouseUp(with: release)
            #expect(session.selection == 213..<330)
            #expect(session.navigation.snapLabel == nil)
        }
    }

    @Test func selectedDragMovesBracketsOnlyAfterTheConfiguredThreshold() throws {
        try editor(overview: false) { session, input, window in
            session.defaults.set(12, forKey: "pointer.dragThreshold")
            session.defaults.set(PointerPolicy.Drag.move.rawValue, forKey: "pointer.selectedDrag")
            let audio = session.clip.sampleIdentity
            session.select(200..<600)
            input.mouseDown(with: try event(.leftMouseDown, x: 160, window: window))
            input.mouseDragged(with: try event(.leftMouseDragged, x: 170, window: window))
            #expect(session.selection == 200..<600)
            input.mouseDragged(with: try event(.leftMouseDragged, x: 380, window: window))
            #expect(session.selection == 600..<1000)
            input.keyDown(with: try escape(in: window))
            #expect(session.selection == 200..<600)
            #expect(session.clip.sampleIdentity == audio)
        }
    }
}

extension WaveformVisualEditingTests {
    private func demonstration(_ length: Int = 32_000) throws -> AudioClip {
        // Two notes separated by a rest. The tone changes pitch and
        // timbre so the waveform and spectrogram show distinct details.
        var samples = [Float](repeating: 0, count: length)
        for frame in samples.indices {
            let t = Double(frame) / 8_000
            guard t < 1.5 || t >= 2.25 else { continue }
            let phase = 2 * Double.pi * (t < 1.5 ? 330 : 440) * t
            samples[frame] = Float(0.58 * sin(phase + 2 * sin(phase * 2.5)) * exp(-0.7 * t.truncatingRemainder(dividingBy: 1.5)))
        }
        return try AudioClip(samples: [samples, samples.map { $0 * 0.68 }], sampleRate: 8_000)
    }

    @Test func inspectDetectionFieldsAndEditingPreferences() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let session = EditorSession(clip: try demonstration(), displayName: "audit-demo.wav",
            speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: domain) }
        session.select(0..<session.clip.frameCount)
        func capture(_ content: some View, _ name: String, width: Double, height: Double) throws {
            let controller = ShortcutSurface.hosting(content.defaultAppStorage(defaults))
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            for (suffix, appearance) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua), ("-contrast", .accessibilityHighContrastAqua)] {
                window.setContentSize(.init(width: width, height: height))
                #expect(!window.isVisible)
                try captureQualityWindow(window, name: name + suffix, appearance: appearance)
            }
        }
        for tool in [DetectionTool.find, .markers] {
            let review = PassageReview(session: session, tool: tool, player: SilentPlayback())
            review.settings.minimum = 0.2
            review.settings.channels = .one
            review.quiet = tool == .find
            review.search()
            await review.task?.value
            try capture(PassageSearchView(review: review), tool == .find ? "find-audio" : "auto-markers", width: 514, height: 510)
        }
        try capture(Form { PointerSettings() }.formStyle(.grouped), "pointer-settings", width: 600, height: 670)
        try capture(Form { FadeSettings(); PostEditSettings() }.formStyle(.grouped), "fade-settings", width: 600, height: 810)
        try capture(Form { DetectionSettings(.find) }.formStyle(.grouped), "find-settings", width: 580, height: 510)
        try capture(Form { WaveformDisplaySettings() }.formStyle(.grouped), "ruler-settings", width: 580, height: 925)
        try capture(Form { SpectrogramDisplaySettings() }.formStyle(.grouped), "spectrum-settings", width: 580, height: 485)
        try capture(NavigationFields(rate: 8000, frameCount: 32000, entry: .zoom(1, pixels: 1000, anchor: 4000, amplitude: 1, { _ in })),
                    "specify-zoom", width: 430, height: 226)
        try capture(Form { ScrubSettings() }.formStyle(.grouped), "scrub-settings", width: 580, height: 315)
        try capture(Form { AuditionContextSettings() }.formStyle(.grouped), "context-settings", width: 580, height: 625)
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        AudioClipboard.shared.replace(with: session.clip.sliced(0..<10_000))
        session.select(8_000..<16_000)
        try capture(CrossfadeSheet(session: session), "waveform-crossfade", width: 410, height: 255)
        try capture(BlendMarkerSheet(session: session), "waveform-blend", width: 420, height: 245)
    }
}

extension WaveformVisualEditingTests {
    @Test func silentDragRevertsOnEscapeAndLeavesTheSelectionIntact() throws {
        try editor(overview: false) { session, input, window in
            session.defaults.set(ScrubGesture.Mode.silent.rawValue, forKey: "scrub.mode")
            session.seek(to: 110)
            session.select(100..<320)
            input.rulerHeight = 25
            @MainActor func ruler(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: .init(x: x, y: 90), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            input.mouseDown(with: try ruler(.leftMouseDown, 30))
            input.mouseDragged(with: try ruler(.leftMouseDragged, 400))
            #expect(session.position == session.clip.frameCount)
            input.keyDown(with: try escape(in: window))
            input.mouseUp(with: try ruler(.leftMouseUp, 400))
            #expect(session.position == 110)
            #expect(session.selection == 100..<320)
        }
    }

    @Test func rulerScrubClampsSnippetsAndRespondsImmediatelyToRapidReversals() throws {
        try editor(overview: false) { session, _, _ in
            let defaults = session.defaults
            var temporary = ScrubGesture(defaults, temporary: true)
            #expect(temporary.mode == .snippets)
            let endPlan = temporary.plan(at: 1_000, time: 0, rate: 8_000, duration: 1_000)
            let end = try #require(endPlan)
            #expect(end.finish == 1_000 && end.start == 580 && end.speed == 1)
            defaults.set(ScrubGesture.Mode.continuous.rawValue, forKey: "scrub.mode")
            defaults.set(1.5, forKey: "scrub.limit")
            defaults.set(-6.0, forKey: "scrub.gain")
            var continuous = ScrubGesture(defaults)
            #expect(continuous.plan(at: 0, time: 0, rate: 8_000, duration: 1_000) == nil)
            let forwardPlan = continuous.plan(at: 1_000, time: 0.02, rate: 8_000, duration: 1_000)
            let forward = try #require(forwardPlan)
            #expect(forward.start == 999 && forward.finish == 1_000 && forward.speed == 1.5)
            #expect(abs(forward.gain - 0.5012) < 0.0001)
            let reversePlan = continuous.plan(at: 0, time: 0.021, rate: 8_000, duration: 1_000)
            let reverse = try #require(reversePlan)
            #expect(reverse.start == 1 && reverse.finish == 0 && reverse.speed == -1.5)
            #expect(ScrubGesture(defaults, temporary: true).mode == .silent)
            #expect(ScrubGesture(defaults).mode == .continuous)
        }
    }
}

extension WaveformVisualEditingTests {
    @Test func cycleMovesEachOverlappingMarkWithoutMovingItsNeighbours() throws {
        try editor(overview: false) { session, input, window in
            session.seek(to: 480)
            session.select(480..<480)
            session.setCues([480, 485])
            session.setPreviewRange(480..<510)
            let group = session.marks(near: 480)
            #expect(group.map(\.name) == ["Playhead", "Selection start", "Selection finish", "Preview start", "Marker", "Marker"])
            session.perform(.cycleWaveformMark)
            for mark in group {
                #expect(session.navigation.markGroup?.selected == mark)
                let target = mark.target == .finish ? mark.frame + 1 : mark.frame - 1
                session.moveSelectedMark(to: target)
                #expect(session.navigation.markGroup?.selected.frame == target)
                session.moveSelectedMark(to: mark.frame)
                #expect(session.selection == 480..<480 && session.position == 480)
                #expect(session.cues == [480, 485] && session.previewRange == 480..<510)
                session.perform(.cycleWaveformMark)
            }
            session.setVisibleRange(478..<483)
            #expect(session.marks(near: 480).count == group.count - 1)
            session.chooseMark(near: 480, index: 4)
            session.moveSelectedMark(to: 485)
            #expect(session.cues == [480, 485])
        }
    }

    @Test func inspectWaveformMarksAndJoinComparison() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let session = EditorSession(clip: try demonstration(), displayName: "audit-demo.wav",
            speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        defer { session.close(); defaults.removePersistentDomain(forName: domain) }
        defaults.set("timecode", forKey: "ruler.secondary")
        defaults.set("29.97 DF", forKey: "ruler.rate")
        defaults.set(GuidePattern.dots.rawValue, forKey: "guide.grid")
        defaults.set(GuidePattern.dashes.rawValue, forKey: "guide.playhead")
        session.setCues([2_000, 8_000, 8_001, 8_002, 9_000])
        session.seek(to: 8_000)
        session.select(8_000..<8_000)
        session.perform(.cycleWaveformMark)
        let view = ShortcutSurface.hosting(EditorView(session: session).defaultAppStorage(defaults))
        let window = NSWindow(contentViewController: view)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (suffix, appearance, width, height) in [("", NSAppearance.Name.aqua, 980.0, 540.0),
                                                     ("-dark", .darkAqua, 660, 440), ("-contrast", .accessibilityHighContrastAqua, 540, 420)] {
            window.setContentSize(.init(width: width, height: height))
            view.view.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now + .seconds(4)
            while !hasRenderedSamples(in: view.view), ContinuousClock.now < deadline {
                view.view.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect(hasRenderedSamples(in: view.view))
            try captureQualityWindow(window, name: "waveform-marks" + suffix, appearance: appearance)
        }
        session.navigation.markGroup = nil
        session.select(8_000..<14_000)
        let panel = ShortcutSurface.hosting(EditComparisonView(target: .waveform(session)).defaultAppStorage(defaults))
        window.contentViewController = panel
        window.setContentSize(.init(width: 352, height: 860))
        // Wait for the asynchronous comparison to offer its first playable
        // result. A fixed delay would be unreliable during concurrent tests.
        func containsPlay(_ root: AnyObject) -> Bool {
            if AUditControlString(root, "AXIdentifier") == "compareEdit.original" { return true }
            return AUditControlChildren(root).contains { containsPlay($0 as AnyObject) }
        }
        let end = ContinuousClock.now + .seconds(8)
        while !containsPlay(panel.view), ContinuousClock.now < end {
            panel.view.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(containsPlay(panel.view))
        for (suffix, appearance) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua), ("-contrast", .accessibilityHighContrastAqua)] {
            try captureQualityWindow(window, name: "waveform-compare" + suffix, appearance: appearance)
        }
    }
}

extension WaveformVisualEditingTests {
    @Test func fitAndPreviousViewRestoreTheSameAnchorRangeAndAmplitude() throws {
        try editor(overview: false) { session, _, _ in
            session.seek(to: 510)
            session.select(100..<101)
            session.perform(.verticalZoomIn)
            session.zoom(length: 800)
            let view = WaveformZoom(session)
            session.perform(.zoomSelection)
            #expect(session.visibleRange == 100..<101)
            session.perform(.verticalZoomOut)
            session.perform(.zoomSelection)
            #expect(WaveformZoom(session) == view)
            session.perform(.zoomIn)
            session.navigation.waveformPixels *= 2
            #expect(session.navigation.zoomAnchor == 510)
            session.perform(.previousZoom)
            #expect(WaveformZoom(session) == view)
            #expect(session.position == 510 && session.selection == 100..<101)
        }
    }

    @Test func sourceAndProjectRulersUseTheSameDropFrameBoundaryWithoutChangingTheClock() throws {
        let code = ProgrammeTimecode(rate: .ntscDrop)
        let minute = try code.rate.firstSample(1800, rate: 48_000)
        let reference = RulerReference(clock: code, sourceOffset: 48_000)
        #expect(reference.timecode(minute, rate: 48_000, origin: .document, displayRate: "Document") == "00:01:00;02")
        #expect(reference.timecode(minute - 48_000, rate: 48_000, origin: .source, displayRate: "Document") == "00:01:00;02")
        #expect(reference.timecode(minute, rate: 48_000, origin: .document, displayRate: "25") == "00:01:00:01")
        #expect(reference.clock == code)
    }
}
