import SwiftUI

struct WaveformLayoutSettings: View {
    var defaults = UserDefaults.standard
    @AppStorage("finishMarkerColour") private var finishColour = "same"
    @AppStorage("markerWidth") private var markerWidth = 1
    @AppStorage("overviewHeight") private var overviewHeight = 0
    @AppStorage("openingZoomCustom") private var openingCustom = false
    @AppStorage("openingZoomSeconds") private var openingSeconds = 10.0
    @AppStorage("followPlayhead") private var follow = FollowPlayhead.editorDefault
    @AppStorage("meterFloor") private var floor = -60
    @AppStorage("meterHoldSeconds") private var peakHold = 0
    @AppStorage("meterResetWhenStopped") private var resetWhenStopped = false
    @AppStorage("channelArrangement") private var arrangement = "stacked"
    @AppStorage("rulerUnits") private var units = "time"
    @AppStorage("amplitudeRuler") private var amplitude = "hidden"
    @AppStorage("markerColour") private var marker = WaveColour.blue
    @AppStorage("meterStyle") private var meter = "peak"
    @AppStorage("documentLayouts") private var layouts: Data = Data()
    @State private var name = ""

    private var library: [String: WaveformWindowLayout] { (try? JSONDecoder().decode([String: WaveformWindowLayout].self, from: layouts)) ?? [:] }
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
        Picker("Channel meters", selection: $meter) {
            Text("Sample peak").tag("peak")
            Text("Root mean square").tag("rms")
        }
        Picker("Source meter floor", selection: $floor) {
            ForEach([-24, -48, -60, -72, -96, -120], id: \.self) { Text("\($0) dBFS").tag($0) }
        }.accessibilityIdentifier("meterFloor")
        Picker("Source peak hold", selection: $peakHold) {
            Text("Until reset").tag(0)
            ForEach([1, 3, 5, 10], id: \.self) { Text($0 == 1 ? "1 second" : "\($0) seconds").tag($0) }
        }.accessibilityIdentifier("meterHoldSeconds")
        Toggle("Reset source peak hold when playback stops", isOn: $resetWhenStopped).accessibilityIdentifier("meterResetWhenStopped")
        Section("Saved layouts") {
            TextField("Layout name", text: $name)
            HStack {
                Button("Save Layout") { save() }.disabled(cleanName.isEmpty || lostOwner)
                Menu("Restore Layout") {
                    ForEach(library.keys.sorted(), id: \.self) { key in Button(key) { restore(key) } }
                }.disabled(library.isEmpty || lostOwner)
                Button("Remove Layout") { var updated = library; updated.removeValue(forKey: cleanName); store(updated) }
                    .disabled(library[cleanName] == nil)
            }
        }
    }

    private func store(_ updated: [String: WaveformWindowLayout]) {
        if let data = try? JSONEncoder().encode(updated) { layouts = data }
    }
    // Capture the current named layout from live preferences. Recalling it uses the same
    // keys that the document views already observe.
    private func save() {
        guard !lostOwner else { return }
        let saved = WaveformWindowLayout(defaults: defaults, window: documentWindow)
        var updated = library
        updated[cleanName] = saved
        store(updated)
    }
    private func restore(_ key: String) {
        // A named layout may be removed between listing and recall. Reuse the stored layout
        // to apply both its display settings and window-specific values.
        guard !lostOwner, let layout = library[key] else { return }
        layout.apply(to: defaults, window: documentWindow)
        name = key
    }
}
