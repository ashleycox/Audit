import SwiftUI

struct BatchSplitPresetSheet: View {
    nonisolated static let scope = "Batch Split Presets"

    private enum Change {
        case rename(BatchSplitPreset)
        case update(BatchSplitPreset, BatchSplitPreset.Options)
        case delete(BatchSplitPreset)
    }

    private enum Field { case presets, saveName, rename }

    let options: BatchSplitPreset.Options?
    let defaults: UserDefaults
    let apply: (BatchSplitPreset.Options) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var libraryData: Data?
    @State private var selectedID: UUID?
    @State private var name = ""
    @State private var newName = ""
    @State private var message: String?
    @State private var change: Change?
    @FocusState private var focus: Field?

    init(options: BatchSplitPreset.Options?, defaults: UserDefaults, apply: @escaping (BatchSplitPreset.Options) -> Void) {
        self.options = options
        self.defaults = defaults
        self.apply = apply
        _libraryData = AppStorage(BatchSplitPreset.storageKey, store: defaults)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch change {
            case .rename(let preset):
                renameForm(for: preset)
            // Keep the options captured when the confirmation opened, so confirming updates the
            // chosen preset with exactly that draft.
            case .update(let preset, let options):
                confirmation("Update this preset?", detail: "“\(preset.name)” will use the current split settings and output names.",
                             button: "Update Preset", id: "batchSplit.presetConfirmUpdate") {
                    storeChange {
                        let updated = try BatchSplitPreset.update(preset, options: options, defaults: defaults)
                        return "Updated “\(updated.name)”."
                    }
                }
            case .delete(let preset):
                confirmation("Delete this preset?", detail: "“\(preset.name)” will be removed from saved presets.",
                             button: "Delete Preset", id: "batchSplit.presetConfirmDelete", role: .destructive) {
                    delete(preset)
                }
            case nil:
                library
            }
        }
        .padding(20)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .shortcutScope(Self.scope)
        .onChange(of: name) { _, editedName in
            if !editedName.isEmpty { message = nil }
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
            presetList.focused($focus, equals: .presets)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button("Load Preset", action: loadSelected)
                        .disabled(selectedPreset == nil)
                        .accessibilityIdentifier("batchSplit.presetLoad")
                    Button("Update Preset…", action: beginUpdate)
                        .disabled(!canUpdate)
                        .accessibilityIdentifier("batchSplit.presetUpdate")
                }
                HStack(spacing: 8) {
                    Button("Rename Preset…", action: beginRename)
                        .disabled(selectedPreset == nil)
                        .accessibilityIdentifier("batchSplit.presetRename")
                    Button("Delete Preset…", role: .destructive, action: beginDelete)
                        .disabled(selectedPreset == nil)
                        .accessibilityIdentifier("batchSplit.presetDelete")
                }
            }
            Divider()
            HStack(spacing: 8) {
                nameField("Preset name", id: "batchSplit.presetName", text: $name, focusField: .saveName)
                Button("Save Preset", action: save)
                    .disabled(!canSave)
                    .accessibilityIdentifier("batchSplit.presetSave")
            }
            if let status {
                Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.presetClose")
            }
        }
    }

    private var presetList: some View {
        List(presets ?? [], selection: $selectedID) { preset in
            Text(preset.name).tag(preset.id)
        }
        .frame(height: 120)
        .overlay {
            if presets?.isEmpty == true {
                Text("No saved presets").foregroundStyle(.secondary).allowsHitTesting(false)
            }
        }
        .accessibilityLabel("Saved presets")
        .accessibilityIdentifier("batchSplit.presetList")
        .background {
            BatchSplitControlAccess(id: "batchSplit.presetList", label: "Saved presets", control: .list)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func nameField(_ title: String, id: String, text: Binding<String>, focusField: Field) -> some View {
        Group {
            Text(title).accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(""))
                .focused($focus, equals: focusField)
                .accessibilityIdentifier(id)
                .background {
                    BatchSplitControlAccess(id: id, label: title, control: .textField)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        }
    }

    private func renameForm(for preset: BatchSplitPreset) -> some View {
        let problem: String? = if let presets {
            BatchSplitPreset.nameError(newName, in: presets, excluding: preset.id)
        } else {
            "The saved batch split presets could not be read."
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Rename Preset").font(.headline).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                nameField("New preset name", id: "batchSplit.presetRenameName", text: $newName, focusField: .rename)
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: dismissChange)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.presetCancelRename")
                Button("Rename Preset") {
                    storeChange {
                        let renamed = try BatchSplitPreset.rename(preset, to: newName, defaults: defaults)
                        return "Renamed to “\(renamed.name)”."
                    }
                }
                .disabled(problem != nil || newName.trimmingCharacters(in: .whitespacesAndNewlines) == preset.name)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("batchSplit.presetConfirmRename")
            }
        }
        .onAppear { focus = .rename }
    }

    private func confirmation(_ title: String, detail: String, button: String, id: String, role: ButtonRole? = nil,
                              confirm: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Keep Preset", role: .cancel, action: dismissChange)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.presetKeep")
                Button(button, role: role, action: confirm).accessibilityIdentifier(id)
            }
        }
    }

    private var presets: [BatchSplitPreset]? { try? BatchSplitPreset.decode(libraryData) }
    private var selectedPreset: BatchSplitPreset? { presets?.first(where: { $0.id == selectedID }) }

    private var canUpdate: Bool {
        guard let preset = selectedPreset, let options, options.isValid else { return false }
        return preset.options.normalized != options.normalized
    }

    private var canSave: Bool {
        guard options?.isValid == true, let presets else { return false }
        return BatchSplitPreset.nameError(name, in: presets) == nil
    }

    private var status: String? {
        if let message { return message }
        guard let presets else { return "The saved batch split presets could not be read." }
        if options?.isValid != true { return "Enter valid split and output naming options before saving a preset." }
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return BatchSplitPreset.nameError(name, in: presets)
        }
        return nil
    }

    private func loadSelected() {
        guard let preset = selectedPreset else { return }
        apply(preset.options)
        dismiss()
    }

    private func beginRename() {
        guard let preset = selectedPreset else { return }
        newName = preset.name
        change = .rename(preset)
    }

    private func beginUpdate() {
        guard canUpdate, let preset = selectedPreset, let options else { return }
        change = .update(preset, options)
    }

    private func beginDelete() {
        guard let preset = selectedPreset else { return }
        change = .delete(preset)
    }

    private func dismissChange() {
        change = nil
        focus = .presets
    }

    private func storeChange(_ store: () throws -> String) {
        do { message = try store() }
        catch { message = error.localizedDescription }
        dismissChange()
    }

    private func save() {
        guard let options else { return }
        do {
            let preset = try BatchSplitPreset.save(name: name, options: options, defaults: defaults)
            selectedID = preset.id
            name = ""
            message = "Saved “\(preset.name)”."
        } catch {
            message = error.localizedDescription
        }
    }

    private func delete(_ preset: BatchSplitPreset) {
        storeChange {
            try BatchSplitPreset.delete(preset, defaults: defaults)
            selectedID = nil
            return "Deleted “\(preset.name)”."
        }
    }
}
