import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct BatchSplitPresetTests {
    @Test func presetsRoundTripSplitAndNamingOptions() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        // Use whitespace around both naming fields so the count-preset round trip also checks the normalized
        // values used in generated filenames.
        let naming = BatchSplit.Naming(folderSuffix: " Interviews ", piecePrefix: " Segment ")
        let count = BatchSplitPreset.Options(criterion: .pieceCount(30), silence: .init(searchSeconds: 1.25), naming: naming)
        let duration = BatchSplitPreset.Options(criterion: .duration(seconds: 35.5), silence: nil, naming: .init())
        let cue = BatchSplitPreset.Options(criterion: .cues, silence: nil, naming: .init(folderSuffix: "Chapters", piecePrefix: "Chapter"))
        let saved = try [
            BatchSplitPreset.save(name: "Count", options: count, defaults: defaults),
            BatchSplitPreset.save(name: "Duration", options: duration, defaults: defaults),
            BatchSplitPreset.save(name: "Cues", options: cue, defaults: defaults)
        ]
        let stored = try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey))
        #expect(Set(stored.map(\.id)) == Set(saved.map(\.id)))
        #expect(stored.first(where: { $0.name == "Count" })?.options ==
                .init(criterion: .pieceCount(30), silence: .init(searchSeconds: 1.25), naming: naming.normalized))
        #expect(stored.first(where: { $0.name == "Duration" })?.options == duration)
        #expect(stored.first(where: { $0.name == "Cues" })?.options == cue)
    }

    @Test func duplicateNamesKeepTheOriginalPresetIntact() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let preset = try BatchSplitPreset.save(name: " Cues ", options: validOptions, defaults: defaults)
        #expect(throws: ToolFailure.self) {
            try BatchSplitPreset.save(name: "cúes", options: .init(criterion: .cues, silence: nil, naming: .init()), defaults: defaults)
        }
        #expect(try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey)) == [preset])
    }

    @Test func anUnreadableLibraryStaysIntactWhenSaving() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let damaged = Data([0, 1, 2])
        defaults.set(damaged, forKey: BatchSplitPreset.storageKey)
        #expect(throws: ToolFailure.self) {
            try BatchSplitPreset.save(name: "Any preset", options: validOptions, defaults: defaults)
        }
        #expect(defaults.data(forKey: BatchSplitPreset.storageKey) == damaged)
    }

    @Test func deletingOnePresetKeepsTheOthers() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let first = try BatchSplitPreset.save(name: "First", options: validOptions, defaults: defaults)
        let second = try BatchSplitPreset.save(name: "Second", options: validOptions, defaults: defaults)
        try BatchSplitPreset.delete(first, defaults: defaults)
        #expect(try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey)) == [second])
    }

    @Test func aRenameCannotDuplicateAnotherPresetName() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let first = try BatchSplitPreset.save(name: "First", options: validOptions, defaults: defaults)
        let second = try BatchSplitPreset.save(name: "Second", options: validOptions, defaults: defaults)
        #expect(throws: ToolFailure.self) {
            try BatchSplitPreset.rename(second, to: " fírst ", defaults: defaults)
        }
        #expect(try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey)) == [first, second])
    }

    @Test func aStaleSnapshotCannotOverwriteAnotherWindowsEdit() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let original = try BatchSplitPreset.save(name: "Original", options: validOptions, defaults: defaults)
        // Simulate another window saving a rename while the original snapshot is still open. The older editor
        // must reject its update and retain the newly published preset.
        let latest = try BatchSplitPreset.rename(original, to: "Renamed", defaults: defaults)
        #expect(throws: ToolFailure.self) {
            try BatchSplitPreset.update(original, options: durationOptions, defaults: defaults)
        }
        #expect(try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey)) == [latest])
    }

    @Test(arguments: ["   ", "../Escape", "A:B", "Line\nBreak", ".Private", String(repeating: "é", count: 51)])
    func invalidPiecePrefixesCannotBeUsed(_ name: String) {
        #expect(!BatchSplit.Naming(piecePrefix: name).isValid)
    }

    @Test func presetControlsAreAvailableToShortcutsInAnOffscreenSheet() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let savedOptions = BatchSplitPreset.Options(criterion: .duration(seconds: 90), silence: .init(searchSeconds: 3),
                                                    naming: .init(folderSuffix: "Interview", piecePrefix: "Excerpt"))
        _ = try BatchSplitPreset.save(name: "Interview excerpts", options: savedOptions, defaults: defaults)
        var applied: BatchSplitPreset.Options?
        let window = host(defaults: defaults) { applied = $0 }
        defer { window.close() }
        for (name, verb) in [("presetList", "Focus"), ("presetName", "Focus"), ("presetLoad", "Activate"),
                             ("presetRename", "Activate"), ("presetUpdate", "Activate"), ("presetDelete", "Activate"),
                             ("presetSave", "Activate"), ("presetClose", "Activate")] {
            let action = try action(name, verb: verb, in: window)
            if ["presetLoad", "presetRename", "presetUpdate", "presetDelete", "presetSave"].contains(name) {
                #expect(!action.perform())
            }
        }
        try captureQualityWindow(window, name: "batch-split-presets-light", appearance: .aqua)
        try captureQualityWindow(window, name: "batch-split-presets-dark", appearance: .darkAqua)
        try selectFirstPreset(in: window)
        try captureQualityWindow(window, name: "batch-split-presets-selected-light", appearance: .aqua)
        try captureQualityWindow(window, name: "batch-split-presets-selected-dark", appearance: .darkAqua)
        try #require(action("presetLoad", verb: "Activate", in: window).perform())
        #expect(applied == savedOptions)
        #expect(!window.isVisible)
    }

    @Test func renamePresetKeepsItsIdentityAndSavedOptions() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let original = try BatchSplitPreset.save(name: "Interview excerpts", options: durationOptions, defaults: defaults)
        var applied: BatchSplitPreset.Options?
        let window = host(defaults: defaults) { applied = $0 }
        defer { window.close() }
        try selectFirstPreset(in: window)
        try #require(action("presetRename", verb: "Activate", in: window).perform())
        try #require(action("presetRenameName", verb: "Focus", in: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.string == original.name)
        #expect(try !action("presetConfirmRename", verb: "Activate", in: window).perform())
        _ = try action("presetCancelRename", verb: "Activate", in: window)
        editor.insertText("  Excerpts from interviews  ", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        window.setContentSize(.init(width: 480, height: 146))
        try captureQualityWindow(window, name: "batch-split-preset-rename-light", appearance: .aqua)
        try captureQualityWindow(window, name: "batch-split-preset-rename-dark", appearance: .darkAqua)
        try #require(action("presetConfirmRename", verb: "Activate", in: window).perform())
        let renamed = try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey))
        #expect(renamed == [.init(id: original.id, name: "Excerpts from interviews", options: original.options)])
        #expect(applied == nil)
        #expect(!window.isVisible)
    }

    @Test func updatePresetKeepsItsIdentityAndName() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let original = try BatchSplitPreset.save(name: "Interview excerpts", options: durationOptions, defaults: defaults)
        var applied: BatchSplitPreset.Options?
        let window = host(defaults: defaults) { applied = $0 }
        defer { window.close() }
        try selectFirstPreset(in: window)
        try #require(action("presetUpdate", verb: "Activate", in: window).perform())
        #expect(try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey)) == [original])
        _ = try action("presetKeep", verb: "Activate", in: window)
        window.setContentSize(.init(width: 480, height: 146))
        try captureQualityWindow(window, name: "batch-split-preset-update-light", appearance: .aqua)
        try captureQualityWindow(window, name: "batch-split-preset-update-dark", appearance: .darkAqua)
        try #require(action("presetConfirmUpdate", verb: "Activate", in: window).perform())
        let updated = try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey))
        #expect(updated == [.init(id: original.id, name: original.name, options: validOptions)])
        #expect(applied == nil)
        #expect(!window.isVisible)
    }

    @Test func savePresetActionStoresTheCurrentOptions() throws {
        let defaults = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let window = host(defaults: defaults) { _ in }
        defer { window.close() }
        try #require(action("presetName", verb: "Focus", in: window).perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("Interview excerpts", replacementRange: editor.selectedRange())
        try #require(action("presetSave", verb: "Activate", in: window).perform())
        let saved = try BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey))
        #expect(saved.map(\.name) == ["Interview excerpts"])
        #expect(saved.map(\.options) == [validOptions])
        #expect(!window.isVisible)
    }

    private func host(defaults: UserDefaults, apply: @escaping (BatchSplitPreset.Options) -> Void) -> NSWindow {
        let sheet = BatchSplitPresetSheet(options: validOptions, defaults: defaults, apply: apply)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(sheet.background(Color(nsColor: .windowBackgroundColor))))
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 480, height: 322))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func selectFirstPreset(in window: NSWindow) throws {
        try #require(action("presetList", verb: "Focus", in: window).perform())
        let table = try #require(window.firstResponder as? NSTableView)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }

    private func action(_ name: String, verb: String, in window: NSWindow) throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: BatchSplitPresetSheet.scope, name: "batchSplit." + name, action: verb)
        #expect(BatchSplitPresetControls.shortcutTargets.contains(target))
        let actions = InterfaceShortcuts().controls(in: window)
        return try #require(actions.first { $0.target == target }, "Available controls: \(actions.map(\.target))")
    }

    private let domain = "AUditTests.BatchSplitPresets." + UUID().uuidString

    private func isolatedDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: domain))
    }

    private var validOptions: BatchSplitPreset.Options {
        .init(criterion: .pieceCount(30), silence: nil, naming: .init())
    }

    private var durationOptions: BatchSplitPreset.Options {
        .init(criterion: .duration(seconds: 45), silence: .init(searchSeconds: 2),
              naming: .init(folderSuffix: "Chapters", piecePrefix: "Chapter"))
    }
}
