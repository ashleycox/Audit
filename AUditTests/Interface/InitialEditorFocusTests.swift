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
        // An empty sound offers Record even with both control strips hidden.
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

        if choice == "editor" {
            #expect((window.firstResponder as? WaveformInput)?.overview == false)
        } else if layout == .stereo {
            try expectFocus(on: "waveform.editChannels", in: window)
        } else {
            try expectFocus(on: EditorCommand.record.title, in: window)
        }
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test(arguments: ["editor", "first"])
    func emptyProjectFocusStartsOnTheProjectControls(_ choice: String) async throws {
        try await withProject(tracks: [], choice: choice) { _, window, defaults in
            window.applyInitialFocus(in: defaults)
            try expectFocus(on: "layout.collapseProject", role: .button, in: window)
        }
    }

    @Test(arguments: ["editor", "first"])
    func projectFocusUsesTheSelectedLaneOrProjectControls(_ choice: String) async throws {
        let tracks = [TimelineTrack(name: "First"), TimelineTrack(name: "Second")]
        try await withProject(tracks: tracks, choice: choice) { session, window, defaults in
            session.requestTrackFocus(tracks[1].id)
            window.applyInitialFocus(in: defaults)
            await Task { @MainActor in }.value
            if choice == "editor" {
                #expect((window.firstResponder as? LaneResponder)?.track.id == tracks[1].id)
            } else {
                try expectFocus(on: "layout.collapseProject", role: .button, in: window)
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

extension InitialEditorFocusTests {
    @Test func emptyProjectActionsCreateOneTrackAndHandFocusToItsLane() async throws {
        try await withProject(tracks: [], choice: "editor") { session, window, _ in
            let content = try #require(window.contentView)
            for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (900, 560, .darkAqua),
                                                (1200, 720, .accessibilityHighContrastAqua)] {
                window.setContentSize(.init(width: width, height: height))
                content.layoutSubtreeIfNeeded()
                try captureQualityWindow(window, name: "empty-project-" + String(width), appearance: appearance)
            }
            @MainActor func actions() -> [InterfaceShortcuts.Action] { InterfaceShortcuts().controls(in: window) }
            let target = ShortcutTarget(kind: "control", context: "Multitrack", name: "emptyEditor.addMonoTrack", action: "Activate")
            let add = try #require(actions().first { $0.target == target })
            try #require(add.perform())
            let limit = ContinuousClock.now + .seconds(3)
            while !(window.firstResponder is LaneResponder) && ContinuousClock.now < limit {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect(session.project.tracks.count == 1 && session.project.tracks.first?.format == .mono)
            #expect((window.firstResponder as? LaneResponder)?.track.id == session.project.tracks.first?.id)
            #expect(!actions().contains { $0.target == target })
        }
    }

    @Test func emptySoundOffersTheAvailableCommandKeysAndDisappearsWhenAudioArrives() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: .empty, displayName: "audit-demo.wav", speech: speech, defaults: defaults)
        defer { session.close() }
        let view = EditorView(session: session).defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor))
        let controller = DocumentWindow.controller(for: view, speech: speech)
        let window = try #require(controller.window as? DocumentWindow)
        window.identifier = .init("AUdit.Surface.Waveform")
        defer { window.close() }
        let content = try #require(window.contentView)
        for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (900, 560, .darkAqua),
                                            (1200, 720, .accessibilityHighContrastAqua)] {
            window.setContentSize(.init(width: width, height: height))
            content.layoutSubtreeIfNeeded()
            try captureQualityWindow(window, name: "empty-sound-" + String(width), appearance: appearance)
        }
        let record = ShortcutTarget(kind: "control", context: "Waveform", name: "emptyEditor.record", action: "Activate")
        #expect(InterfaceShortcuts().controls(in: window).contains { $0.target == record && $0.enabled })
        session.change(to: try .silence(frames: 800, sampleRate: 8_000, channels: 1), playhead: 0, selected: 0..<0, name: "Silence")
        content.layoutSubtreeIfNeeded()
        #expect(!InterfaceShortcuts().controls(in: window).contains { $0.target == record })
    }
}
