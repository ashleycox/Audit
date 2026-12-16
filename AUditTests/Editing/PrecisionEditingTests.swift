import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct PrecisionEditingTests {
    @Test func repairsAreChannelSpecificAndPreserveMarkers() async throws {
        var clip = try AudioClip(samples: [[0, 1, 0.5, 0], [1, 0, 1, 0]], sampleRate: 48_000)
        clip.cuePoints = [.init(frame: 1, name: "Click")]
        var patch = SamplePatch(source: clip)
        #expect(try await patch.nextJump(after: 0, channel: 0, threshold: 0.8) == 1)
        patch.interpolate(1..<2, channel: 0)
        patch.set(-0.125, at: 3, channel: 1)
        let output = try await patch.render()
        #expect(output.interleaved(0..<4) == [0, 1, 0.25, 0, 0.5, 1, 0, -0.125])
        #expect(output.cuePoints == clip.cuePoints)
        #expect(clip.interleaved(1..<2) == [1, 0])
        #expect(try await patch.nextJump(after: 0, channel: 0, threshold: 0.8) == nil)
    }

    @MainActor @Test func sampleWindow() throws {
        let data = (0..<128).map { i in Float(0.75 * sin(0.4 * Double(i) + 0.6 * sin(0.1 * Double(i)))) }
        let clip = try AudioClip(samples: [data], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: EditorSpeech(post: { _, _ in }))
        #expect(editor.canPerform(.sampleEditor))
        try inspectEditSheet(SampleEditor(editor: editor) {}, "sample-editor", 800, 470)
    }
}

@MainActor func inspectEditSheet<V: SwiftUI.View>(_ content: V, _ name: String, _ width: CGFloat, _ height: CGFloat) throws {
    let window = NSWindow(contentViewController: ShortcutSurface.hosting(content, sizing: []))
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.setContentSize(.init(width: width, height: height))
    try captureQualityWindow(window, name: name, appearance: .aqua)
    window.setContentSize(.init(width: width + 220, height: height + 150))
    try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
}

extension PrecisionEditingTests {
    @MainActor @Test func controlBindingsRespectTheFirstAndLastFrames() async throws {
        let clip = try AudioClip(samples: [[0.2, 0.3]], sampleRate: 48000)
        let editor = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: EditorSpeech(post: { _, _ in }))
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(SampleEditor(editor: editor) {}.shortcutScope("Sample Editor")))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let keyboard = InterfaceShortcuts()
        func action(_ title: String) throws -> InterfaceShortcuts.Action {
            let target = ShortcutTarget(kind: "control", context: "Sample Editor", name: title, action: "Activate")
            #expect(EditingSheetShortcuts.targets.contains(target))
            return try #require(keyboard.controls(in: panel).first { $0.target == target })
        }
        panel.setContentSize(.init(width: 800, height: 470))
        panel.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        #expect(try !action("Previous").enabled)
        #expect(try action("Next").perform())
        await Task.yield()
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(try action("Previous").enabled)
        #expect(try !action("Next").enabled)
        #expect(try !action("Apply").enabled)
    }
}
