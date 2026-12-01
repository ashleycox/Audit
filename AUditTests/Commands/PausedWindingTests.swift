import AppKit
import Testing
@testable import AUdit

@MainActor struct PausedWindingTests {
    @Test func timelineFastForwardAtNormalSpeedUsesWindingAnnouncementsAcrossASeek() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // Set fast-forward to the normal playback rate to isolate how the winding command
        // determines its announcement.
        defaults.set(1.0, forKey: "fastForwardSpeed")
        defaults.set(true, forKey: SpeechEvent.transport.key(.winding))
        var announcements: [String] = []
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in announcements.append(text) })
        let player = SilentTimelinePlayback()
        let timeline = TimelineSession(speech: speech, defaults: defaults, transport: player)
        defer { timeline.close() }
        timeline.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: 200)]))
        try #require(timeline.perform(.fastForward))
        await timeline.playbackRequest?.value
        #expect(timeline.speechState == .winding && announcements == ["Fast-forwarding"])
        timeline.seek(20)
        await timeline.playbackRequest?.value
        #expect(timeline.status == "Fast-forwarding" && timeline.speechState == .winding)
    }

    @Test func silentStepsFollowZoomInBothEditorsAndClampAtEnds() throws {
        try withMode(.step) {
            let source = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
            let editor = EditorSession(clip: source, displayName: "Winding")
            let timeline = TimelineSession()
            defer { editor.close(); timeline.close() }
            timeline.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: source.frameCount)]))
            editor.perform(.pause)
            timeline.perform(.pause)
            editor.seek(to: 24_000)
            timeline.seek(24_000)
            for (length, position) in [(48_000, 28_800), (8_000, 29_600)] {
                editor.zoom(length: length)
                timeline.zoom(length)
                editor.perform(.fastForward)
                timeline.perform(.fastForward)
                #expect(editor.position == position && timeline.position == position)
                #expect(editor.transportLabel == "Paused" && timeline.status == "Paused")
                #expect(timeline.playbackRequest == nil)
            }
            editor.seek(to: 4)
            timeline.seek(4)
            editor.perform(.rewind)
            timeline.perform(.rewind)
            #expect(editor.position == 0 && timeline.position == 0)
        }
    }

    @Test func releaseCancelsPendingTimelineMixAndTracksPhysicalKey() async throws {
        let timeline = TimelineSession()
        defer { timeline.close() }
        try withMode(.hold) {
            timeline.load(TimelineProject(tracks: [TimelineTrack(name: "Track", retainedEnd: 96_000)]))
            timeline.perform(.pause)
            timeline.seek(48_000)
            let down = try key(.keyDown, code: 40, characters: "k", modifiers: .option)
            #expect(timeline.perform(.fastForward, at: nil, inputEvent: down))
            #expect(timeline.status == "Preparing playback" && timeline.pausedWinding.isHolding)
            #expect(!timeline.pausedWinding.release(try key(.keyUp, code: 38, characters: "j")))
            #expect(timeline.pausedWinding.release(try key(.keyUp, code: 40, characters: "k")))
            #expect(timeline.status == "Paused" && timeline.playbackRequest == nil)
        }
        await Task.yield()
        #expect(!timeline.playing && timeline.position == 48_000)
    }

    @Test func defaultHoldsAndClicksAuditionOneStepWhilePlayingAndOptOutLatch() throws {
        try withMode(nil) {
            let winding = PausedWinding()
            let down = try key(.keyDown, code: 38, characters: "j")
            guard case .hold(_, end: 0) = winding.action(isPaused: true, event: down, forward: false, frame: 50, end: 100, step: 10)
            else { Issue.record("Expected a held rewind"); return }
            // A missing key event models a button or accessibility activation, with no future key-up to end a
            // hold. A one-step audition covers this paused route.
            guard case .audition(to: 60) = winding.action(isPaused: true, event: nil, forward: true, frame: 50, end: 100, step: 10)
            else { Issue.record("Expected a one-step audition"); return }
            guard case .continuous = winding.action(isPaused: false, event: down, forward: false, frame: 50, end: 100, step: 10)
            else { Issue.record("Expected latched winding from playback"); return }
            withMode(.continuous) {
                guard case .continuous = winding.action(isPaused: true, event: down, forward: false, frame: 50, end: 100, step: 10)
                else { Issue.record("Expected latched winding with Keep winding selected"); return }
            }
        }
    }

    @Test func changingFocusEndsOnlyTheCurrentHold() throws {
        let winding = PausedWinding()
        var releases = [UInt64?]()
        let first = try key(.keyDown, code: 38, characters: "j")
        let second = try key(.keyDown, code: 37, characters: "l")
        winding.track(first) { _ in Issue.record("A superseded key finished the new wind") }
        winding.track(second) { releases.append($0) }
        #expect(!winding.release(try key(.keyUp, code: 38, characters: "j")))
        winding.lostFocus()
        #expect(!winding.isHolding && releases.count == 1)
        #expect(!winding.release(try key(.keyUp, code: 37, characters: "l")))
    }

    @Test func pointerReleaseAndDragOutEndTheHoldAndAccessiblePressAuditionsOnce() throws {
        try withMode(.hold) {
            let winding = PausedWinding()
            let button = WindingButton.Control(title: "Rewind", target: nil, action: #selector(WindingButton.Control.activate))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView?.addSubview(button)
            button.frame = NSRect(x: 10, y: 10, width: 40, height: 24)
            button.paused = true
            button.winding = winding
            button.target = button
            var released = 0
            var activated = 0
            button.perform = { event in
                if let event { winding.track(event) { _ in released += 1 } } else { activated += 1 }
            }
            let windowNumber = window.windowNumber
            func pointer(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: windowNumber, context: nil,
                                                eventNumber: 1, clickCount: 1, pressure: 1))
            }
            let inside = NSPoint(x: 20, y: 16)
            button.mouseDown(with: try pointer(.leftMouseDown, inside))
            #expect(winding.isHolding)
            button.mouseUp(with: try pointer(.leftMouseUp, inside))
            #expect(!winding.isHolding && released == 1 && activated == 0)
            button.mouseDown(with: try pointer(.leftMouseDown, inside))
            button.mouseDragged(with: try pointer(.leftMouseDragged, NSPoint(x: 90, y: 45)))
            #expect(!winding.isHolding && released == 2)
            button.mouseUp(with: try pointer(.leftMouseUp, inside))
            #expect(released == 2 && activated == 0)
            #expect(button.accessibilityPerformPress())
            #expect(!winding.isHolding && activated == 1)
        }
    }

    private func withMode<T>(_ mode: PausedWindMode?, _ body: () throws -> T) rethrows -> T {
        let defaults = UserDefaults.standard
        let name = PausedWindMode.preference
        let previous = defaults.object(forKey: name)
        defer { defaults.set(previous, forKey: name) }
        defaults.set(mode?.rawValue, forKey: name)
        return try body()
    }

    private func key(_ type: NSEvent.EventType, code: UInt16, characters: String,
                     modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: 0, context: nil, characters: characters,
                                      charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
}
