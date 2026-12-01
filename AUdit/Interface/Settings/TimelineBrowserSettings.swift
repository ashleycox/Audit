import SwiftUI

struct TimelineBrowserSettings: View {
    // The browser reads these same keys for its opening state. Keep initial presentation
    // values distinct from the session's current search and selection.
    @AppStorage(TimelineBrowserState.filterKey) private var filter = TimelineBrowserFilter.all
    @AppStorage(TimelineBrowserState.orderKey) private var order = TimelineBrowserOrder.position
    @AppStorage(TimelineBrowserState.timeKey) private var units = TimelineBrowserTime.time
    @AppStorage(TimelineBrowserState.searchFocusKey) private var focusSearch = true
    @AppStorage(TimelineBrowserState.rotorKey) private var showsRotors = true
    @AppStorage(TimelineBrowserState.sideBySideKey) private var besideEditor = true
    @AppStorage(TimelineBrowserState.cueSecondsKey) private var cueSeconds = TimelineBrowserState.defaultCueSeconds

    var body: some View {
        Section("Clips & Markers") {
            Picker("Starting browser filter", selection: $filter) {
                ForEach(TimelineBrowserFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier(TimelineBrowserState.filterKey)
                .helpTag("Choose whether Clips & Markers opens with clips, markers, or both.")
            Picker("Browser sort order", selection: $order) {
                ForEach(TimelineBrowserOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier(TimelineBrowserState.orderKey)
                .helpTag("Sort results by start position, track order or name.")
            Picker("Browser time units", selection: $units) {
                ForEach(TimelineBrowserTime.allCases, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier(TimelineBrowserState.timeKey)
                .helpTag("Show browser positions and lengths as minutes and seconds or exact sample frames.")
            Toggle("Focus search when opening Clips & Markers", isOn: $focusSearch)
                .accessibilityIdentifier(TimelineBrowserState.searchFocusKey)
                .helpTag("Focus the search field on opening. Turn this off to focus the results when available.")
            Toggle("Show Clips & Markers VoiceOver rotors", isOn: $showsRotors)
                .accessibilityIdentifier(TimelineBrowserState.rotorKey)
                .helpTag("Include separate Clips and Markers lists in the VoiceOver rotor while browsing.")
            Toggle("Show Clips & Markers beside the timeline when there is room", isOn: $besideEditor)
                .accessibilityIdentifier(TimelineBrowserState.sideBySideKey)
                .helpTag("Keep the timeline visible beside the browser in a wide editor window.")
            Stepper(value: $cueSeconds, in: 1...30) {
                LabeledContent("Marker audition length (seconds)", value: cueSeconds.formatted())
            }.accessibilityLabel("Marker audition length (seconds)")
                .accessibilityValue(cueSeconds.formatted())
                .accessibilityIdentifier(TimelineBrowserState.cueSecondsKey)
                .helpTag("Set the maximum length of an audition started from a marker. A marker at the end plays the preceding audio.")
        }
    }
}
