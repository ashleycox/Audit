import SwiftUI

struct RecordingSettings: View {
    let defaults: UserDefaults
    @AppStorage("recordCountIn") private var count = 0
    @AppStorage("recordTempo") private var tempo = 120
    @AppStorage("recordPreRoll") private var preRoll = 0.0
    @AppStorage("takeName") private var takeName = "Take"
    @AppStorage("takePattern") private var pattern = ""
    @AppStorage("takeSplitRule") private var split = TakeFilePolicy.Rule.single
    @AppStorage("takeSplitSeconds") private var splitSeconds = 3600
    @AppStorage("takeSplitMB") private var splitMB = 1000
    @AppStorage("monitorNewTracks") private var monitor = false
    @AppStorage("projectRecordingOwnInput") private var independent = false
    @AppStorage(QuickRecordingPresets.menuBarKey) private var showInMenuBar = false
    @AppStorage(RecordingLeadIn.countdownKey) private var showCountdown = true
    @AppStorage(RecordingWarningOptions.showLiveKey) private var showWarnings = true
    @State private var exampleDate = Date.now
    @State private var exampleID = UUID()
    @State private var warningUse = RecordingWarningOptions.Use.waveform

    var body: some View {
        Form {
            Section("Preferred inputs") {
                DefaultInputField(title: "Waveform recording", key: "recordingInput")
                DefaultInputField(title: "Dictation", key: "dictationInput")
                Toggle("Choose a separate input for new tracks", isOn: $independent)
                    .accessibilityIdentifier("projectRecordingOwnInput")
                if independent {
                    DefaultInputField(title: "New project tracks", key: "projectRecordingInput", defaults: defaults)
                }
                Text("Waveform recording and dictation use the sound’s sample rate. Track recordings use the project rate. Quick Recording uses its preset.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Monitor hardware input on newly created tracks", isOn: $monitor)
            }
            Section("Quick Recording") {
                SharedSetting("Recording menu bar item", pane: .recording, key: QuickRecordingPresets.menuBarKey) {
                    Toggle("Show AUdit Recording in the menu bar", isOn: $showInMenuBar)
                        .accessibilityIdentifier(QuickRecordingPresets.menuBarKey)
                }
                QuickRecordingPresetControls(defaults: defaults)
            }
            Section("Before recording") {
                Stepper("Count-in: \(count) beats", value: $count, in: 0...16).accessibilityIdentifier("recordCountIn")
                if count > 0 { Stepper("Tempo: \(tempo) beats per minute", value: $tempo, in: 20...300).accessibilityIdentifier("recordTempo") }
                TextField("Pre-roll (seconds)", value: $preRoll, format: .number).onSubmit { preRoll = min(30, max(0, preRoll)) }
                Toggle("Show recording countdown", isOn: $showCountdown).accessibilityIdentifier(RecordingLeadIn.countdownKey)
                    .helpTag("Show the count-in and pre-roll in the recording controls when either is set up.")
            }
            Section("Input warnings") {
                Toggle("Show live input warnings", isOn: $showWarnings)
                    .accessibilityIdentifier(RecordingWarningOptions.showLiveKey)
                Picker("Recording type", selection: $warningUse) {
                    ForEach(RecordingWarningOptions.Use.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("recording.warningType")
                WarningFields(use: warningUse).id(warningUse)
            }
            .onSettingsReveal { key in
                if let selected = RecordingWarningOptions.Use.allCases.first(where: { $0 != .waveform && key.hasPrefix($0.key("")) }) {
                    warningUse = selected
                } else if [RecordingWarningOptions.enabledKey, RecordingWarningOptions.thresholdKey,
                           RecordingWarningOptions.delayKey, RecordingWarningOptions.dropoutKey].contains(key) {
                    warningUse = .waveform
                }
            }
            Section("Take files") {
                TextField("Take name prefix", text: $takeName)
                TextField("Take name pattern", text: $pattern, prompt: Text("{prefix}-{track}-{date}-{counter}"))
                    .accessibilityIdentifier("takePattern")
                Text("Use {prefix}, {track}, {date}, {time} and {counter}. Leave blank for the original date and unique ID.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Example", value: TakeFilePolicy(defaults).name(tracks: ["Interview"], now: exampleDate, counter: 1, id: exampleID))
                Picker("Split take files", selection: $split) {
                    ForEach(TakeFilePolicy.Rule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("takeSplitRule")
                if split == .seconds {
                    TextField("Seconds per part", value: $splitSeconds, format: .number)
                        .accessibilityIdentifier("takeSplitSeconds")
                        .onSubmit { splitSeconds = min(604_800, max(1, splitSeconds)) }
                } else if split == .megabytes {
                    TextField("Maximum MB per part", value: $splitMB, format: .number)
                        .accessibilityIdentifier("takeSplitMB")
                        .onSubmit { splitMB = min(1_000_000, max(1, splitMB)) }
                }
                WorkingFolderField("Recording folder", key: "takesFolder", defaults: defaults)
            }
            InputCalibrationSettings(defaults: defaults)
        }.formStyle(.grouped)
    }
}

private struct DefaultInputField: View {
    let title: String
    let storageKey: String
    @AppStorage private var data: Data?
    @State private var expanded = false
    @State private var error: String?
    let defaults: UserDefaults
    init(title: String, key: String, defaults: UserDefaults = .standard) {
        self.title = title
        storageKey = key
        self.defaults = defaults
        _data = AppStorage(key)
    }
    private var route: RecordingRoute? { data.flatMap { try? JSONDecoder().decode(RecordingRoute.self, from: $0) } }
    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded) {
            RecordingRouteFields(route: Binding(get: { route }, set: { route in
                data = route.flatMap { try? JSONEncoder().encode($0) }
            }), error: $error, chooseAutomatically: false, preserveUnavailable: true,
                                 roles: storageKey == "projectRecordingInput" ? EquipmentRole.inputChoices(defaults) : [])
            if let error { Text(error) }
        }
        .accessibilityIdentifier(storageKey)
        .onSettingsReveal { key in
            if key == storageKey { expanded = true }
        }
    }
}

private struct WarningFields: View {
    let use: RecordingWarningOptions.Use
    @AppStorage private var separate: Bool
    @AppStorage private var collectWarnings: Bool
    @AppStorage private var quietThreshold: Double
    @AppStorage private var quietDelay: Double
    @AppStorage private var dropout: Double

    init(use: RecordingWarningOptions.Use) {
        self.use = use
        _separate = AppStorage(wrappedValue: false, use.key("separate"))
        _collectWarnings = AppStorage(wrappedValue: true, use.key(RecordingWarningOptions.enabledKey))
        _quietThreshold = AppStorage(wrappedValue: -60.0, use.key(RecordingWarningOptions.thresholdKey))
        _quietDelay = AppStorage(wrappedValue: 2.0, use.key(RecordingWarningOptions.delayKey))
        _dropout = AppStorage(wrappedValue: 5.0, use.key(RecordingWarningOptions.dropoutKey))
    }

    var body: some View {
        if use != .waveform {
            Toggle("Separate warnings for \(use.rawValue)", isOn: $separate).accessibilityIdentifier(use.key("separate"))
            if !separate { Text("Uses the waveform warning settings.").foregroundStyle(.secondary) }
        }
        if use == .waveform || separate {
            Toggle("Record input warnings", isOn: $collectWarnings).accessibilityIdentifier(use.key(RecordingWarningOptions.enabledKey))
                .helpTag("Keep input warnings in Recording History, even with live captions turned off.")
            TextField("Quiet input threshold (dBFS)", value: $quietThreshold, format: .number)
                .accessibilityIdentifier(use.key(RecordingWarningOptions.thresholdKey))
                .helpTag("Set the sample level below which an input channel counts as quiet. Enter a value from minus 100 to minus 20 dBFS.")
                .onSubmit { quietThreshold = quietThreshold.isFinite ? min(-20, max(-100, quietThreshold)) : -60 }
            TextField("Quiet input warning delay (seconds)", value: $quietDelay, format: .number)
                .accessibilityIdentifier(use.key(RecordingWarningOptions.delayKey))
                .helpTag("Set how long an input must remain quiet before showing a warning. Enter 0.25 to 30 seconds.")
                .onSubmit { quietDelay = quietDelay.isFinite ? min(30, max(0.25, quietDelay)) : 2 }
            TextField("Minimum live dropout (milliseconds)", value: $dropout, format: .number)
                .accessibilityIdentifier(use.key(RecordingWarningOptions.dropoutKey))
                .helpTag("Set the shortest stretch of digital silence between active samples that AUdit flags as a possible dropout. Enter 1 to 500 milliseconds.")
                .onSubmit { dropout = dropout.isFinite ? min(500, max(1, dropout)) : 5 }
        }
    }
}
