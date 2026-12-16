import SwiftUI

struct EditingSettings: View {
    @AppStorage("snapMarkersToZero") private var snap = false
    @AppStorage("snapSelectionToMarkers") private var snapToMarkers = false
    @AppStorage("closeGapAfterDelete") private var closeGap = true
    @AppStorage("timelineEditAllTracks") private var selectAllTracksOnOpen = false
    @AppStorage("classicMouse") private var classicMouse = false
    @AppStorage("previewRangeUnits") private var previewRangeUnits = "frames"
    @AppStorage("showPreviewRange") private var showPreviewRange = true
    @AppStorage(CommandPalette.showUnavailableKey) private var paletteUnavailable = true
    @AppStorage(CommandPalette.showKeysKey) private var paletteShortcuts = true

    @AppStorage("snapSearchMS") private var snapRadius = 10.0
    @AppStorage("snapReference") private var snapReference = 0

    var body: some View {
        Form {
            Toggle("Snap selection brackets to the nearest zero crossing", isOn: $snap)
                .accessibilityIdentifier("Snap waveform markers to the nearest zero crossing")
            TextField("Zero-crossing search radius (ms)", value: $snapRadius, format: .number)
                .accessibilityIdentifier("snapSearchMS")
                .helpTag("Limit how far automatic and on-demand zero-crossing commands can move a bracket.")
                .onSubmit { snapRadius = min(100, max(0.1, snapRadius)) }
            Picker("Reference channel", selection: $snapReference) {
                Text("First selected channel").tag(0)
                ForEach(1...32, id: \.self) { Text("Channel \($0)").tag($0) }
            }.accessibilityIdentifier("snapReference")
            Toggle("Close gap after Cut or Delete", isOn: $closeGap)
            LabeledContent(ProjectSelectionSwitch.title) {
                ProjectSelectionSwitch(isOn: $selectAllTracksOnOpen).controlSize(.mini).fixedSize()
            }
            Toggle("Set start with primary click and finish with secondary click", isOn: $classicMouse)
            if classicMouse {
                Text("Control-click the waveform to open its action menu.").foregroundStyle(.secondary)
            }
            Section("Selection edges") {
                Toggle("Snap selection to nearby markers", isOn: $snapToMarkers)
                    .accessibilityIdentifier("snapSelectionToMarkers")
                    .helpTag("Snap to a nearby named or unnamed marker when dragging a waveform selection.")
                NavigationDistanceField("Fine nudge", .fineEdge)
                NavigationDistanceField("Coarse nudge", .coarseEdge)
            }
            Section("Preview range") {
                Picker("Preview range units", selection: $previewRangeUnits) {
                    Text("Sample frames").tag("frames")
                    Text("Seconds").tag("seconds")
                }.accessibilityIdentifier("previewRangeUnits")
                    .helpTag("Choose the initial units when entering an independent preview range.")
                Toggle("Show preview range on waveform", isOn: $showPreviewRange).accessibilityIdentifier("showPreviewRange")
                    .helpTag("Draw a dashed outline around the independent preview range.")
            }
            SampleRepairSettings()
            Section("Run Command") {
                Toggle("Show unavailable commands", isOn: $paletteUnavailable).accessibilityIdentifier(CommandPalette.showUnavailableKey)
                    .helpTag("Include commands that the current document and editor state cannot run.")
                Toggle("Show command shortcuts", isOn: $paletteShortcuts).accessibilityIdentifier(CommandPalette.showKeysKey)
                    .helpTag("Display the active shortcut assignments in Run Command results.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ProjectSelectionSwitch: NSViewRepresentable {
    static let title = "Select all tracks when opening a project"
    @Binding var isOn: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    func makeNSView(context: Context) -> NSSwitch {
        let control = SelectionSwitch()
        control.setAccessibilityLabel(Self.title)
        control.setAccessibilityIdentifier("editing.selectAllTracksOnOpen")
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        return control
    }

    // Keep the hosted switch's displayed value and native availability in sync with SwiftUI
    // state. Shortcut activation uses the control's native action.
    func updateNSView(_ control: NSSwitch, context: Context) {
        context.coordinator.isOn = $isOn
        control.state = isOn ? .on : .off
    }

    private final class SelectionSwitch: NSSwitch {
        override func accessibilityPerformPress() -> Bool {
            // Check native availability again in the accessibility press handler. The
            // keyboard shortcut and accessibility action reach this same guard.
            guard isEnabled, let action else { return false }
            state = state == .on ? .off : .on
            return sendAction(action, to: target)
        }
    }

    @MainActor final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func changed(_ sender: NSSwitch) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

/// These are starting values, never a command to edit the current selection.
private struct SampleRepairSettings: View {
    @AppStorage("sample.jump") private var jump = 0.4
    @AppStorage("sample.context") private var context = 0.25
    @AppStorage("sample.span") private var span = 33
    @AppStorage("sample.fit") private var fit = false
    @AppStorage("sample.length") private var length = 1

    var body: some View {
        Section("Sample Editor") {
            Picker("Graph width", selection: $span) {
                ForEach(SampleRepairDefaults.spans, id: \.self) { Text("\($0) frames") }
            }.accessibilityIdentifier("sample.span")
            Toggle("Fit scale to visible samples", isOn: $fit).accessibilityIdentifier("sample.fit")
            Picker("Repair context", selection: $context) {
                ForEach(SampleRepairDefaults.durations, id: \.self) { Text("\($0.formatted()) s") }
            }.accessibilityIdentifier("sample.context")
            TextField("Minimum sample jump", value: Binding(get: { jump }, set: {
                if $0.isFinite, $0 > 0 { jump = $0 }
            }), format: .number).accessibilityIdentifier("sample.jump")
            TextField("Interpolation length (frames)", value: Binding(get: { length }, set: {
                length = max(1, min(8192, $0))
            }), format: .number.grouping(.never)).accessibilityIdentifier("sample.length")
            Text("Interpolation needs a sample on either side. Choose a length from 1 to 8192 frames.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
