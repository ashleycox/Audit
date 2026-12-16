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
    @State private var entries: [PluginDescriptor] = []
    @State private var plugin = ""
    @State private var scan = UUID()
    @State private var scanError: String?

    var body: some View {
        Form {
            Section("Effect preview") {
                TextField("Preview duration (seconds)", value: $seconds, format: .number)
                    .onSubmit { seconds = TransportPreferences.seconds("effectPreviewSeconds", fallback: 8, defaults: defaults) }
                Picker("Preview from", selection: $position) {
                    Text("Selection start").tag("start")
                    Text("Playhead within selection").tag("playhead")
                    Text("End of selection").tag("end")
                }
                Toggle("Loop effect previews", isOn: $loop)
                Toggle("Show preview measurements", isOn: $showMeasurements).accessibilityIdentifier(PreviewMeasurements.effectsKey)
                    .helpTag("Show Measure A/B alongside the playback comparison in effect windows.")
                Toggle("Include integrated loudness", isOn: $includeLoudness).accessibilityIdentifier(PreviewMeasurements.loudnessKey)
                    .helpTag("Measure integrated loudness for supported preview and cut passages.")
            }
            Section("Starting values") {
                Picker("Effect", selection: $effectTitle) {
                    ForEach(EffectDefinition.all, id: \.title) { Text($0.title).tag($0.title) }
                }
                if let effect = EffectDefinition.all.first(where: { $0.title == effectTitle }) {
                    StartingEffectPicker(effect: effect, defaults: defaults).id(effectTitle)
                }
            }
            Section("Plug-ins") {
                Picker("Preferred editor", selection: $editor) {
                    Text("Vendor interface").tag("vendor")
                    Text("Labelled parameters").tag("parameters")
                }
                SharedSetting("Plug-in folders and scanning on this Mac", pane: .effects, key: "plugin.folders") {
                    VSTCatalogFolders { entries = $0 }.id(scan)
                    Button("Rescan Plug-ins") { scan = UUID() }
                }
                if let scanError { Text(scanError).foregroundStyle(.secondary) }
                Picker("Scan results", selection: $plugin) {
                    Text("Choose a plug-in (\(entries.count) found)").tag("")
                    ForEach(entries) { Text("\($0.name) · \($0.formatName)").tag($0.id) }
                }
                if !plugin.isEmpty { PluginEditorPicker(id: plugin).id(plugin) }
            }
        }.formStyle(.grouped)
        .task {
            // Project settings may choose an editor, but only application
            // settings can change the list of folders searched on this Mac.
            guard navigation?.project != nil else { return }
            do {
                let catalogue = try await PluginCatalog.discover()
                try Task.checkCancellation()
                entries = catalogue
            } catch is CancellationError {} catch { scanError = error.localizedDescription }
        }
        .onSettingsReveal { key in
            if key.hasPrefix("effect.start.") { effectTitle = String(key.dropFirst("effect.start.".count)) }
            if key.hasPrefix("plugin.editor.") { plugin = String(key.dropFirst("plugin.editor.".count)) }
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
            let named = Set(EffectPresetStore.factory(for: effect).keys).union(EffectPresetStore.userPresets(for: effect, defaults: defaults).keys)
            ForEach(named.sorted(), id: \.self) { name in
                Text(name).tag("preset." + name)
                    .accessibilityIdentifier(ShortcutTarget.presetChoice(name, in: effect.title).presetChoiceIdentifier)
            }
        }.accessibilityIdentifier("effect.start." + effect.title)
    }
}

private struct PluginEditorPicker: View {
    @AppStorage var choice: String
    init(id: String) { _choice = AppStorage(wrappedValue: "default", "plugin.editor." + id) }
    var body: some View {
        Picker("Editor for this plug-in", selection: $choice) {
            Text("Use preferred editor").tag("default")
            Text("Vendor interface").tag("vendor")
            Text("Labelled parameters").tag("parameters")
        }
    }
}
