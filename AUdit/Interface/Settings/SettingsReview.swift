import SwiftUI

enum SettingsSheet: Int, Identifiable {
    case review, transfer, reset
    var id: Int { rawValue }
}

extension SettingEntry {
    var isLibrary: Bool {
        [SpeechPunctuationPreset.storageKey, QuickRecordingPresets.libraryKey, "projectTemplates",
         "documentLayouts", "builtInChains", "generator.speech.manageVoices"].contains(key)
    }

    /// Libraries that can be pinned and transferred are still saved work.
    /// A broad reset must not delete recipes, named setups or routing roles.
    var isSavedCollection: Bool {
        isLibrary || [SavedAnalysisRecipe.key, ExportSetup.key, EquipmentRole.libraryKey].contains(key)
    }

    var deliveryFormat: AudioEncoding? { AudioEncoding.allCases.first { DeliverySpecification.key($0) == key } }

    /// A format heading is a search destination, not an additional override.
    /// List individual options once, even when reviewing a complete section.
    var isValue: Bool { !isLibrary && (encoder == nil || option != nil) }

    func showHelp() {
        HelpDestination.open(helpKeys, fallback: label)
    }

    func value(in defaults: UserDefaults?, shortcuts: ShortcutStore, meterDefaults: UserDefaults? = nil) -> String {
        if let encoder, let option {
            return option.value(defaults.map { EncoderSettings.defaults(for: encoder, in: $0) } ?? .init(encoding: encoder))
        }
        if let format = deliveryFormat {
            return (defaults.map { DeliverySpecification.saved(for: format, in: $0) } ?? .init()).summary
        }
        if key == "playbackRole" || key == "monitorRole" {
            guard let defaults, let id = defaults.string(forKey: key), !id.isEmpty else { return "Direct device" }
            return EquipmentRole.library(defaults).first { $0.id.uuidString == id }?.name ?? "Missing role"
        }
        if key == "shortcutLibrary.v1" { return defaults == nil ? ShortcutPreset.factory.name : shortcuts.activeName }
        if key == SpeechPreviewLength.key {
            return (defaults.map { SpeechPreviewLength.value(in: $0) } ?? SpeechPreviewLength.standard).formatted()
        }
        if key == NavigationDistance.fineEdge.unitKey, let defaults {
            return NavigationDistance.fineEdge.configuredUnit(in: defaults).title
        }
        if key == "generator.speech.list" {
            if let defaults {
                let list = SpeechGeneratorOptions.load(defaults: defaults).list
                if let id = list.presetID, let presets = SpeechPunctuationPreset.load(defaults: defaults).first(where: { $0.id == id }) {
                    return presets.name
                }
                return "Custom list (\(list.rules.count.formatted()) entries)"
            }
            return "Custom list (\(SpeechPunctuationRule.startingList.count.formatted()) entries)"
        }
        let meterStyle = meterStyleKey.map { key in
            (meterDefaults ?? defaults)?.string(forKey: key).flatMap(MeterProfile.Style.init(rawValue:)) ?? .peak
        }
        let text = display(defaults?.object(forKey: key) ?? factory, meterStyle: meterStyle)
        return text.isEmpty ? "None" : text
    }
}

extension SettingsNavigation {
    /// Resetting a meter floor alone keeps its scale. A section reset can
    /// change both, in which case use the scale the reset will restore.
    func resetValue(for entry: SettingEntry) -> String {
        let keepStyle = entry.meterStyleKey.map { key in !pendingReset.contains { $0.key == key } } ?? false
        return entry.value(in: project?.local, shortcuts: shortcuts, meterDefaults: keepStyle ? defaults : nil)
    }

    func resettable(_ entries: [SettingEntry]) -> [SettingEntry] {
        entries.filter {
            $0.appears(in: pane) && $0.isValue && !$0.isSavedCollection && (project == nil || $0.isProjectValue)
                && WarningPreference(rawValue: $0.key) == nil && changed($0)
        }
    }

    func requestReset(_ entries: [SettingEntry]) {
        // Revalidate actions from menus that may have stayed open across
        // a preference change. Never reset a library or hidden section.
        guard sheet == nil else { return }
        let selected = resettable(entries)
        guard !selected.isEmpty else { return }
        pendingReset = selected
        sheet = .reset
    }

    func confirmReset() {
        guard sheet == .reset else { return }
        reset(resettable(pendingReset))
        pendingReset = []
        sheet = nil
    }

    func applicationRestoration(for entries: [SettingEntry]) -> @MainActor () -> Void {
        let keys = Set(entries.filter { $0.option == nil }.map(\.key))
        let profiles = Dictionary(grouping: entries.filter { $0.option != nil }, by: \.encoder)
        var saved = [AudioEncoding: EncoderSettings]()
        for case let format? in profiles.keys {
            saved[format] = EncoderSettings.defaults(for: format, in: defaults)
        }
        let before = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        let active = shortcuts.activeName
        return { [weak self] in
            guard let self else { return }
            // Merge the reviewed fields into the profile that exists now.
            // Restoring its original blob would overwrite later edits.
            for (format, original) in saved {
                var current = EncoderSettings.defaults(for: format, in: self.defaults)
                for option in (profiles[format] ?? []).compactMap(\.option) {
                    option.copy(original, &current)
                }
                current.save(in: self.defaults)
            }
            for (key, value) in before {
                switch key {
                case "shortcutLibrary.v1": self.shortcuts.select(active)
                case WarningPreference.voiceOverShortcut.rawValue: self.shortcuts.warnAboutVoiceOverShortcuts = value as? Bool ?? true
                default: self.defaults.set(value, forKey: key)
                }
            }
            if self.defaults === UserDefaults.standard {
                if keys.contains("recoveryDelay") {
                    let seconds = self.defaults.object(forKey: "recoveryDelay") as? Double ?? 60
                    NSDocumentController.shared.autosavingDelay = min(3_600, max(5, seconds))
                }
                if keys.contains(PlaybackChannelMode.key) { PlaybackOutput.shared.refreshChannelMode() }
            }
        }
    }

    func restoreReset() {
        guard let undoReset else { return }
        undoReset()
        self.undoReset = nil
        revision += 1
        refreshFormAfterReset()
    }

    func missingRequirement(_ entry: SettingEntry) -> String? {
        if project?.needsLocalFolder(entry.key) == true { return "Choose this folder on this Mac." }
        if entry.key == "playbackRole" || entry.key == "monitorRole",
           let id = defaults.string(forKey: entry.key), !id.isEmpty,
           !EquipmentRole.library(defaults).contains(where: { $0.id.uuidString == id }) {
            return "Choose a role or select Direct device."
        }
        if entry.key == SavedAnalysisRecipe.selectedKey, let name = defaults.string(forKey: entry.key),
           !name.isEmpty, !SavedAnalysisRecipe.decode(defaults.data(forKey: SavedAnalysisRecipe.key)).contains(where: { $0.name == name }) {
            return "Choose an available analysis recipe."
        }
        if entry.key.hasPrefix("effect.start."),
           let effect = EffectDefinition.all.first(where: { "effect.start." + $0.title == entry.key }) {
            return ProjectEffectLibrary.issue(effect, in: defaults)
        }
        if entry.key == "generator.speech.voice", let voice = defaults.string(forKey: entry.key),
           !voice.isEmpty, SpeechVoiceCatalog.name(for: voice) == nil { return "Voice unavailable on this Mac." }
        return nil
    }

    func source(_ entry: SettingEntry) -> String {
        if ProjectPreferenceSchema.shared.contains(entry.key) { return "This Mac" }
        if project != nil { return changed(entry) ? "Project override" : "Inherited from AUdit" }
        return changed(entry) ? "AUdit Settings" : "Factory default"
    }
}

struct SettingsResetView: View {
    static let scope = "Review Reset"
    let model: SettingsNavigation
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.project == nil ? "Restore factory defaults?" : "Use AUdit settings?")
                .font(.title2.bold())
            Text(model.pane.title + " · " + (model.pendingReset.count == 1 ? "1 setting" : "\(model.pendingReset.count) settings"))
            List {
                ForEach(model.pendingReset) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.label).fontWeight(.medium)
                        let current = entry.value(in: model.defaults, shortcuts: model.shortcuts)
                        let result = model.resetValue(for: entry)
                        if model.project != nil && current == result {
                            Text(current + " · Follow AUdit Settings")
                        } else {
                            Text(current + " → " + result)
                                .accessibilityLabel("From " + current + " to " + result)
                        }
                    }.accessibilityElement(children: .combine)
                }
                let changes = model.encoderConsequences
                if !changes.isEmpty {
                    Section("Dependent options") {
                        ForEach(changes, id: \.self) { Text($0) }
                    }
                }
            }.listStyle(.bordered).shortcutField("settingReview.values")
            Text("Saved items, layouts and warnings stay as they are. You can undo this reset in Settings Actions.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.keyboardShortcut(.cancelAction).accessibilityIdentifier("settingReview.cancel")
                Button("Reset") { model.confirmReset() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("settingReview.confirm")
            }
        }.padding(20).frame(minWidth: 550, idealWidth: 620, minHeight: 360, idealHeight: 420)
            .shortcutScope(Self.scope)
    }
}

struct SettingsReviewView: View {
    // Keep existing shortcut layouts independent of the sheet's display title.
    static let scope = "Review Settings"
    let model: SettingsNavigation
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss

    private enum Filter: String, CaseIterable {
        case all = "All", changed = "Changed", inherited = "Inherited", shared = "This Mac", missing = "Unavailable Settings"
    }

    private var entries: [SettingEntry] {
        model.matches(for: query) { entry in
            guard entry.isValue else { return false }
            switch filter {
            case .all: return true
            case .changed: return model.changed(entry)
            case .inherited: return !ProjectPreferenceSchema.shared.contains(entry.key) && !model.changed(entry)
            case .shared: return ProjectPreferenceSchema.shared.contains(entry.key)
            case .missing: return model.missingRequirement(entry) != nil
            }
        }
    }

    var body: some View {
        let results = entries
        let selected = results.first(where: { $0.key == selection }) ?? initialSelection(in: results)
        VStack(alignment: .leading, spacing: 12) {
            Text(model.project == nil ? "Compare Settings" : "Compare Project Settings").font(.title2.bold())
            HStack {
                TextField("Search settings", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settingReview.search")
                    .focused($searching)
                    .defaultFocus($searching, true)
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases.filter { model.project != nil || $0 != .inherited }, id: \.self) { choice in
                        Text(choice == .changed && model.project != nil ? "Overrides" : choice.rawValue).tag(choice)
                    }
                }.frame(width: 226).accessibilityIdentifier("settingReview.filter")
            }
            // A single selection drives the comparison and the action
            // buttons. Let AppKit handle arrow keys and scrolling.
            ScrollViewReader { proxy in
                Table(results, selection: Binding(get: { selected?.key }, set: { selection = $0 })) {
                    TableColumn("Setting") { entry in
                        Text(entry.label).lineLimit(1)
                    }.width(min: 200, ideal: 284)
                    TableColumn("Current value") { entry in
                        Text(entry.value(in: model.defaults, shortcuts: model.shortcuts))
                            .lineLimit(1).truncationMode(.middle)
                    }.width(min: 140, ideal: 214)
                    TableColumn("Source") { entry in
                        Text(model.source(entry))
                    }.width(min: 130, ideal: 150)
                }
                .background(SettingsComparisonRows(entries: results, selection: $selection))
                .accessibilityLabel("Settings and current values")
                .shortcutField("settingReview.settings")
                .overlay {
                    if results.isEmpty {
                        ContentUnavailableView("No matching settings", systemImage: "magnifyingglass")
                    }
                }
                .task(id: selected?.key) {
                    // Request the scroll after AppKit has finished laying out
                    // rows. Doing it inside selection changes reenters the table.
                    await Task.yield()
                    guard !Task.isCancelled, let key = selected?.key else { return }
                    proxy.scrollTo(key)
                }
            }
            if let entry = selected {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.label).font(.headline)
                    Text(entry.location).foregroundStyle(.secondary)
                    LabeledContent("Current value", value: entry.value(in: model.defaults, shortcuts: model.shortcuts))
                    if let project = model.project, entry.isProjectValue {
                        LabeledContent("AUdit setting", value: entry.value(in: project.local, shortcuts: model.shortcuts))
                    }
                    LabeledContent("Factory default", value: entry.value(in: nil, shortcuts: model.shortcuts))
                    if let requirement = entry.prerequisite(in: model.defaults) {
                        Text(requirement.message).foregroundStyle(.secondary)
                    }
                    if let warning = model.missingRequirement(entry) { Text(warning).foregroundStyle(.red) }
                }.lineLimit(2).truncationMode(.middle)
                HStack {
                    Button("Show Setting") { model.pendingReveal = entry; dismiss() }.accessibilityIdentifier("settingReview.show")
                    Button("Help") { entry.showHelp() }.accessibilityIdentifier("settingReview.help")
                    if let project = model.project, entry.isProjectValue {
                        let pinned = model.changed(entry)
                        Button(pinned ? "Use Application Setting" : "Keep This Value in Project") {
                            model.setOverride(!pinned, for: entry)
                        }.accessibilityIdentifier("settingReview.pin").disabled(!pinned && !project.canPin(entry))
                    }
                    Spacer()
                    close
                }
            } else { HStack { Spacer(); close } }
        }.padding(20).frame(minWidth: 690, idealWidth: 740, minHeight: 480, idealHeight: 545)
            .shortcutScope(Self.scope)
    }

    /// With no query, start at an override from this section, so opening
    /// Compare on a changed group immediately shows a useful comparison.
    private func initialSelection(in results: [SettingEntry]) -> SettingEntry? {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return results.first }
        let local = results.filter { $0.appears(in: model.pane) && !ProjectPreferenceSchema.shared.contains($0.key) }
        return local.first { model.changed($0) } ?? local.first ?? results.first
    }

    private var close: some View {
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("settingReview.done")
    }
}
