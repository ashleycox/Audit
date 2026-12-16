import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AccessibleEditorLayoutTests {
    @Test func savedLayoutRestoresLargeTextAndTheIndependentDisplayChoices() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        defaults.set(EditorDisplay.TransportLabels.icons.rawValue, forKey: EditorDisplay.Key.transportLabels)
        defaults.set(true, forKey: EditorDisplay.Key.strongGuides)
        defaults.set(true, forKey: EditorDisplay.Key.channelPatterns)
        defaults.set(true, forKey: EditorDisplay.Key.numericMeters)
        defaults.set(false, forKey: EditorDisplay.Key.clippingIndicator)

        // Clear the preference domain between encoding and applying the layout. This makes the decoded layout
        // the only possible source of the restored settings.
        let saved = try JSONEncoder().encode(WaveformWindowLayout(defaults: defaults))
        defaults.removePersistentDomain(forName: suite)
        try JSONDecoder().decode(WaveformWindowLayout.self, from: saved).apply(to: defaults)

        #expect(defaults.string(forKey: EditorDisplay.Key.textSize) == EditorDisplay.TextSize.extraLarge.rawValue)
        #expect(defaults.string(forKey: EditorDisplay.Key.transportLabels) == EditorDisplay.TransportLabels.icons.rawValue)
        #expect(defaults.bool(forKey: EditorDisplay.Key.strongGuides))
        #expect(defaults.bool(forKey: EditorDisplay.Key.channelPatterns))
        #expect(defaults.bool(forKey: EditorDisplay.Key.numericMeters))
        #expect(!defaults.bool(forKey: EditorDisplay.Key.clippingIndicator))
    }

    @Test func closeWaveformBracketsRespondToTheNearestHandle() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip(samples: [Array(repeating: 0.2, count: 100)], sampleRate: 8_000)
        let session = EditorSession(clip: clip, displayName: "Close brackets", speech: silentSpeech(in: defaults), defaults: defaults)
        session.select(30..<31)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); session.close() }
        let input = WaveformInput(frame: .zero)
        input.boundaryHitWidth = 9
        input.session = session
        window.contentView = input
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: .init(x: x, y: 50), modifierFlags: [],
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }

        input.mouseDown(with: try mouse(.leftMouseDown, 124))
        input.mouseDragged(with: try mouse(.leftMouseDragged, 160))
        input.mouseUp(with: try mouse(.leftMouseUp, 160))
        #expect(session.selection == 30..<40)
        #expect(!window.isVisible)
    }

    @Test func projectPlaybackPeaksCanBeResetWithoutChangingTheEdit() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = try project(in: defaults)
        defer { session.close() }
        let track = try #require(session.project.tracks.first)
        session.playbackPeakHold.update(.init(tracks: [track.id: 0.75], master: [1.1, 0.5]), at: 1, profiles: .init())
        // Advance the supplied timestamp and reduce all levels. The higher readings must still be present
        // before Reset so clearing the displayed peaks is observable.
        session.playbackPeakHold.update(.init(tracks: [track.id: 0.12], master: [0.1, 0.2]), at: 2, profiles: .init())
        #expect(session.playbackPeakHold.master[0]?.peak == 1.1)
        #expect(session.playbackPeakHold.tracks[track.id]?.peak == 0.75)
        let selection = session.selection
        let position = session.position

        try #require(session.canPerform(.resetMeterPeaks))
        try #require(session.perform(.resetMeterPeaks))
        #expect(!session.canPerform(.resetMeterPeaks))
        #expect(session.playbackPeakHold.isEmpty)
        #expect(session.selection == selection && session.position == position)
    }

    @Test func sourceResetClearsOnlyTheAssignedChannelAndHonoursBusyState() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = EditorSession(clip: try source(), displayName: "audit-demo.wav", speech: silentSpeech(in: defaults), defaults: defaults)
        defer { session.close() }
        session.meter.reset()
        #expect(!session.canPerform(.resetMeterPeaks))
        session.meter.update(session, at: 4_000)
        let deadline = ContinuousClock.now + .seconds(5)
        while session.meter.held.count < 2 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(session.canPerform(.resetMeterPeaks))
        let left = try #require(session.meter.held[0]?.peak)
        let view = TransportControls(session: session).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.identifier = .init("AUdit.Surface.Waveform")
        window.setContentSize(.init(width: 950, height: 128))
        await Task.yield()
        let router = InterfaceShortcuts()
        func reset(_ channel: Int) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let id = ShortcutTarget(kind: "control", context: "Waveform", name: "meter.reset.source.\(channel)", action: "Activate")
            #expect(WaveformShortcutCatalogue.targets.contains(id))
            return try #require(router.controls(in: window).first { $0.target == id })
        }
        let right = try reset(1)
        try #require(right.enabled && right.perform())
        await Task.yield()
        #expect(session.meter.held[0]?.peak == left && session.meter.held[1] == nil)
        let cleared = try reset(1)
        #expect(!cleared.enabled && !cleared.perform())
        let enabled = try reset(0)
        session.documentAllowsEdits = { false }
        #expect(!session.canPerform(.resetMeterPeaks))
        // A document can become busy after its contextual menu opens.
        _ = enabled.perform()
        #expect(session.meter.held[0]?.peak == left)
        session.documentAllowsEdits = { true }
        session.perform(.resetMeterPeaks)
        #expect(session.meter.held.isEmpty && !session.canPerform(.resetMeterPeaks))
        #expect(!window.isVisible)
    }

    @Test func stoppingAnEditorLeavesOnlyTheManuallyLatchedSourceOverload() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(true, forKey: "meterResetWhenStopped")
        defaults.set(MeterProfile.ClipReset.manual.rawValue, forKey: "meterClipReset")
        defer { defaults.removePersistentDomain(forName: domain) }
        let clip = try AudioClip(samples: [[1.2, 0, 0], [0, 0, 0]], sampleRate: 8_000)
        let session = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: silentSpeech(in: defaults),
                                    defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.meter.update(session, at: 0)
        let deadline = ContinuousClock.now + .seconds(5)
        while session.meter.held.count < 2 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(session.meter.held[1]?.peak == 0)
        session.halt(state: "Stopped")
        #expect(session.meter.held[1] == nil)
        #expect(session.meter.held[0]?.peak == nil && session.meter.held[0]?.clipped == true)
        try #require(session.canPerform(.resetMeterPeaks))
        session.perform(.resetMeterPeaks)
        #expect(session.meter.held.isEmpty && !session.canPerform(.resetMeterPeaks))
    }

    @Test func trackAndMasterButtonsResetOnlyTheirDisplayedSignal() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = try project(in: defaults)
        defer { session.close() }
        let track = try #require(session.project.tracks.first)
        session.setTrackCommandTarget(track.id)
        session.playbackPeakHold.update(.init(tracks: [track.id: 0.6], master: [0.9, 0.4]), at: 0, profiles: .init())
        session.playbackPeakHold.input.update(.init(values: [track.id: 0.8]), at: 0)
        session.checkingInputs = true
        let view = VStack {
            TimelineTrackMeter(session: session, track: track, showsBar: true)
            TimelineMasterMeter(session: session, channel: 0)
            TimelineMasterMeter(session: session, channel: 1)
        }.defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.identifier = .init("AUdit.Surface.Multitrack")
        window.setContentSize(.init(width: 180, height: 90))
        await Task.yield()
        func reset(_ identifier: String) async throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: "Multitrack", name: "meter.reset." + identifier, action: "Activate")
            #expect(WaveformShortcutCatalogue.targets.contains(target))
            let action = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
            try #require(action.enabled && action.perform())
            await Task.yield()
        }
        try await reset("track")
        #expect(session.playbackPeakHold.input.held.isEmpty && session.playbackPeakHold.tracks[track.id]?.peak == 0.6)
        try await reset("master.1")
        #expect(session.playbackPeakHold.master[1] == nil && session.playbackPeakHold.master[0]?.peak == 0.9)
        session.checkingInputs = false
        await Task.yield()
        try await reset("track")
        #expect(session.playbackPeakHold.tracks[track.id] == nil && session.playbackPeakHold.master[0]?.peak == 0.9)
        #expect(!window.isVisible)
    }

    @Test func enlargedEditorsRenderAtMinimumAndWideSizes() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        defaults.set(true, forKey: EditorDisplay.Key.strongGuides)
        defaults.set(true, forKey: EditorDisplay.Key.channelPatterns)
        defaults.set("overlay", forKey: "channelArrangement")
        defaults.set("side", forKey: "transportLayout")
        let editor = EditorSession(clip: try source(), displayName: "Waveform", speech: silentSpeech(in: defaults), defaults: defaults)
        editor.select(1_600..<4_500)
        editor.setPreviewRange(4_900..<7_850)
        editor.seek(to: 3_200)
        editor.meter.update(editor, at: editor.position)
        let timeline = try project(in: defaults)
        let track = try #require(timeline.project.tracks.first)
        timeline.playbackPeakHold.update(.init(tracks: [track.id: 1.2], master: [1.05, 0.5], trackOverloads: [track.id], masterOverloads: [0]), at: 1, profiles: .init())
        // This fixture is stopped. Match TimelineSession.halt so the held
        // peak remains visible without reporting an overload on silence.
        timeline.playbackPeakHold.stop()
        #expect(timeline.playbackPeakHold.master[0]?.clipped == true)
        #expect(timeline.playbackPeakHold.live.masterOverloads.isEmpty)
        defer { editor.close(); timeline.close() }

        try await inspect(EditorView(session: editor).defaultAppStorage(defaults), name: "large-waveform") { content in
            findView(in: content, as: WaveformInput.self) { !$0.overview }
        } ready: { input, _ in
            let elements = input.accessibilityChildren() as? [NSAccessibilityElement] ?? []
            return editor.meter.held[0]?.peak ?? 0 >= 1 && elements.contains {
                ($0.accessibilityValue() as? String)?.hasPrefix("First sample above") == true
            }
        }
        try await inspect(TimelineView(session: timeline).defaultAppStorage(defaults), name: "large-project") { content in
            findView(in: content, as: LaneResponder.self) { $0.track.id == track.id }
        } ready: { responder, view in
            guard let input = responder as? LaneResponder else { return false }
            let lane = input.convert(input.bounds, to: view)
            guard lane.width > 100, lane.height > 20,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: lane) else { return false }
            view.cacheDisplay(in: lane, to: bitmap)
            let columns = bitmap.pixelsWide * 65 / 100 ..< bitmap.pixelsWide * 85 / 100
            return timelineWaveformIsDrawn(bitmap, in: input, channels: 2, columns: columns)
        }
    }

    private func inspect(_ content: some View, name: String, responder: (NSView) -> NSView?,
                         ready: (NSView, NSView) -> Bool) async throws {
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content.background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (suffix, size, appearance) in [
            ("minimum-light", NSSize(width: 420, height: 320), NSAppearance.Name.aqua),
            ("minimum-dark", NSSize(width: 420, height: 320), .darkAqua),
            ("mid-contrast", NSSize(width: 860, height: 580), .accessibilityHighContrastAqua),
            ("wide-dark", NSSize(width: 1_440, height: 900), .darkAqua)
        ] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            let view = try #require(window.contentView)
            let deadline = ContinuousClock.now + .seconds(3)
            var rendered = false
            while ContinuousClock.now < deadline {
                view.layoutSubtreeIfNeeded()
                if let input = responder(view), ready(input, view) {
                    rendered = true
                    break
                }
                await Task.yield()
            }
            let input = try #require(responder(view))
            #expect(rendered, "The \(name) samples must render at \(suffix).")
            #expect(input.bounds.width > 220 && input.bounds.height >= 40)
            #expect(input.visibleRect.height >= 40, "The \(name) lane must retain at least 40 visible points at \(suffix).")
            try #require(window.makeFirstResponder(input))
            #expect(!window.isVisible)
            try captureQualityWindow(window, name: name + "-" + suffix, appearance: appearance)
            if ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil,
               let waveform = input as? WaveformInput, let session = waveform.session {
                let visible = session.visibleRange
                let up = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}",
                    isARepeat: false, keyCode: 126))
                waveform.shortcuts = ShortcutStore(defaults: session.defaults)
                waveform.keyDown(with: up)
                #expect(session.visibleRange.count < visible.count)
                await Task.yield()
                try captureQualityWindow(window, name: name + "-zoom-" + suffix, appearance: appearance)
                session.setVisibleRange(visible)
            }
        }
    }

    private func findView<T: NSView>(in view: NSView, as type: T.Type, where matches: (T) -> Bool) -> T? {
        if let result = view as? T, matches(result) { return result }
        for child in view.subviews {
            if let result = findView(in: child, as: type, where: matches) { return result }
        }
        return nil
    }

    private func source() throws -> AudioClip {
        let left = (0..<8_000).map { Float(sin(Double($0) * 0.025 + sin(Double($0) * 0.003)) * 1.12) }
        let right = (0..<8_000).map { Float(sin(Double($0) * 0.006 + sin(Double($0) * 0.001)) * 0.76) }
        return try AudioClip(samples: [left, right], sampleRate: 8_000)
    }

    private func project(in defaults: UserDefaults) throws -> TimelineSession {
        let asset = UUID()
        let voice = TimelineRegion(asset: asset, name: "Dialogue", start: 0, source: 0..<8_000)
        let music = TimelineRegion(asset: asset, name: "Music", start: 700, source: 0..<7_300)
        let session = TimelineSession(speech: silentSpeech(in: defaults), defaults: defaults)
        session.load(.init(sampleRate: 8_000, tracks: [TimelineTrack(name: "Dialogue", regions: [voice]),
                                                       TimelineTrack(name: "Music", regions: [music], locked: true)], assets: [asset: try source()]))
        session.selection = 1_600..<4_500
        session.seek(3_200)
        return session
    }

    private func silentSpeech(in defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }
}

@MainActor func timelineWaveformIsDrawn(_ bitmap: NSBitmapImageRep, in lane: LaneResponder, channels: Int,
                                      columns: Range<Int>) -> Bool {
    let layout = TimelineClipGeometry(size: lane.bounds.size, visible: 0..<1, labelHeight: lane.labelHeight)
    let midpoint = layout.waveformMidpoint(channel: 0, channels: channels)
    let scale = CGFloat(bitmap.pixelsHigh) / lane.bounds.height
    // Probe across the first channel's centre so the clip-name band cannot mask the samples.
    let first = max(0, Int((midpoint - 1.5) * scale))
    let last = min(bitmap.pixelsHigh - 1, Int((midpoint + 1.5) * scale))
    guard first <= last else { return false }
    return (first...last).contains { row in Set(columns.compactMap { bitmap.colorAt(x: $0, y: row) }).count > 2 }
}

/// Wait for actual audio peaks before inspecting a hosted timeline or capturing Help.
@MainActor func waitForTimelineWaveform(in window: NSWindow, track: TimelineTrack, visible: Range<Int>) async throws {
    let content = try #require(window.contentView)
    let region = try #require(track.regions.first)
    func lane(in view: NSView) -> LaneResponder? {
        if let input = view as? LaneResponder, input.track.id == track.id { return input }
        return view.subviews.lazy.compactMap { lane(in: $0) }.first
    }
    var passes = 0
    var lastBounds = NSRect.zero
    func hasWaveform() -> Bool {
        content.layoutSubtreeIfNeeded()
        passes += 1
        guard !visible.isEmpty, let input = lane(in: content), input.bounds.width > 10 else { return false }
        let rect = content.convert(input.bounds, from: input)
        lastBounds = rect
        // Cache only the lane. Discard each bitmap and its temporary
        // colours before another pass, including when a probe fails.
        return autoreleasepool {
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: rect) else { return false }
            content.cacheDisplay(in: rect, to: bitmap)
            let first = (region.start + region.source.count / 5 - visible.lowerBound) * bitmap.pixelsWide / visible.count
            let last = (region.start + region.source.count * 2 / 5 - visible.lowerBound) * bitmap.pixelsWide / visible.count
            let columns = (first..<last).clamped(to: 0..<bitmap.pixelsWide)
            return timelineWaveformIsDrawn(bitmap, in: input, channels: 2, columns: columns)
        }
    }

    // Offscreen windows get no initial display pass. The first bitmap
    // starts SwiftUI's asynchronous peak request and can itself be slow
    // on a busy host. Give the result a chance to appear after that pass.
    try Task.checkCancellation()
    if hasWaveform() { return }
    let deadline = ContinuousClock.now + .seconds(5)
    repeat {
        // Task.yield can reschedule ahead of AppKit. Let the main run
        // loop install completed drawings before inspecting their pixels.
        await withCheckedContinuation { continuation in
            RunLoop.main.perform { continuation.resume() }
        }
        try Task.checkCancellation()
        if hasWaveform() { return }
    } while ContinuousClock.now < deadline
    Issue.record("No waveform for \(track.name) at \(lastBounds) after \(passes) display passes.")
}
