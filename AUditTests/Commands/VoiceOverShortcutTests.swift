import SwiftUI
import Testing
@testable import AUdit

@MainActor struct VoiceOverShortcutTests {
    private func availableChords() throws -> [ShortcutChord] {
        let chords = ["d", "i", "o", "/", "7", "8", "9"].map { ShortcutChord($0, [.option, .control]) }
            .filter { !ShortcutStore.isReserved($0) }
        try #require(chords.count >= 3)
        return chords
    }

    @Test(arguments: [false, true])
    func assignmentConfirmationCancelsOrApprovesWithTheSuppressionCheckbox(suppress: Bool) throws {
        let suite = "VoiceOverDialog." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let chord = try availableChords()[0]
        // Present both responses through the same confirmation path. Toggling suppression must stay
        // independent of the choice to approve or cancel this assignment.
        let choices: [VoiceOverShortcutConfirmation.Choice] = [.cancel, .useAnyway]
        var checked = false
        let checkbox = Binding(get: { checked }, set: { checked = $0 })

        for choice in choices {
            do {
                try store.assign(chord, to: .markStart)
                Issue.record("Expected a VoiceOver confirmation before changing the preset")
                return
            } catch let warning as VoiceOverShortcutWarning {
                #expect(warning.chords == [chord])
            }
            #expect(!checkbox.wrappedValue)
            checkbox.wrappedValue = choice == .cancel || suppress
            #expect(store.warnAboutVoiceOverShortcuts && store.command(for: chord) == nil)
            try VoiceOverShortcutConfirmation.respond(choice, suppression: checkbox) { approval in
                try store.assign(chord, to: .markStart, voiceOverApproval: approval)
            }
            #expect(!checkbox.wrappedValue)
            let reopened = ShortcutStore(defaults: defaults)
            if choice == .cancel {
                #expect(reopened.warnAboutVoiceOverShortcuts && reopened.active == .factory)
                #expect(reopened.command(for: chord) == nil)
            } else {
                #expect(reopened.warnAboutVoiceOverShortcuts == !suppress)
                #expect(reopened.command(for: chord) == .markStart)
            }
        }
    }

    @Test func overridesAreLocalAndRequireExplicitDuplicateReassignment() throws {
        let suite = "VoiceOverShortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let chords = try availableChords()
        #expect(store.warnAboutVoiceOverShortcuts)
        #expect(throws: VoiceOverShortcutWarning.self) { try store.assign(chords[0], to: .markStart) }
        #expect(store.active == .factory)
        try store.assign(chords[0], to: .markStart, voiceOverApproval: .allowOnce)
        #expect(ShortcutStore(defaults: defaults).command(for: chords[0]) == .markStart)
        #expect(throws: VoiceOverShortcutWarning.self) { try store.assign(chords[1], to: .markFinish) }
        #expect(throws: ShortcutIssue.self) { try store.assign(chords[0], to: .markFinish, voiceOverApproval: .dontAskAgain) }
        #expect(store.warnAboutVoiceOverShortcuts)
        try store.assign(chords[0], to: .markFinish, replacingConflict: true, voiceOverApproval: .dontAskAgain)
        let reopened = ShortcutStore(defaults: defaults)
        #expect(!reopened.warnAboutVoiceOverShortcuts && reopened.command(for: chords[0]) == .markFinish)
        try reopened.assign(chords[1], to: .deleteSelection)
        #expect(throws: ShortcutIssue.self) { try reopened.assign(.init("q", .command), to: .play, voiceOverApproval: .allowOnce) }
        #expect(throws: ShortcutIssue.self) { try reopened.assign(.init("", [.control, .option]), to: .play) }
        reopened.warnAboutVoiceOverShortcuts = true
        #expect(throws: VoiceOverShortcutWarning.self) { try reopened.assign(chords[2], to: .play) }
        #expect(reopened.availableShortcuts(for: .markFinish).contains(chords[0]))
    }

    @Test func importRequiresLocalConsentBeforeApplyingAnyBindings() throws {
        let suite = "VoiceOverImport." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let chords = try availableChords()
        let layout = ShortcutPreset(name: "Speech", bindings: [
            EditorCommand.markStart.rawValue: [chords[0]], EditorCommand.markFinish.rawValue: [chords[1]], EditorCommand.deleteSelection.rawValue: [.init("d")]
        ])
        let imported = try store.imported(JSONEncoder().encode(layout))
        do {
            try store.applyImported(imported)
            Issue.record("Expected confirmation before applying the preset")
        } catch let warning as VoiceOverShortcutWarning {
            #expect(warning.chords == Set(chords.prefix(2)))
        }
        #expect(store.active == .factory)
        try store.applyImported(imported, voiceOverApproval: .allowOnce)
        #expect(store.activeName == "Speech" && store.command(for: chords[0]) == .markStart)
        #expect(store.command(for: ShortcutChord("d")) == .deleteSelection && store.warnAboutVoiceOverShortcuts)
        let roundTrip = try store.imported(store.exportData())
        #expect(roundTrip == imported)
        var invalid = imported
        invalid.bindings[EditorCommand.markStart.rawValue] = [ShortcutChord("q", .command)]
        #expect(throws: ShortcutIssue.self) { try store.applyImported(invalid, voiceOverApproval: .dontAskAgain) }
        #expect(store.active == imported && store.warnAboutVoiceOverShortcuts)
        try store.applyImported(roundTrip, voiceOverApproval: .dontAskAgain)
        #expect(!ShortcutStore(defaults: defaults).warnAboutVoiceOverShortcuts)
    }
}
