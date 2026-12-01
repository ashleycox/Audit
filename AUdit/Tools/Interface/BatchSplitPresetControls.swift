import SwiftUI

struct BatchSplitPresetControls: View {
    let options: BatchSplitPreset.Options?
    let isBusy: Bool
    var defaults = UserDefaults.standard
    let apply: (BatchSplitPreset.Options) -> Void
    @State private var showingPresets = false

    var body: some View {
        Button("Presets…") { showingPresets = true }
            .accessibilityIdentifier("batchSplit.presets")
            .disabled(isBusy)
            .sheet(isPresented: $showingPresets) {
                BatchSplitPresetSheet(options: options, defaults: defaults, apply: apply)
            }
    }

    // The general settings catalogue also reads these IDs. Keep them independent of any live preset
    // sheet or preference store.
    nonisolated static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("presetList", "Saved presets", "Focus"),
        ("presetLoad", "Load Preset", "Activate"),
        ("presetRename", "Rename Preset…", "Activate"),
        ("presetRenameName", "New preset name", "Focus"),
        ("presetCancelRename", "Cancel", "Activate"),
        ("presetConfirmRename", "Rename Preset", "Activate"),
        ("presetUpdate", "Update Preset…", "Activate"),
        ("presetConfirmUpdate", "Update Preset", "Activate"),
        ("presetDelete", "Delete Preset…", "Activate"),
        ("presetName", "Preset name", "Focus"),
        ("presetSave", "Save Preset", "Activate"),
        ("presetClose", "Close", "Activate"),
        ("presetKeep", "Keep Preset", "Activate"),
        ("presetConfirmDelete", "Delete Preset", "Activate")
    ].map {
        ShortcutTarget(kind: "control", context: BatchSplitPresetSheet.scope, name: "batchSplit." + $0.0, action: $0.2, label: $0.1)
    }).union([
        ShortcutTarget(kind: "control", context: BatchSplitShortcuts.scope, name: "batchSplit.presets", action: "Activate", label: "Presets…")
    ])
}
