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

    var deliveryFormat: AudioEncoding? { AudioEncoding.allCases.first { DeliverySpecification.key($0) == key } }

    /// A format heading is a search destination, not an additional override.
    /// List individual options once, even when reviewing a complete section.
    var isValue: Bool { !isLibrary && (encoder == nil || option != nil) }

    func showHelp() {
        HelpDestination.open(helpKeys, fallback: label)
    }

    func value(in defaults: UserDefaults?, shortcuts: ShortcutStore) -> String {
        if let encoder, let option {
            return option.value(defaults.map { EncoderSettings.defaults(for: encoder, in: $0) } ?? .init(encoding: encoder))
        }
        if let format = deliveryFormat {
            return (defaults.map { DeliverySpecification.saved(for: format, in: $0) } ?? .init()).summary
        }
        if key == "shortcutLibrary.v1" { return defaults == nil ? ShortcutPreset.factory.name : shortcuts.activeName }
        if key == "generator.speech.list" {
            let rules = defaults.map { SpeechGeneratorOptions.load(defaults: $0).list.rules } ?? SpeechPunctuationRule.startingList
            return "\(rules.count) punctuation rules"
        }
        let text = display(defaults?.object(forKey: key) ?? factory)
        return text.isEmpty ? "None" : text
    }
}

extension SettingsNavigation {
    func resettable(_ entries: [SettingEntry]) -> [SettingEntry] {
        entries.filter { $0.pane == pane && $0.isValue && WarningPreference(rawValue: $0.key) == nil && changed($0) }
    }

    func requestReset(_ entries: [SettingEntry]) {
        guard !entries.isEmpty else { return }
        pendingReset = entries
        sheet = .reset
    }

    func confirmReset() {
        guard sheet == .reset else { return }
        reset(pendingReset)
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
                if keys.contains("recoveryDelay") { NSDocumentController.shared.autosavingDelay = self.defaults.double(forKey: "recoveryDelay") }
                if keys.contains(PlaybackChannelMode.key) { PlaybackOutput.shared.refreshChannelMode() }
            }
        }
    }

    func restoreReset() {
        guard let undoReset else { return }
        undoReset()
        self.undoReset = nil
        revision += 1
        resetRevision += 1
    }

    func missingRequirement(_ entry: SettingEntry) -> String? {
        if project?.needsLocalFolder(entry.key) == true { return "Choose this folder on this Mac." }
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
                        let result = entry.value(in: model.project?.local, shortcuts: model.shortcuts)
                        Text(current + " → " + result)
                        Text(entry.key).font(.caption).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                }
                let changes = model.encoderConsequences
                if !changes.isEmpty {
                    Section("Dependent options") {
                        ForEach(changes, id: \.self) { Text($0) }
                    }
                }
            }.listStyle(.bordered).shortcutField("settingReview.values")
            Text("Saved items, shortcut layouts and warnings are kept. Undo Reset restores these settings.")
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
    static let scope = "Review Settings"
    let model: SettingsNavigation
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var selection: String?
    @Environment(\.dismiss) private var dismiss

    private enum Filter: String, CaseIterable {
        case all = "All", changed = "Changed", inherited = "Inherited", shared = "This Mac", missing = "Unresolved"
    }

    private var entries: [SettingEntry] {
        _ = model.revision
        return SettingEntry.catalogue(in: model.defaults).filter { entry in
            guard entry.isValue, model.includes(entry), entry.matches(query) else { return false }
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
        let selected = results.first(where: { $0.key == selection })
            ?? results.first(where: { $0.pane == model.pane && !ProjectPreferenceSchema.shared.contains($0.key) })
            ?? results.first
        VStack(alignment: .leading, spacing: 12) {
            Text(model.project == nil ? Self.scope : "Review Project Settings").font(.title2.bold())
            HStack {
                TextField("Search settings", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settingReview.search")
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases.filter { model.project != nil || $0 != .inherited }, id: \.self) { choice in
                        Text(choice == .changed && model.project != nil ? "Overrides" : choice.rawValue).tag(choice)
                    }
                }.frame(width: 185).accessibilityIdentifier("settingReview.filter")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { entry in
                            let active = entry.key == selected?.key
                            Button {
                                selection = entry.key
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.label).fontWeight(.medium)
                                        Text(entry.pane.title + " · " + model.source(entry)).font(.caption)
                                    }
                                    Spacer()
                                    Text(entry.value(in: model.defaults, shortcuts: model.shortcuts))
                                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.trailing)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                                .background(active ? Color.accentColor.opacity(0.20) : Color.clear)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("settingReview.row." + entry.key)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .id(entry.key)
                            Divider()
                        }
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay { if results.isEmpty { Text("No matching settings").foregroundStyle(.secondary) } }
                .onChange(of: selected?.key, initial: true) { _, key in
                    if let key { proxy.scrollTo(key) }
                }
                .onMoveCommand { direction in
                    guard let index = results.firstIndex(where: { $0.key == selected?.key }) else { return }
                    switch direction {
                    case .up: selection = results[max(0, index - 1)].key
                    case .down: selection = results[min(results.count - 1, index + 1)].key
                    default: break
                    }
                }
            }
            if let entry = selected {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.label).font(.headline)
                    if let project = model.project {
                        Text("AUdit setting · " + entry.value(in: project.local, shortcuts: model.shortcuts))
                    }
                    Text("Factory default · " + entry.value(in: nil, shortcuts: model.shortcuts))
                    if let warning = model.missingRequirement(entry) { Text(warning).foregroundStyle(.red) }
                }.lineLimit(2).truncationMode(.middle)
                HStack {
                    Button("Show Setting") { model.pendingReveal = entry; dismiss() }.accessibilityIdentifier("settingReview.show")
                    Button("Help") { entry.showHelp() }.accessibilityIdentifier("settingReview.help")
                    if let project = model.project, !ProjectPreferenceSchema.shared.contains(entry.key) {
                        let pinned = model.changed(entry)
                        Button(pinned ? "Use Application Setting" : "Keep This Value in Project") {
                            if pinned { model.reset([entry]) }
                            else { project.pin(entry); model.resetRevision += 1 }
                        }.accessibilityIdentifier("settingReview.pin").disabled(!pinned && !project.canPin(entry))
                    }
                    Spacer()
                    close
                }
            } else { HStack { Spacer(); close } }
        }.padding(20).frame(minWidth: 690, idealWidth: 740, minHeight: 480, idealHeight: 545)
            .shortcutScope(Self.scope)
    }

    private var close: some View {
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("settingReview.done")
    }
}
