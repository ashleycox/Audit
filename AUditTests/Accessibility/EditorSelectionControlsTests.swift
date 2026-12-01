import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct EditorSelectionControlsTests {
    @Test func displayCommandsKeepTransportAndSelectionVisibilityIndependent() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let editor = try waveform(defaults: defaults)
        let project = TimelineSession(speech: speech(defaults), defaults: defaults)
        defer { editor.close(); project.close() }
        let sound = SelectionEndsTarget.waveform(editor), timeline = SelectionEndsTarget.project(project)
        #expect(sound.windowControlIsVisible(.toggleSelectionControls))
        #expect(sound.windowControlIsVisible(.toggleTransportControls))

        // Trigger the change in the waveform and check it through the project target too. The preference
        // should propagate without changing the separate transport visibility setting.
        editor.perform(.toggleSelectionControls)
        #expect(!timeline.windowControlIsVisible(.toggleSelectionControls))
        #expect(sound.windowControlIsVisible(.toggleTransportControls))
        #expect(project.perform(.toggleTransportControls))
        #expect(!sound.windowControlIsVisible(.toggleTransportControls))

        defaults.set("hidden", forKey: "transportLayout")
        editor.perform(.toggleTransportControls)
        #expect(sound.windowControlIsVisible(.toggleTransportControls))
        #expect(timeline.windowControlIsVisible(.toggleTransportControls))
        #expect(defaults.string(forKey: "transportLayout") == "bottom")
    }

    @Test func comparisonControlsUseTheSameStableActionInAnEditorAndSheet() {
        let target = ShortcutTarget(kind: "control", context: EditComparisonView.scope,
                                    name: "compareEdit.original", action: "Activate")
        #expect(EditComparisonView.shortcutTargets.contains(target))
        #expect(target.routesInScope("Waveform"))
        #expect(target.routesInScope("Multitrack"))
        #expect(target.routesInScope(EditComparisonView.scope))
        #expect(!target.routesInScope("Audio Analysis"))
    }

    @Test func waveformSeparatesTransportAndSelectionControlsForAccessibility() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        editor.select(1_000..<2_500)
        let view = EditorView(session: editor)
            .defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(.init(width: 420, height: 320))
        window.contentView?.layoutSubtreeIfNeeded()

        let strip = try #require(element("editor.selectionControls", in: window))
        #expect(element(EditorCommand.previewCut.rawValue, in: strip) != nil)
        let transport = try #require(element("editor.transportControls", in: window))
        #expect(element("play.fill", in: transport) != nil)
        #expect(!window.isVisible)
        try captureQualityWindow(window, name: "waveform-selection-controls", appearance: .aqua)
    }

    @Test func editComparisonRendersBesideTheWaveformInAWideWindow() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let editor = try waveform(defaults: defaults)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        editor.select(2_500..<4_800)
        editor.perform(.compareEdit)
        let view = EditorView(session: editor)
            .defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(.init(width: 1_140, height: 700))
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline && element("compareEdit.proposed", in: window) == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(element("compareEdit.proposed", in: window) != nil)
        #expect(element("compareEdit.apply", in: window) != nil)
        let proposed = ShortcutTarget(kind: "control", context: EditComparisonView.scope, name: "compareEdit.proposed", action: "Activate")
        let actions = InterfaceShortcuts().controls(in: window)
        #expect(actions.contains { $0.target == proposed })
        #expect(window.attachedSheet == nil && !window.isVisible)
        try captureQualityWindow(window, name: "waveform-compare-edit", appearance: .darkAqua)

        let apply = ShortcutTarget(kind: "control", context: EditComparisonView.scope, name: "compareEdit.apply", action: "Activate")
        let applyAction = try #require(actions.first { $0.target == apply })
        #expect(applyAction.perform())
        #expect(editor.clip.frameCount == 5_700)
        #expect(!editor.showsEditComparison)
    }

    @Test func startingTheMainTransportStopsAnEditAudition() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let source = try AudioClip(samples: [Array(repeating: 0.25, count: 4_000)], sampleRate: 8_000)
        let transport = SilentPlayback()
        let editor = EditorSession(clip: source, displayName: "Edit audition", speech: speech(defaults),
                                   defaults: defaults, audio: transport)
        defer { editor.close(); defaults.removePersistentDomain(forName: suite) }
        let preview = SilentPlayback()
        let audition = AuditionPlayback(preview)
        try EditAuditions.shared.start(source, with: audition, for: editor)
        #expect(preview.isRunning)
        #expect(editor.canPerform(.stop))

        editor.perform(.play)

        #expect(!preview.isRunning)
        #expect(transport.isRunning)
    }

    private func waveform(defaults: UserDefaults) throws -> EditorSession {
        let clip = try AudioClip(samples: [(0..<8_000).map { Float(sin(Double($0) * 0.025) * 0.65) }], sampleRate: 8_000)
        return EditorSession(clip: clip, displayName: "Selection controls", speech: speech(defaults), defaults: defaults)
    }

    private func speech(_ defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }

    private func element(_ id: String, in root: AnyObject) -> AnyObject? {
        var visited: [ObjectIdentifier: AnyObject] = [:]
        func find(_ item: AnyObject) -> AnyObject? {
            let key = ObjectIdentifier(item)
            guard visited[key] == nil else { return nil }
            visited[key] = item
            if AUditControlString(item, "AXIdentifier") == id { return item }
            for child in AUditControlChildren(item) {
                if let match = find(child as AnyObject) { return match }
            }
            return nil
        }
        return find(root)
    }
}
