import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct TransportAccessibilityTests {
    @Test func transportExposesNamedButtonsWithoutControlGroupPlaceholders() throws {
        let editor = EditorSession(clip: .empty, displayName: "Empty")
        let window = NSPanel(contentViewController: ShortcutSurface.hosting(TransportControls(session: editor)))
        window.isReleasedWhenClosed = false
        defer { window.close(); editor.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        // Track accessibility objects by identity while walking the hosting tree so a repeated reference
        // cannot inflate the list of named buttons.
        var visited: Set<ObjectIdentifier> = []
        func buttonNames(_ item: AnyObject) -> [String] {
            guard visited.insert(ObjectIdentifier(item)).inserted else { return [] }
            var result: [String] = []
            if AUditControlString(item, "AXRole") == "AXButton" {
                result.append(["AXDescription", "AXTitle"].map { AUditControlString(item, $0) }.first { !$0.isEmpty } ?? "")
            }
            for child in AUditControlChildren(item) { result += buttonNames(child as AnyObject) }
            return result
        }
        let content = try #require(window.contentView)
        let buttons = buttonNames(content)
        #expect(!buttons.contains(""))
        for command in [EditorCommand.rewind, .playPause, .stop, .fastForward] {
            #expect(buttons.contains(command.title), "Transport buttons: \(buttons)")
        }
        #expect(!window.isVisible)
    }

    @Test func importedPauseButtonAssignmentsFollowTheButtonThroughPlayback() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        for scope in ["Waveform", "Control"] {
            let play = ShortcutTarget(kind: "control", context: scope, name: "play.fill", action: "Activate")
            let pause = ShortcutTarget(kind: "control", context: scope, name: "pause.fill", action: "Activate")
            let preset = ShortcutPreset(name: "Transport", bindings: [play.id: [.init("a")], pause.id: [.init("b")]])
            try store.applyImported(preset)
            #expect(store.shortcuts(for: play) == [.init("a"), .init("b")])
            #expect(store.targets(for: .init("b")).filter { $0.routesInScope(scope) } == [play])
        }
    }

    @Test func importedProjectRecordAndFinishBindingsReachTheSameButton() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let record = ShortcutTarget(kind: "control", context: "Multitrack", name: "Record Armed Tracks", action: "Activate")
        let finish = ShortcutTarget(kind: "control", context: "Multitrack", name: "Finish Recording", action: "Activate")
        let preset = ShortcutPreset(name: "Project transport", bindings: [record.id: [.init("a")], finish.id: [.init("b")]])
        try store.applyImported(preset)
        #expect(store.shortcuts(for: record) == [.init("a"), .init("b")])
        #expect(store.targets(for: .init("b")).filter { $0.routesInScope("Multitrack") } == [record])
    }

}
