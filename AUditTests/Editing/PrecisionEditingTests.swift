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
        try inspectEditSheet(SampleEditor(editor: editor) {}, "sample-editor", 860, 500)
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
        panel.setContentSize(.init(width: 860, height: 500))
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

extension PrecisionEditingTests {
    @Test func pendingValueFollowsItsFrameThroughNavigationAndDirectApply() async throws {
        let source = try AudioClip(samples: [[0, 0, 0], [1, 1, 1]], sampleRate: 48_000)
        var repair = SampleRepair(source: source, frame: 0, channel: 0)
        repair.input = "0.25"
        let moved = repair.move(frame: 1, channel: 1)
        #expect(moved)
        repair.input = "-0.125"
        let firstCommit = repair.commit()
        #expect(firstCommit)
        let repeatedCommit = repair.commit()
        #expect(repeatedCommit)
        #expect(repair.changedFrames == 2)
        #expect(try await repair.patch.render().interleaved(0..<3) == [0.25, 1, 0, -0.125, 0, 1])
        #expect(try await repair.patch.render(difference: true).interleaved(0..<3) == [0.25, 0, 0, -1.125, 0, 0])
        repair.undo()
        #expect(repair.changedFrames == 1 && repair.value == 1)
        repair.undo(redo: true)
        #expect(repair.value == -0.125)
    }

    @Test(arguments: ["", " ", "nan", "-inf", "1e1000", "1.2.3"])
    func invalidSampleBlocksMovementAndProcessing(_ text: String) throws {
        let source = try AudioClip(samples: [[0, 0], [0, 0]], sampleRate: 44_100)
        var repair = SampleRepair(source: source, frame: 0, channel: 0)
        repair.input = text
        let refusedMovement = !repair.move(frame: 1, channel: 1)
        #expect(refusedMovement)
        let refusedCommit = !repair.commit()
        #expect(refusedCommit)
        #expect(repair.frame == 0 && repair.channel == 0)
        #expect(repair.input == text && repair.error != nil)
        #expect(repair.patch.edits.isEmpty)
    }

    @Test func oneStrokeIsOneUndoStepAcrossChannels() async throws {
        let clip = try AudioClip(samples: [[0, 0, 0, 0], [1, 1, 1, 1]], sampleRate: 48_000)
        var repair = SampleRepair(source: clip, frame: 0, channel: 0)
        repair.draw(to: 2, value: 1, from: (0, 0))
        repair.draw(to: 1, value: 0.25, from: (2, 1))
        repair.endStroke(at: 1)
        repair.draw(to: 3, value: -0.75, from: (1, 0.25))
        repair.endStroke(at: 3)
        repair.move(channel: 1)
        repair.undo()
        #expect(repair.channel == 1 && repair.value == 1)
        #expect(try await repair.patch.render().interleaved(0..<4) == [0, 1, 0.25, 1, 1, 1, 0, 1])
        repair.undo()
        #expect(!repair.hasChanges)
        repair.undo(redo: true)
        repair.revert()
        #expect(!repair.hasChanges)
        repair.undo()
        #expect(repair.changedFrames == 2)
    }

    @Test func backwardsSearchChecksBothSidesOfAPageBoundary() async throws {
        var data = [Float](repeating: 0, count: 16_386)
        data[8192] = 1
        let clip = try AudioClip(samples: [data], sampleRate: 48_000)
        var patch = SamplePatch(source: clip)
        #expect(try await patch.previousJump(before: 16_385, channel: 0, threshold: 1) == 8193)
        #expect(try await patch.previousJump(before: 8193, channel: 0, threshold: 1) == 8192)
        patch.set(0.5, at: 8192, channel: 0)
        #expect(try await patch.previousJump(before: 16_385, channel: 0, threshold: 1) == nil)
    }

    @MainActor @Test func repairOptionsAreCopiedOnOpening() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let options = SampleRepairDefaults(defaults)
        defaults.set(20000, forKey: "sample.length")
        defaults.set(-1.5, forKey: "sample.jump")
        defaults.set(129, forKey: "sample.span")
        defaults.set(1.0, forKey: "sample.context")
        let edited = SampleRepairDefaults(defaults)
        #expect(options.length == 1 && options.context == 0.25 && options.span == 33)
        #expect(edited.length == 8192 && edited.threshold == 0.4 && edited.span == 129 && edited.context == 1)
        defaults.removePersistentDomain(forName: suite)
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 820, height: 590))
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == "sample.length" })
        controller.navigation.show(.editing, setting: entry)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "settings-sample", appearance: .aqua)
    }
}
