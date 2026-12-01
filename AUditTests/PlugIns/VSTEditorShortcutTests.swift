import Foundation
import Testing
@testable import AUdit

@MainActor struct VSTEditorShortcutTests {
    @Test func readingTheVendorDisplayInheritsTheSameAssignmentAsTheAudioUnitEditor() throws {
        let domain = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        // Choose an unused chord that macOS and the app accept. The test concerns assignment inheritance in
        // the worker, so it should not depend on a specific key being available.
        let key = try #require("abcdefghijklmnopqrstuvwxyz".compactMap { letter -> ShortcutChord? in
            let chord = ShortcutChord(String(letter), [.command, .option, .shift])
            return !ShortcutStore.isReserved(chord) && store.targets(for: chord).isEmpty ? chord : nil
        }.first)
        try store.assign(key, to: ShortcutTarget(.readPluginDisplay))
        let binding = VSTEditorShortcuts.bindings(for: [.init(name: "Read Plug-in Display", actions: ["Choose"])],
                                                   classID: "test-reading", store: store)
        #expect(binding.count == 1 && binding.first?.key == key.key)
    }

    @Test func scopedWorkerChordsFollowCurrentPresetAndProtectedKeys() throws {
        let suite = "AUdit.tests.vst.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let key = try #require("123456789abcdefghijklmnopqrstuvwxyz".compactMap { letter -> ShortcutChord? in
            let chord = ShortcutChord(String(letter), [.command, .option, .shift])
            return !ShortcutStore.isReserved(chord) && store.targets(for: chord).isEmpty ? chord : nil
        }.first)
        let target = ShortcutTarget(kind: "control", context: "VST3 fixture", name: "Gain [7]", action: "Increase")
        try store.assign(key, to: target)
        let controls = [VSTEditorShortcuts.Control(name: "Gain [7]", actions: ["Focus", "Increase", "Decrease"]),
                        .init(name: "Close Editor", actions: ["Choose"])]
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.contains { $0.name == "Gain [7]" && $0.action == "Increase" && $0.key == key.key && $0.modifiers == key.modifiers.rawValue })
        #expect(!VSTEditorShortcuts.bindings(for: controls, classID: "other", store: store).contains { $0.name == "Gain [7]" })
        #expect(InterfaceShortcuts.shared.known.contains(target))
        store.remove(key, from: target)
        #expect(!VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store).contains { $0.name == "Gain [7]" })
    }

    @Test func workerReceivesApprovedVoiceOverChordsAndPreservesTextShortcuts() throws {
        let suite = "AUdit.tests.vst.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let target = ShortcutTarget(kind: "control", context: "VST3 fixture", name: "Gain [7]", action: "Increase")
        let controls = [VSTEditorShortcuts.Control(name: "Gain [7]", actions: ["Increase"])]
        let voiceOver = try #require("qgxyji".map { ShortcutChord(String($0), [.control, .option]) }.first { !ShortcutStore.isReserved($0) })
        #expect(throws: VoiceOverShortcutWarning.self) { try store.assign(voiceOver, to: target) }
        #expect(VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store).isEmpty)
        try store.assign(voiceOver, to: target, voiceOverApproval: .allowOnce)
        try store.assign(ShortcutChord("d"), to: target)
        try store.assign(ShortcutChord("/"), to: target)
        #expect(throws: ShortcutIssue.self) {
            try store.assign(ShortcutChord("q", .command), to: target, voiceOverApproval: .allowOnce)
        }
        let bindings = VSTEditorShortcuts.bindings(for: controls, classID: "fixture", store: store)
        #expect(bindings.count == 3)
        #expect(bindings.contains { $0.key == voiceOver.key && $0.modifiers == voiceOver.modifiers.rawValue && $0.availableDuringTextEntry })
        #expect(bindings.contains { $0.key == "d" && !$0.availableDuringTextEntry && !$0.isUnmodifiedSymbol })
        #expect(bindings.contains { $0.key == "/" && !$0.availableDuringTextEntry && $0.isUnmodifiedSymbol })
    }
}
