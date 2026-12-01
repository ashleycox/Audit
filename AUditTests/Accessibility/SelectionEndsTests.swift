import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct SelectionEndsTests {
    @Test func endpointContextsRespectTheStartAndEndOfTheSound() throws {
        try sound { editor, _ in
            let target = SelectionEndsTarget.waveform(editor)
            // At 8 kHz the requested context is 400 frames on either side. The first and last assertions keep the
            // valid half when the other half would extend past the file.
            #expect(target.context(around: 0, seconds: 0.05) == 0..<400)
            #expect(target.context(around: 500, seconds: 0.05) == 100..<900)
            #expect(target.context(around: 1_000, seconds: 0.05) == 600..<1_000)
        }
    }

    @Test func projectNudgesKeepTheOtherBracketAndEditTarget() throws {
        let defaults = try preferences()
        let timeline = TimelineSession(speech: silent(defaults), defaults: defaults)
        defer { timeline.close() }
        let asset = UUID()
        let track = TimelineTrack(name: "Interview", regions: [.init(asset: asset, name: "Excerpt", start: 0, source: 0..<1_000)])
        timeline.load(.init(sampleRate: 8_000, tracks: [track], assets: [asset: try clip()]))
        timeline.selectTrack(track.id)
        timeline.selection = 200..<400
        timeline.position = 60
        defaults.set("frames", forKey: NavigationDistance.fineEdge.unitKey)
        defaults.set(9, forKey: NavigationDistance.fineEdge.key(.frames))
        let target = SelectionEndsTarget.project(timeline)

        target.nudge(.nudgeFinishEarlier, visible: 100..<600)

        #expect(timeline.selection == 200..<391)
        #expect(timeline.position == 60)
        #expect(timeline.selectedTracks == [track.id])
    }

    @Test func auditionUsesTheContextFramesAndIncludesAnEofBoundary() throws {
        try sound { editor, playback in
            editor.select(100..<1_000)
            let target = SelectionEndsTarget.waveform(editor)

            target.audition(target.context(around: target.selection.upperBound, seconds: 0.05))

            #expect(playback.start == 600 && playback.finish == 1_000)
            #expect(editor.selection == 100..<1_000)
        }
    }

    @Test func selectionEndsHonoursEmptyAndBusyCommands() throws {
        try sound { editor, _ in
            editor.select(200..<200)
            #expect(!editor.canPerform(.selectionEnds))
            editor.select(100..<600)
            #expect(editor.canPerform(.selectionEnds))
            editor.perform(.selectionEnds)
            #expect(editor.navigation.dialog == .selectionEnds)

            editor.documentAllowsEdits = { false }
            #expect(!editor.canPerform(.selectionEnds))
            let target = SelectionEndsTarget.waveform(editor)
            target.nudge(.nudgeStartLater, visible: 0..<600)
            #expect(editor.selection == 100..<600)
        }
    }

    @Test func sheetRendersBothContextsAndActivatesTheSameNudgeThroughItsShortcut() async throws {
        let defaults = try preferences()
        let playback = SilentPlayback()
        let editor = EditorSession(clip: try clip(), displayName: "Selection Ends", speech: silent(defaults), defaults: defaults, audio: playback)
        defer { editor.close() }
        editor.select(170..<740)
        editor.seek(to: 50)
        let content = SelectionEndsView(target: .waveform(editor)).background(Color(nsColor: .windowBackgroundColor)).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try #require(window.contentView)
        for (label, width, appearance) in [
            ("compact-light", 420.0, NSAppearance.Name.aqua), ("wide-dark", 680, .darkAqua),
            ("high-contrast", 540, .accessibilityHighContrastAqua)
        ] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(.init(width: width, height: 320))
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if Set(waveformReadouts(in: window).filter { $0.contains("dBFS") }).count >= 2 { break }
                await Task.yield()
            }
            let readings = waveformReadouts(in: window)
            #expect(readings.contains { $0.contains("Start waveform context") && $0.contains("dBFS") }, "\(readings)")
            #expect(readings.contains { $0.contains("Finish waveform context") && $0.contains("dBFS") }, "\(readings)")
            try captureQualityWindow(window, name: "selection-ends-" + label, appearance: appearance)
        }
        let actions = InterfaceShortcuts().controls(in: window)
        let target = try #require(SelectionEndsView.shortcutTargets.first { $0.title.hasSuffix("Start Earlier — Activate") })
        let nudge = try #require(actions.first { $0.target == target })
        editor.perform(.pause)
        #expect(nudge.perform())
        #expect(editor.selection == 90..<740)
        #expect(editor.position == 50)
        #expect(playback.isRunning)
        window.setContentSize(.init(width: 420, height: 320))
        try captureQualityWindow(window, name: "selection-ends-paused-nudge", appearance: .aqua)
        #expect(!window.isVisible)
    }

    private func waveformReadouts(in window: NSWindow) -> [String] {
        var seen: [ObjectIdentifier: AnyObject] = [:]
        var nodes: [AnyObject] = [window] + (window.contentView.map { [$0 as AnyObject] } ?? [])
        var readings: [String] = []
        while let node = nodes.popLast() {
            guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            let value = (node as? NSObject).flatMap {
                $0.responds(to: selector) ? $0.perform(selector)?.takeUnretainedValue() as? String : nil
            } ?? AUditControlString(node, "AXValue")
            let label = ["AXDescription", "AXTitle", "AXIdentifier"].map { AUditControlString(node, $0) }.joined(separator: " ")
            let text = label + " " + value
            if text.contains("waveform context") { readings.append(text) }
            nodes.append(contentsOf: AUditControlChildren(node).map { $0 as AnyObject })
        }
        return readings
    }

    private func clip() throws -> AudioClip {
        let samples = (0..<1_000).map { Float(sin(Double($0) * 0.08) * 0.6) }
        return try AudioClip(samples: [samples], sampleRate: 8_000)
    }

    private func preferences() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    private func silent(_ defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }

    private func sound(_ exercise: (EditorSession, SilentPlayback) throws -> Void) throws {
        let defaults = try preferences()
        let playback = SilentPlayback()
        let session = EditorSession(clip: try clip(), displayName: "Selection Ends", speech: silent(defaults), defaults: defaults, audio: playback)
        defer { session.close() }
        try exercise(session, playback)
    }
}
