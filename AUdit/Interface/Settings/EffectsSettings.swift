import SwiftUI

struct EffectsSettings: View {
    let defaults: UserDefaults
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage("effectPreviewSeconds") private var seconds = 8.0
    @AppStorage("effectPreviewPosition") private var position = "start"
    @AppStorage("effectPreviewLoop") private var loop = false
    @AppStorage(PreviewMeasurements.effectsKey) private var showMeasurements = true
    @AppStorage(PreviewMeasurements.loudnessKey) private var includeLoudness = true
    // The global editor style is the fallback. A plug-in entry can retain its own selection
    // independently.
    @AppStorage("pluginEditor") private var editor = "vendor"
    @State private var effectTitle = WaveEffect.gain.rawValue
    @State private var entries: [PluginHealth.Record] = []
    @State private var plugin = ""
    @State private var scanning = false
    @State private var scanTask: Task<Void, Never>?
    @State private var scanError: String?

    var body: some View {
        Form {
            Section("Effect preview") {
                TextField("Preview duration (seconds)", value: $seconds, format: .number)
                    .settingIdentifier("effectPreviewSeconds")
                    .onSubmit { seconds = TransportPreferences.seconds("effectPreviewSeconds", fallback: 8, defaults: defaults) }
                Picker("Preview from", selection: $position) {
                    Text("Selection start").tag("start")
                    Text("Playhead within selection").tag("playhead")
                    Text("End of selection").tag("end")
                }.settingIdentifier("effectPreviewPosition")
                Toggle("Loop effect previews", isOn: $loop).settingIdentifier("effectPreviewLoop")
                Toggle("Show preview measurements", isOn: $showMeasurements).settingIdentifier(PreviewMeasurements.effectsKey)
                    .helpTag("Show Measure A/B alongside the playback comparison in effect windows.")
                Toggle("Include integrated loudness", isOn: $includeLoudness).settingIdentifier(PreviewMeasurements.loudnessKey)
                    .helpTag("Measure integrated loudness for supported preview and cut passages.")
            }
            ComparisonSettings()
            SettingsSection(.effectDefaults) {
                Picker("Effect", selection: $effectTitle) {
                    ForEach(EffectDefinition.all, id: \.title) { Text($0.title).tag($0.title) }
                }.accessibilityIdentifier("effects.choice")
                if let effect = EffectDefinition.all.first(where: { $0.title == effectTitle }) {
                    StartingEffectPicker(effect: effect, defaults: defaults).id(effectTitle)
                }
            }
            SettingsSection(.plugins) {
                Picker("Preferred editor", selection: $editor) {
                    Text("Vendor interface").tag("vendor")
                    Text("Labelled parameters").tag("parameters")
                }.settingIdentifier("pluginEditor")
                SharedSetting("Plug-in folders and scanning on this Mac", pane: .effects, key: "plugin.folders") {
                    VSTCatalogFolders { update($0) }
                    HStack {
                        Button("Rescan Changed") { scan(.changed) }.accessibilityIdentifier("plugin.changed")
                        Button("Rescan Plug-ins") { scan(.all) }
                        if scanning { ProgressView().controlSize(.small).accessibilityLabel("Checking plug-ins") }
                    }.disabled(scanning)
                }
                if let scanError { Text(scanError).foregroundStyle(.secondary) }
                Picker("Scan results", selection: $plugin) {
                    Text("Choose a plug-in (\(entries.count) found)").tag("")
                    ForEach(entries) { item in
                        Text("\(item.descriptor.name) · \(item.descriptor.formatName) · \(item.state.rawValue)").tag(item.id)
                    }
                }.disabled(scanning).accessibilityIdentifier("plugin.results")
                if let item = entries.first(where: { $0.id == plugin }) {
                    PluginStatusControls(item: item, local: navigation?.project == nil, retry: {
                        scan(.retry(item))
                    }, exclude: {
                        scan(.changed, excluding: item)
                    }).disabled(scanning)
                    if item.descriptor.vstPath == nil || item.descriptor.vstClass != nil {
                        PluginEditorPicker(id: item.descriptor.editorID).id(item.id)
                    }
                }
            }
        }.formStyle(.grouped)
        .task {
            // Project settings may choose an editor, but only application
            // settings can change the list of folders searched on this Mac.
            guard navigation?.project != nil else { return }
            do {
                let catalogue = try await PluginHealth.shared.scan()
                try Task.checkCancellation()
                update(catalogue)
            } catch is CancellationError {} catch { scanError = error.localizedDescription }
        }
        .onSettingsReveal { key in
            if key.hasPrefix("effect.start.") { effectTitle = String(key.dropFirst("effect.start.".count)) }
            if key.hasPrefix("plugin.editor.") {
                let id = String(key.dropFirst("plugin.editor.".count))
                plugin = entries.first { $0.descriptor.editorID == id }?.id ?? id
            }
        }
    }

    private func update(_ list: [PluginHealth.Record]) {
        let bundle = entries.first { $0.id == plugin }?.descriptor.bundleID
        entries = list
        // Saved inserts that have never been installed on this Mac are
        // absent from the scan. List them without trusting their paths.
        let open = NSDocumentController.shared.documents.compactMap(\.activeTimeline)
        var known = Set(list.map(\.id))
        for item in open.flatMap({ $0.unavailablePlugins }) where known.insert(item.id).inserted {
            entries.append(.init(descriptor: item, version: "Unknown", stamp: "", state: .unavailable))
        }
        if !plugin.isEmpty, !entries.contains(where: { $0.id == plugin }) {
            plugin = entries.first { $0.descriptor.editorID == plugin || $0.descriptor.bundleID == bundle }?.id ?? ""
        }
        if navigation?.project == nil {
            // Retain an existing editor choice while replacing its old
            // path-based key with an installation-independent class ID.
            for item in list where item.descriptor.vstClass != nil {
                let old = "plugin.editor." + item.id
                let key = "plugin.editor." + item.descriptor.editorID
                if let choice = defaults.string(forKey: old), defaults.object(forKey: key) == nil {
                    defaults.set(choice, forKey: key)
                }
            }
        }
    }

    private func scan(_ mode: PluginHealth.Scan, excluding: PluginHealth.Record? = nil) {
        guard !scanning, navigation?.project == nil else { return }
        scanning = true
        scanError = nil
        let row = ActivityLedger.shared.begin(.scan, excluding == nil ? "Scan Plug-ins" : "Exclude Plug-in",
                                              cancel: excluding == nil ? { scanTask?.cancel() } : nil)
        scanTask = Task {
            defer { scanning = false; scanTask = nil }
            do {
                if let excluding {
                    await PluginHealth.shared.exclude(excluding)
                    update(await PluginHealth.shared.list())
                } else {
                    let records = try await PluginHealth.shared.scan(mode) { done, total, name in
                        row.update("Checking " + name, completed: done, total: total)
                    }
                    try Task.checkCancellation()
                    row.update(completed: row.total)
                    update(records)
                }
                for document in NSDocumentController.shared.documents {
                    document.activeTimeline?.checkPlugins(force: true)
                }
                let failed = entries.count { $0.state == .failed || $0.state == .unavailable }
                let summary = "\(entries.count) plug-ins · \(failed) unavailable or failed"
                if failed > 0 {
                    row.finish(.attention, summary, recovery: "Review Scan results in Effects settings. Retry individual plug-ins after fixing their installation.")
                } else { row.finish(.completed, summary) }
            } catch {
                scanError = error is CancellationError ? "Scan cancelled." : error.localizedDescription
                row.failed(error, recovery: "Return to Effects settings and run Rescan Plug-ins.")
            }
        }
    }
}

private struct StartingEffectPicker: View {
    let effect: EffectDefinition
    let defaults: UserDefaults
    @AppStorage var choice: String
    init(effect: EffectDefinition, defaults: UserDefaults) {
        self.effect = effect
        self.defaults = defaults
        _choice = AppStorage(wrappedValue: "last", "effect.start." + effect.title)
    }
    var body: some View {
        Picker("Start effect with", selection: $choice) {
            Text("Last applied values").tag("last")
            Text("Factory default").tag("factory")
            let named = Set(EffectPresetStore.factory(for: effect).keys).union(ProjectEffectLibrary.presets(effect, in: defaults).keys)
            if let selected = ProjectEffectLibrary.choice(effect, in: defaults),
               !named.contains(selected) {
                Text("Unavailable · " + selected).tag(choice)
            }
            ForEach(named.sorted(), id: \.self) { name in
                Text(name).tag("preset." + name)
                    .accessibilityIdentifier(ShortcutTarget.presetChoice(name, in: effect.title).presetChoiceIdentifier)
            }
        }.settingIdentifier("effect.start." + effect.title)
        if let warning = ProjectEffectLibrary.issue(effect, in: defaults) {
            EffectDependencyWarning(text: warning)
        }
    }
}

private struct PluginEditorPicker: View {
    @AppStorage var choice: String
    let key: String

    init(id: String) {
        key = "plugin.editor." + id
        _choice = AppStorage(wrappedValue: "default", key)
    }
    var body: some View {
        Picker("Editor for this plug-in", selection: $choice) {
            Text("Use preferred editor").tag("default")
            Text("Vendor interface").tag("vendor")
            Text("Labelled parameters").tag("parameters")
        }.accessibilityIdentifier("plugin.perEffect").projectSetting(key)
    }
}
