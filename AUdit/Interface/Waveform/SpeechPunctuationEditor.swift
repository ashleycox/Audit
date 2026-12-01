import SwiftUI

struct SpeechPunctuationEditor: View {
    @Binding var list: SpeechGeneratorOptions.PunctuationList
    let defaults: UserDefaults
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var libraryData: Data
    @State private var editingPreset: SpeechPunctuationPreset?
    @State private var customRules: [SpeechPunctuationRule]?
    @State private var presetName: String
    @State private var selectedEntry: String?
    @State private var entryDraft: EntryDraft?
    @State private var deletion: SpeechPunctuationPreset?
    @State private var message = ""

    init(list: Binding<SpeechGeneratorOptions.PunctuationList>, defaults: UserDefaults) {
        _list = list
        self.defaults = defaults
        _libraryData = AppStorage(wrappedValue: Data(), SpeechPunctuationPreset.storageKey, store: defaults)
        let preset = SpeechPunctuationPreset.load(defaults: defaults).first { $0.id == list.wrappedValue.presetID }
        _editingPreset = State(initialValue: preset)
        _presetName = State(initialValue: preset?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Punctuation Lists").font(.headline).accessibilityAddTraits(.isHeader)
            SpeechPunctuationPicker(selection: Binding(get: { editingPreset?.id }, set: selectPreset), presets: presets)
            entryTable
            HStack {
                Button("Add Entry…") { entryDraft = EntryDraft(original: nil) }
                    .accessibilityIdentifier("speechList.add")
                Button("Edit Entry…") {
                    if let entry = selectedRule { entryDraft = EntryDraft(original: entry) }
                }
                .accessibilityIdentifier("speechList.edit").disabled(selectedRule == nil)
                Button("Remove Entry", action: removeEntry)
                    .accessibilityIdentifier("speechList.remove").disabled(selectedRule == nil)
            }
            Divider()
            LabeledContent("Preset name") {
                TextField("Preset name", text: $presetName).labelsHidden()
                    .accessibilityIdentifier("speechList.name")
            }
            ViewThatFits(in: .horizontal) {
                HStack { presetActions }
                VStack(alignment: .leading) { presetActions }
            }
            if !message.isEmpty {
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("speechList.done").keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 444)
        .fixedSize(horizontal: false, vertical: true)
        .shortcutScope("Punctuation Lists")
        .sheet(item: $entryDraft) { draft in
            SpeechPunctuationEntryEditor(original: draft.original,
                                         existing: Set(list.rules.map(\.punctuation))) { rule in
                if let old = draft.original {
                    guard let index = list.rules.firstIndex(of: old) else {
                        message = "This entry changed in another window. Choose it again before editing."
                        return
                    }
                    list.rules[index] = rule
                } else if !list.rules.contains(where: { $0.id == rule.id }) {
                    list.rules.append(rule)
                }
                list.presetID = nil
                selectedEntry = rule.id
                message = ""
            }
        }
        .alert("Delete this punctuation preset?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { preset in
            Button("Delete", role: .destructive) { delete(preset) }
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            Text("“\(preset.name)” will be removed from saved presets. Its entries will stay in the current list.")
        }
        // Other views can update the same saved preset library. Reconcile the preset being
        // edited by identity and handle a changed or removed entry.
        .onChange(of: libraryData) { _, data in
            guard let previous = editingPreset else { return }
            let latest = SpeechPunctuationPreset.decode(data).first { $0.id == previous.id }
            guard latest != previous else { return }
            guard let latest else {
                editingPreset = nil
                list.presetID = nil
                message = "This preset was deleted in another window. Its entries are now a custom list."
                return
            }
            if list.presetID != nil && presetName == previous.name && entryDraft == nil {
                use(latest)
            } else {
                message = "This preset changed in another window. Save a new preset to keep your edits."
            }
        }
    }

    private var entryTable: some View {
        Table(list.rules, selection: $selectedEntry) {
            TableColumn("Punctuation") { (rule: SpeechPunctuationRule) in
                Text(rule.punctuation).accessibilityLabel(rule.accessiblePunctuation)
            }
            TableColumn("Speak as", value: \.speakAs)
        }
        .accessibilityLabel("Punctuation entries")
        .accessibilityIdentifier("speechList.entries")
        .frame(height: 132)
    }

    @ViewBuilder private var presetActions: some View {
        Button("Save New Preset") { save(replacing: nil) }
            .accessibilityIdentifier("speechList.createPreset").disabled(!validName(excluding: nil))
        Button("Update Preset") { if let editingPreset { save(replacing: editingPreset) } }
            .accessibilityIdentifier("speechList.updatePreset")
            .disabled(editingPreset == nil || !validName(excluding: editingPreset?.id) ||
                      (presetName == editingPreset?.name && list.rules == editingPreset?.rules))
        Button("Delete Preset…") { deletion = editingPreset }
            .accessibilityIdentifier("speechList.deletePreset").disabled(editingPreset == nil)
    }

    private var presets: [SpeechPunctuationPreset] { SpeechPunctuationPreset.decode(libraryData) }
    private var selectedRule: SpeechPunctuationRule? { list.rules.first { $0.id == selectedEntry } }

    private func validName(excluding id: UUID?) -> Bool {
        SpeechPunctuationPreset.nameError(presetName, in: presets, excluding: id) == nil
    }

    private func selectPreset(_ id: UUID?) {
        message = ""
        selectedEntry = nil
        if list.presetID == nil { customRules = list.rules }
        if let preset = presets.first(where: { $0.id == id }) {
            use(preset)
        } else {
            list = .init(rules: customRules ?? list.rules)
            editingPreset = nil
            presetName = ""
        }
    }

    private func use(_ preset: SpeechPunctuationPreset) {
        editingPreset = preset
        presetName = preset.name
        list = .init(rules: preset.rules, presetID: preset.id)
    }

    private func removeEntry() {
        guard let index = list.rules.firstIndex(where: { $0.id == selectedEntry }) else { return }
        list.rules.remove(at: index)
        list.presetID = nil
        selectedEntry = list.rules.isEmpty ? nil : list.rules[min(index, list.rules.count - 1)].id
        message = ""
    }

    // Pass the original preset when saving an edit so its identity can survive a rename.
    private func save(replacing previous: SpeechPunctuationPreset?) {
        do {
            let saved = try SpeechPunctuationPreset.save(name: presetName, rules: list.rules, replacing: previous, defaults: defaults)
            use(saved)
            message = "Saved “\(saved.name)”."
        } catch { message = error.localizedDescription }
    }

    private func delete(_ preset: SpeechPunctuationPreset) {
        do {
            try SpeechPunctuationPreset.delete(preset, defaults: defaults)
            list.presetID = nil
            editingPreset = nil
            presetName = ""
            message = "Deleted “\(preset.name)”."
        } catch { message = error.localizedDescription }
    }

    private struct EntryDraft: Identifiable {
        let id = UUID()
        var original: SpeechPunctuationRule?
    }
}

struct SpeechPunctuationEntryEditor: View {
    let original: SpeechPunctuationRule?
    let existing: Set<String>
    let apply: (SpeechPunctuationRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusesPunctuation: Bool
    @State private var punctuation: String
    @State private var speakAs: String

    init(original: SpeechPunctuationRule?, existing: Set<String>, apply: @escaping (SpeechPunctuationRule) -> Void) {
        self.original = original
        self.existing = existing
        self.apply = apply
        _punctuation = State(initialValue: original?.punctuation ?? "")
        _speakAs = State(initialValue: original?.speakAs ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(original == nil ? "Add Punctuation Entry" : "Edit Punctuation Entry")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Form {
                TextField("Punctuation", text: $punctuation)
                    .accessibilityLabel("Punctuation").accessibilityIdentifier("speechEntry.punctuation").focused($focusesPunctuation)
                TextField("Speak as", text: $speakAs)
                    .accessibilityLabel("Speak as").accessibilityIdentifier("speechEntry.speakAs")
            }
            if let validation {
                Text(validation).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add" : "Save") {
                    guard validation == nil else { return }
                    apply(rule)
                    dismiss()
                }
                .accessibilityIdentifier("speechEntry.apply").keyboardShortcut(.defaultAction).disabled(validation != nil)
            }
        }
        .padding(20).frame(width: 360).fixedSize(horizontal: false, vertical: true)
        .shortcutScope("Punctuation Entry")
        .onAppear { focusesPunctuation = true }
    }

    private var rule: SpeechPunctuationRule {
        .init(punctuation: punctuation, speakAs: speakAs.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private var validation: String? {
        if let error = rule.validationError { return error }
        if punctuation != original?.punctuation && existing.contains(punctuation) { return "This punctuation already has an entry." }
        return nil
    }
}
