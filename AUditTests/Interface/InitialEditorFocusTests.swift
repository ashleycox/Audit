import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct InitialEditorFocusTests {
    enum SoundLayout { case empty, stereo, transportHidden, bothStripsHidden }

    @Test(arguments: ["editor", "first"], [SoundLayout.empty, .stereo, .transportHidden, .bothStripsHidden])
    func soundFocusStartsOnTheWaveformOrTheFirstEnabledControl(_ choice: String, layout: SoundLayout) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(choice, forKey: "initialEditorFocus")
        // In an empty sound, Read Selection Length can still announce zero.
        // With both strips hidden there are no controls ahead of the waveform.
        let hideTransport = layout == .transportHidden || layout == .bothStripsHidden
        defaults.set(hideTransport ? "hidden" : "bottom", forKey: "transportLayout")
        defaults.set(layout != .bothStripsHidden, forKey: "showSelectionControls")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let clip: AudioClip = layout == .stereo ? try AudioClip(samples: [[0, 1], [1, 0]], sampleRate: 48_000) : .empty
        let session = EditorSession(clip: clip, displayName: "Focus", speech: speech, defaults: defaults)
        defer { session.close() }
        let controller = DocumentWindow.controller(for: EditorView(session: session).defaultAppStorage(defaults), speech: speech)
        let window = try #require(controller.window as? DocumentWindow)
        defer { window.close() }
        window.applyInitialFocus(in: defaults)

        if choice == "editor" || layout == .bothStripsHidden {
            #expect((window.firstResponder as? WaveformInput)?.overview == false)
        } else if layout == .transportHidden {
            try expectFocus(on: EditorCommand.readLength.rawValue, in: window)
        } else if layout == .stereo {
            try expectFocus(on: "waveform.editChannels", in: window)
        } else {
            try expectFocus(on: EditorCommand.record.title, in: window)
        }
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test(arguments: ["editor", "first"])
    func emptyProjectFocusStartsOnTheTracksMenu(_ choice: String) async throws {
        try await withProject(tracks: [], choice: choice) { _, window, defaults in
            window.applyInitialFocus(in: defaults)
            try expectFocus(on: "waveform", role: .menuButton, in: window)
        }
    }

    @Test(arguments: ["editor", "first"])
    func projectFocusUsesTheSelectedLaneOrTheTracksMenu(_ choice: String) async throws {
        let tracks = [TimelineTrack(name: "First"), TimelineTrack(name: "Second")]
        try await withProject(tracks: tracks, choice: choice) { session, window, defaults in
            session.requestTrackFocus(tracks[1].id)
            window.applyInitialFocus(in: defaults)
            await Task { @MainActor in }.value
            if choice == "editor" {
                #expect((window.firstResponder as? LaneResponder)?.track.id == tracks[1].id)
            } else {
                try expectFocus(on: "waveform", role: .menuButton, in: window)
            }

            // Returning to the window must leave subsequent keyboard navigation intact.
            session.requestTrackFocus(tracks[0].id)
            let deadline = ContinuousClock.now + .seconds(3)
            while (window.firstResponder as? LaneResponder)?.track.id != tracks[0].id && ContinuousClock.now < deadline {
                window.contentView?.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            window.applyInitialFocus(in: defaults)
            #expect((window.firstResponder as? LaneResponder)?.track.id == tracks[0].id)
        }
    }

    private func withProject(
        tracks: [TimelineTrack], choice: String,
        check: @MainActor (TimelineSession, DocumentWindow, UserDefaults) async throws -> Void
    ) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(choice, forKey: "initialEditorFocus")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults)
        session.load(TimelineProject(tracks: tracks))
        let document = TimelineDocument()
        document.fileType = SoundDocument.projectType
        document.attach(session)
        let controller = DocumentWindow.controller(for: TimelineView(session: session).defaultAppStorage(defaults), speech: speech, waveform: false)
        document.addWindowController(controller)
        defer { document.close() }
        let window = try #require(controller.window as? DocumentWindow)
        try await check(session, window, defaults)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    private func expectFocus(on label: String, role: NSAccessibility.Role? = nil, in window: NSWindow) throws {
        let view = try #require(window.firstResponder as? NSView)
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        let point = NSPoint(x: frame.midX, y: frame.midY)
        let element = try #require(window.accessibilityHitTest(point))
        if let role { #expect(AUditControlString(element, "AXRole") == role.rawValue) }
        let names = ["AXTitle", "AXDescription", "AXIdentifier"].map { AUditControlString(element, $0) }
        #expect(names.contains(label), "Expected \(label), found \(names)")
    }
}
