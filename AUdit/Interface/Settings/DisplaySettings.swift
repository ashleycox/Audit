import SwiftUI

struct DisplaySettings: View {
    var defaults = UserDefaults.standard
    @AppStorage(AutomaticWindowTiling.preference) private var autoTile = false
    @AppStorage("showOverview") private var overview = true
    @AppStorage("showMeter") private var showMeter = true
    @AppStorage("transportLayout") private var layout = "bottom"
    @AppStorage("waveformColour") private var waveColour = WaveColour.jade
    @AppStorage("selectionColour") private var selectionColour = WaveColour.blue
    // These keys feed EditorDisplay, so changing Settings immediately updates the same
    // label, guide and meter policy across editor surfaces.
    @AppStorage(EditorDisplay.Key.textSize) private var editorTextSize = EditorDisplay.TextSize.standard
    @AppStorage(EditorDisplay.Key.transportLabels) private var transportLabels = EditorDisplay.TransportLabels.automatic
    @AppStorage(EditorDisplay.Key.strongGuides) private var strongGuides = false
    @AppStorage(EditorDisplay.Key.channelPatterns) private var channelPatterns = false
    @AppStorage(EditorDisplay.Key.numericMeters) private var numericMeters = false
    @AppStorage(EditorDisplay.Key.clippingIndicator) private var clippingIndicator = true

    var body: some View {
        Form {
            Picker("Transport", selection: $layout) {
                Text("Bottom").tag("bottom")
                Text("Right side").tag("side")
                Text("Hidden").tag("hidden")
            }
            SharedSetting("Automatic window tiling", pane: .display, key: AutomaticWindowTiling.preference) {
                Toggle("Automatically tile document windows when a document opens or closes", isOn: $autoTile)
            }
            Toggle("Show full-file overview", isOn: $overview)
            Toggle("Show level meter", isOn: $showMeter)
            colourPicker("Waveform", selection: $waveColour)
            colourPicker("Selection", selection: $selectionColour)
            Section("Editor legibility") {
                Picker("Editor text size", selection: $editorTextSize) {
                    ForEach(EditorDisplay.TextSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier(EditorDisplay.Key.textSize)
                .helpTag("Enlarge time rulers, track names, meters, selection readouts and transport controls.")
                Picker("Transport button labels", selection: $transportLabels) {
                    ForEach(EditorDisplay.TransportLabels.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier(EditorDisplay.Key.transportLabels)
                .helpTag("Automatic adds text labels at the two larger editor text sizes when the transport has room.")
                Toggle("High-contrast editor guides", isOn: $strongGuides)
                    .accessibilityIdentifier(EditorDisplay.Key.strongGuides)
                    .helpTag("Strengthen the playhead, selection boundaries, focus and ruler guides. The Mac’s Increase Contrast setting also enables this treatment.")
                Toggle("Differentiate waveform channels by pattern", isOn: $channelPatterns)
                    .accessibilityIdentifier(EditorDisplay.Key.channelPatterns)
                    .helpTag("Use distinct line patterns and a legend in overlaid waveforms. Stack more than four channels to keep them distinguishable.")
                Toggle("Always show numeric meters", isOn: $numericMeters)
                    .accessibilityIdentifier(EditorDisplay.Key.numericMeters)
                    .helpTag("Show the current reading in the selected units at the standard text size. Larger text sizes always show the numbers.")
                Toggle("Show clipping indicators", isOn: $clippingIndicator)
                    .accessibilityIdentifier(EditorDisplay.Key.clippingIndicator)
                    .helpTag("Show CLIP at full scale, then HELD until the overload resets.")
            }
            WaveformDisplaySettings()
            WaveformLayoutSettings(defaults: defaults)
        }
        .formStyle(.grouped)
    }

    private func colourPicker(_ title: String, selection: Binding<WaveColour>) -> some View {
        Picker(title, selection: selection) {
            ForEach(WaveColour.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}
