import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct PlayheadAnnouncementTests {
    @Test(arguments: [false, true])
    func tapAndHoldAnnounceAtTheDocumentWindow(multitrack: Bool) throws {
        let suiteName = "PlayheadAnnouncementTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("frames", forKey: "spokenTimeUnits")
        var messages: [String] = []
        // Capture announcements in-process so both editor types can be checked with the same speech sink,
        // independent of the machine's VoiceOver setting.
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, priority in
            #expect(priority == .high)
            messages.append(text)
        }
        let clip = try AudioClip.silence(frames: 1_000, sampleRate: 48_000, channels: 1)
        let sound = EditorSession(clip: clip, displayName: "Speech test", speech: speech)
        let timeline = TimelineSession(speech: speech)
        let view: NSView
        if multitrack {
            let id = UUID()
            let region = TimelineRegion(asset: id, name: "Test", start: 0, source: 0..<clip.frameCount)
            let track = TimelineTrack(name: "Track", regions: [region])
            timeline.load(TimelineProject(tracks: [track], assets: [id: clip]))
            view = NSHostingView(rootView: TimelineLane(track: track, session: timeline))
        } else {
            let input = WaveformInput()
            input.session = sound
            view = input
        }

        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.speech = speech
        window.isReleasedWhenClosed = false
        defer { sound.close(); timeline.close(); window.close() }
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        let target = try #require(keyTarget(in: view))
        #expect(window.makeFirstResponder(target))

        try send(.keyDown, to: window)
        #expect(messages == ["Playhead, 100 frames"])
        try send(.keyDown, to: window, isRepeat: true)
        try send(.keyDown, to: window, isRepeat: true)
        #expect(messages == ["Playhead, 100 frames"])
        #expect((multitrack ? timeline.position : sound.position) == 300)
        try send(.keyUp, to: window, flags: [.command])
        #expect(messages == ["Playhead, 100 frames", "Playhead, 300 frames"])
        try send(.keyDown, to: window, isRepeat: true)
        window.resignKey()
        try send(.keyUp, to: window)
        #expect(messages.count == 2)
    }

    @Test func abandonedAndMutedSeeksRemainQuiet() throws {
        let suiteName = "PlayheadAnnouncementTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var messages: [String] = []
        var voiceOver = true
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { voiceOver }) { text, _ in messages.append(text) }
        speech.didSeek(frame: 240, rate: 48_000, input: .dragging)
        speech.didMark(start: true, frame: 240, rate: 48_000)
        speech.finishSeek(.dragging)
        #expect(messages == ["Selection start set"])

        speech.didSeek(frame: 12_000, rate: 48_000, input: .repeatingKey(124))
        speech.finishSeek(.repeatingKey(123))
        #expect(messages.count == 1)
        defaults.set(false, forKey: "announceSeekPaused")
        speech.finishSeek(.repeatingKey(124))
        speech.didSeek(frame: 24_000, rate: 48_000, input: .discrete)
        #expect(messages.count == 1)

        defaults.set(true, forKey: "announceSeekPaused")
        voiceOver = false
        speech.didSeek(frame: 48_000, rate: 48_000, input: .dragging)
        voiceOver = true
        speech.finishSeek(.dragging)
        #expect(messages.count == 1)
    }

    private func keyTarget(in view: NSView) -> NSView? {
        if view is any EditorKeyTarget { return view }
        for child in view.subviews {
            if let target = keyTarget(in: child) { return target }
        }
        return nil
    }

    private func send(_ type: NSEvent.EventType, to window: NSWindow, isRepeat: Bool = false, flags: NSEvent.ModifierFlags = []) throws {
        let rightArrow = "\u{F703}"
        let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, characters: rightArrow,
                                                 charactersIgnoringModifiers: rightArrow, isARepeat: isRepeat, keyCode: 124))
        window.sendEvent(event)
    }
}
