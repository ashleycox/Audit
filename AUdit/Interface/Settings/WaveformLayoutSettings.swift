import SwiftUI

struct WaveformLayoutSettings: View {
    var defaults = UserDefaults.standard
    @AppStorage("finishMarkerColour") private var finishColour = "same"
    @AppStorage("markerWidth") private var markerWidth = 1
    @AppStorage("overviewHeight") private var overviewHeight = 0
    @AppStorage("openingZoomCustom") private var openingCustom = false
    @AppStorage("openingZoomSeconds") private var openingSeconds = 10.0
    @AppStorage("followPlayhead") private var follow = FollowPlayhead.editorDefault
    @AppStorage("channelArrangement") private var arrangement = "stacked"
    @AppStorage("rulerUnits") private var units = "time"
    @AppStorage("amplitudeRuler") private var amplitude = "hidden"
    @AppStorage("markerColour") private var marker = WaveColour.blue
    @AppStorage("showSelectionControls") private var selection = true
    @AppStorage("showEditorTransport") private var transport = true
    @AppStorage("layout.projectControls") private var projectControls = true
    @AppStorage(WaveformWindowLayout.overview) private var projectOverview = false
    @AppStorage(WaveformWindowLayout.inspector) private var inspector = false
    @AppStorage(WaveformWindowLayout.analysis) private var analysis = false
    @State private var name = ""

    private var libraryStore: UserDefaults { navigation?.project?.local ?? defaults }
    private var library: [String: WaveformWindowLayout] {
        _ = navigation?.revision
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
        Picker("Channel arrangement", selection: $arrangement) {
            Text("Stacked channels").tag("stacked")
            Text("Overlaid channels").tag("overlay")
        }
        Picker("Time ruler", selection: $units) {
            Text("Minutes and seconds").tag("time")
            Text("Seconds").tag("seconds")
            Text("Sample frames").tag("frames")
            Text("Timecode").tag("timecode")
        }
        Picker("Amplitude ruler", selection: $amplitude) {
            Text("Hidden").tag("hidden")
            Text("Linear").tag("linear")
            Text("Decibels full scale").tag("db")
        }
        Toggle("Open documents at a fixed zoom", isOn: $openingCustom).accessibilityIdentifier("openingZoomCustom")
        if openingCustom {
            TextField("Opening view (seconds)", value: $openingSeconds, format: .number)
                .accessibilityIdentifier("openingZoomSeconds")
                .onSubmit { openingSeconds = min(3600, max(0.001, openingSeconds)) }
        }
        Picker("Playhead scrolling", selection: $follow) {
            ForEach(FollowPlayhead.allCases, id: \.self) { Text($0.title).tag($0) }
        }.accessibilityIdentifier("followPlayhead")
        Picker("Overview height", selection: $overviewHeight) {
            Text("Automatic").tag(0)
            ForEach([22, 36, 48, 64, 96], id: \.self) { Text("\($0) points").tag($0) }
        }.accessibilityIdentifier("overviewHeight")
        Picker("Selection bracket thickness", selection: $markerWidth) {
            ForEach([1, 2, 3, 4], id: \.self) { Text($0 == 1 ? "1 point" : "\($0) points").tag($0) }
        }.accessibilityIdentifier("markerWidth")
        Picker("Start bracket colour", selection: $marker) {
            ForEach(WaveColour.allCases, id: \.self) { Text($0.title).tag($0) }
        }.accessibilityIdentifier("Selection markers")
        Picker("Finish bracket colour", selection: $finishColour) {
            Text("Match start bracket").tag("same")
            ForEach(WaveColour.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }.accessibilityIdentifier("finishMarkerColour")
        MeterProfileSettings()
        Section("Window layout") {
            Toggle("Show Transport Controls", isOn: $transport).accessibilityIdentifier("showEditorTransport")
            Toggle("Show Selection Controls", isOn: $selection).accessibilityIdentifier("showSelectionControls")
            Toggle("Show project controls", isOn: $projectControls).accessibilityIdentifier("layout.projectControls")
            Toggle("Show project overview", isOn: $projectOverview).accessibilityIdentifier(WaveformWindowLayout.overview)
            Toggle("Open the project inspector", isOn: $inspector).accessibilityIdentifier(WaveformWindowLayout.inspector)
            Toggle("Open the Analysis pane", isOn: $analysis).accessibilityIdentifier(WaveformWindowLayout.analysis)
            Button("Restore Visible Controls") {
                WaveformWindowLayout.restoreControls(in: defaults)
                navigation?.owner?.trackHeadersVisible = true
            }.accessibilityIdentifier("layout.restore")
        }
        Section("Saved layouts on this Mac") {
            TextField("Layout name", text: $name)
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
                }.disabled(library.isEmpty && earlier.isEmpty || lostOwner)
                Button("Remove Layout") { var updated = library; updated.removeValue(forKey: cleanName); store(updated) }
                    .disabled(library[cleanName] == nil)
            }
        }
    }

    private func store(_ updated: [String: WaveformWindowLayout]) {
        if let data = try? JSONEncoder().encode(updated) { libraryStore.set(data, forKey: "documentLayouts") }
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
