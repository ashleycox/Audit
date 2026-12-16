import SwiftUI

struct AnalysisRecipeSettings: View {
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage(SavedAnalysisRecipe.key) private var data = Data()
    @AppStorage(SavedAnalysisRecipe.selectedKey) private var selected = ""
    @AppStorage("analysis.stage") private var stage = AnalysisRecipe.Stage.rendered
    @AppStorage("analysis.channels") private var channels = AnalysisRecipe.Channels.selected
    @AppStorage("analysis.order") private var order = AnalysisRecipe.Order.time
    @AppStorage("analysis.target") private var target = -23.0
    @AppStorage("analysis.tolerance") private var tolerance = 1.0
    @State private var name = ""
    @State private var confirmation: Change?
    @State private var status = ""
    @FocusState private var recipeFocused: Bool

    private enum Change: String, Identifiable {
        case update = "Update Recipe", remove = "Delete Recipe"
        var id: Self { self }
    }

    private var defaults: UserDefaults { navigation?.defaults ?? .standard }
    private var recipes: [SavedAnalysisRecipe] { SavedAnalysisRecipe.decode(data) }
    private var active: SavedAnalysisRecipe? { recipes.first { $0.name == selected } }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var unique: Bool { !title.isEmpty && !recipes.contains { $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame } }

    var body: some View {
        Section("Analysis recipes") {
            Picker("Recipe", selection: Binding(get: { active?.name ?? "" }, set: choose)) {
                Text("Current settings").tag("")
                ForEach(recipes) { Text($0.name).tag($0.name) }
            }.focused($recipeFocused).settingIdentifier(SavedAnalysisRecipe.selectedKey)
            HStack {
                TextField("Recipe name", text: $name).accessibilityIdentifier("analysisRecipe.name")
                Button("Save New") { save() }.disabled(!unique).accessibilityIdentifier("analysisRecipe.save")
            }
            if active != nil {
                HStack {
                    Button("Reload") { choose(selected) }.accessibilityIdentifier("analysisRecipe.reload")
                    Button("Update…") { confirmation = .update }.accessibilityIdentifier("analysisRecipe.update")
                    Button("Rename") { save(rename: true) }.disabled(!unique).accessibilityIdentifier("analysisRecipe.rename")
                    Button("Delete…") { confirmation = .remove }.accessibilityIdentifier("analysisRecipe.remove")
                }
            }
            if navigation?.project != nil, !data.isEmpty {
                LabeledContent("Saved analysis recipes", value: recipes.count.formatted())
                    .projectSetting(SavedAnalysisRecipe.key)
            }
            Text("Choose a recipe to load its settings, or save your current settings under a new name.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).font(.callout) }
            Picker("Processing stage", selection: $stage) {
                ForEach(AnalysisRecipe.Stage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier("analysis.stage")
            Picker("Channels for new runs", selection: $channels) {
                ForEach(AnalysisRecipe.Channels.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier("analysis.channels")
            Picker("Finding order", selection: $order) {
                ForEach(AnalysisRecipe.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier("analysis.order")
            number("Loudness target (LUFS)", "analysis.target", $target, -60...0)
            number("Tolerance (LU)", "analysis.tolerance", $tolerance, 0...20)
        }.confirmationDialog((confirmation?.rawValue ?? "Change Recipe") + " “" + selected + "”?",
                             isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                             titleVisibility: .visible, presenting: confirmation) { change in
            Button(change.rawValue, role: .destructive) { confirm(change) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change == .update ? "Replace the saved values with the current settings?" : "Current settings and completed measurements will stay in place.")
        }
        SettingsSection(.recipeChecks) {
            ForEach(AnalysisRecipe.checks, id: \.self) { check in
                AnalysisCheckSetting(check: check)
            }
            Text("Speech and sound recognition run during Prepare Playback Review. Individual analyses are always available.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func number(_ label: String, _ key: String, _ value: Binding<Double>, _ limits: ClosedRange<Double>) -> some View {
        TextField(label, value: Binding(get: { value.wrappedValue }, set: { number in
            if number.isFinite { value.wrappedValue = min(limits.upperBound, max(limits.lowerBound, number)) }
        }), format: .number.precision(.fractionLength(0...2))).settingIdentifier(key)
    }

    private func choose(_ title: String) {
        if let item = recipes.first(where: { $0.name == title }) {
            item.value.apply(to: defaults)
            status = "Loaded “" + title + "”."
        } else { status = "" }
        name = ""
        selected = title
    }

    private func save(rename: Bool = false) {
        guard unique else { return }
        var updated = recipes
        if rename {
            guard let item = active, let index = updated.firstIndex(of: item) else { return }
            updated[index] = .init(id: item.id, name: title, value: item.value)
        } else {
            updated.append(.init(name: title, value: AnalysisRecipe(defaults)))
        }
        write(updated, selecting: title, message: "Saved “" + title + "”.")
    }

    private func confirm(_ change: Change) {
        guard let item = active else { return }
        var updated = recipes
        guard let index = updated.firstIndex(of: item) else { return }
        switch change {
        case .update:
            updated[index] = .init(id: item.id, name: item.name, value: AnalysisRecipe(defaults))
            write(updated, selecting: item.name, message: "Updated “" + item.name + "”.")
        case .remove:
            updated.remove(at: index)
            write(updated, selecting: "", message: "Deleted “" + item.name + "”.")
        }
    }

    private func write(_ updated: [SavedAnalysisRecipe], selecting title: String, message: String) {
        do {
            let encoded = try JSONEncoder().encode(updated)
            guard SavedAnalysisRecipe.decode(encoded) == updated else {
                status = "Check the recipe values and try again."
                return
            }
            data = encoded
            selected = title
            name = ""
            status = message
            // Saving or renaming disables the action, and deleting removes
            // its entire row. Keep the keyboard on the resulting selection.
            recipeFocused = true
        } catch { status = error.localizedDescription }
    }
}

private struct AnalysisCheckSetting: View {
    let check: AnalysisKind
    @AppStorage private var enabled: Bool
    init(check: AnalysisKind) {
        self.check = check
        _enabled = AppStorage(wrappedValue: true, AnalysisRecipe.key(check))
    }
    var body: some View {
        Toggle(check.checkTitle, isOn: $enabled).settingIdentifier(AnalysisRecipe.key(check))
    }
}

extension AnalysisKind {
    var checkTitle: String {
        switch self {
        case .measurement: "Peak, RMS and frequency"
        case .imbalance: "Channel balance and polarity"
        case .transcript: "Transcribe speech"
        case .sound: "Recognise sounds"
        case .pause: "Quiet passages"
        case .overload: "Full-scale samples"
        case .dropout: "Dropouts"
        case .levelChange: "Level changes and fades"
        default: label
        }
    }
}

@MainActor extension SettingEntry {
    static var recipeEntries: [Self] {
        func option(_ key: String, _ title: String, _ value: Any?) -> Self {
            Self(pane: .analysis, key: key, label: title, factory: value, keywords: "recipe analysis review")
        }
        return [
            option(SavedAnalysisRecipe.key, "Saved analysis recipes", nil),
            option(SavedAnalysisRecipe.selectedKey, "Recipe", ""),
            option("analysis.stage", "Processing stage", AnalysisRecipe.Stage.rendered.rawValue),
            option("analysis.channels", "Channels for new runs", AnalysisRecipe.Channels.selected.rawValue),
            option("analysis.order", "Finding order", AnalysisRecipe.Order.time.rawValue),
            option("analysis.target", "Loudness target (LUFS)", -23.0),
            option("analysis.tolerance", "Tolerance (LU)", 1.0)
        ] + AnalysisRecipe.checks.map { option(AnalysisRecipe.key($0), $0.checkTitle, true) }
    }
}
