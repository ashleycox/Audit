import SwiftUI

struct WaveformLayoutSettings: View {
    var defaults = UserDefaults.standard
    @AppStorage("overviewHeight") private var overviewHeight = 0
    @AppStorage("openingZoomCustom") private var openingCustom = false
    @AppStorage("openingZoomSeconds") private var openingSeconds = 10.0
    @AppStorage("followPlayhead") private var follow = FollowPlayhead.editorDefault
    @AppStorage("channelArrangement") private var arrangement = "stacked"
    @AppStorage("rulerUnits") private var units = "time"
    @AppStorage("amplitudeRuler") private var amplitude = "hidden"
    @AppStorage("showSelectionControls") private var selection = true
    @AppStorage("showEditorTransport") private var transport = true
    @AppStorage(WaveformWindowLayout.overview) private var projectOverview = false
    @AppStorage(WaveformWindowLayout.inspector) private var inspector = false
    @AppStorage(WaveformWindowLayout.analysis) private var analysis = false
    @State private var name = ""
    @State private var libraryRevision = 0

    private var libraryStore: UserDefaults { navigation?.project?.local ?? defaults }
    private var library: [String: WaveformWindowLayout] {
        _ = navigation?.revision
        _ = libraryRevision
        return libraryStore.data(forKey: "documentLayouts").flatMap {
            try? JSONDecoder().decode([String: WaveformWindowLayout].self, from: $0)
        } ?? [:]
    }
    /// Preserve layouts saved with an older project as a separate source.
    /// Never copy the project's collection into the Mac library implicitly.
    private var earlier: [String: WaveformWindowLayout] {
        guard let data = navigation?.project?.explicitValues["documentLayouts"] as? Data else { return [:] }
        return (try? JSONDecoder().decode([String: WaveformWindowLayout].self, from: data)) ?? [:]
    }
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    private var lostOwner: Bool { navigation?.project != nil && navigation?.ownerWindow == nil }

    private var documentWindow: NSWindow? {
        if let navigation, navigation.project != nil { return navigation.ownerWindow }
        if let window = ApplicationActions.lastEditorWindow, window.windowController?.document != nil { return window }
        return ApplicationActions.current?.windowControllers.first?.window
    }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SettingsSection(.channels) {
            Picker("Channel arrangement", selection: $arrangement) {
                Text("Stacked channels").tag("stacked")
                Text("Overlaid channels").tag("overlay")
            }.settingIdentifier("channelArrangement")
            Picker("Time ruler", selection: $units) {
                Text("Minutes and seconds").tag("time")
                Text("Seconds").tag("seconds")
                Text("Sample frames").tag("frames")
                Text("Timecode").tag("timecode")
            }.settingIdentifier("rulerUnits")
            Picker("Amplitude ruler", selection: $amplitude) {
                Text("Hidden").tag("hidden")
                Text("Linear").tag("linear")
                Text("Decibels full scale").tag("db")
            }.settingIdentifier("amplitudeRuler")
            Toggle("Open documents at a fixed zoom", isOn: $openingCustom).settingIdentifier("openingZoomCustom")
            if openingCustom {
                TextField("Opening view (seconds)", value: $openingSeconds, format: .number)
                    .settingIdentifier("openingZoomSeconds")
                    .onSubmit { openingSeconds = min(3600, max(0.001, openingSeconds)) }
            }
            Picker("Playhead scrolling", selection: $follow) {
                ForEach(FollowPlayhead.allCases, id: \.self) { Text($0.title).tag($0) }
            }.settingIdentifier("followPlayhead")
            Picker("Overview height", selection: $overviewHeight) {
                Text("Automatic").tag(0)
                ForEach([22, 36, 48, 64, 96], id: \.self) { Text("\($0) points").tag($0) }
            }.settingIdentifier("overviewHeight")
        }
        SettingsSection(.windowLayout) {
            Toggle("Show Transport Controls", isOn: $transport).settingIdentifier("showEditorTransport")
            Toggle("Show Selection Playback Controls", isOn: $selection).settingIdentifier("showSelectionControls")
            Toggle("Show project overview", isOn: $projectOverview).settingIdentifier(WaveformWindowLayout.overview)
            Toggle("Open the inspector", isOn: $inspector).settingIdentifier(WaveformWindowLayout.inspector)
            Toggle("Open the Analysis pane", isOn: $analysis).settingIdentifier(WaveformWindowLayout.analysis)
            Button("Restore Visible Controls") {
                WaveformWindowLayout.restoreControls(in: defaults)
                navigation?.owner?.trackHeadersVisible = true
                navigation?.owner?.panels.overview = true
            }.accessibilityIdentifier("layout.restore")
        }
        SettingsSection(.savedLayouts) {
            TextField("Layout name", text: $name).shortcutField("layout.name")
            Text("Save a layout for use in any document. Restore it to apply its settings here.")
                .foregroundStyle(.secondary).font(.callout)
            HStack {
                Button("Save Layout") { save() }.disabled(cleanName.isEmpty || lostOwner || library[cleanName] != nil)
                Menu("Restore Layout") {
                    ForEach(library.keys.sorted(), id: \.self) { key in Button(key) { restore(key) } }
                    if !earlier.isEmpty {
                        Section("Saved in this project") {
                            ForEach(earlier.keys.sorted(), id: \.self) { key in
                                Button(key) { restore(key, legacy: true) }
                            }
                        }
                    }
                }.disabled(library.isEmpty && earlier.isEmpty || lostOwner).accessibilityIdentifier("layout.restoreMenu")
                Button("Remove Layout") { var updated = library; updated.removeValue(forKey: cleanName); store(updated) }
                    .disabled(library[cleanName] == nil)
            }
            if let navigation, navigation.project != nil, defaults.data(forKey: WaveformWindowLayout.toolbar) != nil {
                LabeledContent("Saved toolbar buttons", value: navigation.project?.overrides(key: WaveformWindowLayout.toolbar) == true
                               ? "Project override" : "Inherited from AUdit")
                    .projectSetting(WaveformWindowLayout.toolbar)
            }
        }
    }

    private func store(_ updated: [String: WaveformWindowLayout]) {
        guard let data = try? JSONEncoder().encode(updated) else { return }
        libraryStore.set(data, forKey: "documentLayouts")
        // The library and project use distinct observation domains.
        libraryRevision += 1
    }
    // Capture the current named layout from live preferences. Recalling it uses the same
    // keys that the document views already observe.
    private func save() {
        guard !lostOwner, library[cleanName] == nil else { return }
        let saved = WaveformWindowLayout(defaults: defaults, window: documentWindow)
        var updated = library
        updated[cleanName] = saved
        store(updated)
    }
    private func restore(_ key: String, legacy: Bool = false) {
        // A named layout may be removed between listing and recall. Reuse the stored layout
        // to apply both its display settings and window-specific values.
        guard !lostOwner, let layout = (legacy ? earlier : library)[key] else { return }
        layout.apply(to: defaults, window: documentWindow)
        name = key
    }
}
