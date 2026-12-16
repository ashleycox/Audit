import SwiftUI

struct RecordingSettings: View {
    let defaults: UserDefaults
    @AppStorage("recordButtonDictation") private var dictationButton = false
    @AppStorage("recordCountIn") private var count = 0
    @AppStorage("recordTempo") private var tempo = 120
    @AppStorage("recordPreRoll") private var preRoll = 0.0
    @AppStorage("takeName") private var takeName = "Take"
    @AppStorage("takePattern") private var pattern = ""
    @AppStorage("takeSplitRule") private var split = TakeFilePolicy.Rule.single
    @AppStorage("takeSplitSeconds") private var splitSeconds = 3600
    @AppStorage("takeSplitMB") private var splitMB = 1000
    @AppStorage("recordWithoutMonitor") private var withoutMonitor = false
    @AppStorage("recordAvailableInputs") private var availableOnly = false
    @AppStorage("monitorNewTracks") private var monitor = false
    @AppStorage("projectRecordingOwnInput") private var independent = false
    @AppStorage(QuickRecordingPresets.menuBarKey) private var showInMenuBar = false
    @AppStorage(RecordingLeadIn.countdownKey) private var showCountdown = true
    @AppStorage(RecordingWarningOptions.showLiveKey) private var showWarnings = true
    @State private var exampleDate = Date.now
    @State private var exampleID = UUID()
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var localWarningProfile = RecordingWarningOptions.Use.waveform

    private var warningProfile: Binding<RecordingWarningOptions.Use> {
        guard let navigation else { return $localWarningProfile }
        @Bindable var model = navigation
        return $model.warningProfile
    }

    var body: some View {
        Form {
            Section("Preferred inputs") {
                DefaultInputField(title: "Waveform recording", key: "recordingInput", defaults: defaults)
                DefaultInputField(title: "Dictation", key: "dictationInput", defaults: defaults)
                Toggle("Choose a separate input for new tracks", isOn: $independent)
                    .settingIdentifier("projectRecordingOwnInput")
                if independent {
                    DefaultInputField(title: "New project tracks", key: "projectRecordingInput", defaults: defaults)
                }
            }
            Section("Monitoring") {
                Toggle("Skip unavailable inputs on armed tracks", isOn: $availableOnly)
                    .settingIdentifier("recordAvailableInputs")
                    .helpTag("Record the available tracks if another input disconnects.")
                Toggle("Record without software monitoring if the output is unavailable", isOn: $withoutMonitor)
                    .settingIdentifier("recordWithoutMonitor")
                Toggle("Monitor hardware input on newly created tracks", isOn: $monitor).settingIdentifier("monitorNewTracks")
            }
            Section {
                WorkingFolderField("Recording folder", key: "takesFolder", defaults: defaults)
            }
            Section("Before recording") {
                Stepper(value: $count, in: 0...16) {
                    LabeledContent("Count-in", value: count == 0 ? "Off" : count == 1 ? "1 beat" : "\(count) beats")
                }.settingIdentifier("recordCountIn")
                if count > 0 { Stepper("Tempo: \(tempo) beats per minute", value: $tempo, in: 20...300).settingIdentifier("recordTempo") }
                TextField("Pre-roll (seconds)", value: $preRoll, format: .number).onSubmit { preRoll = min(30, max(0, preRoll)) }.shortcutField("recordPreRoll")
                    .projectSetting("recordPreRoll")
                Toggle("Show recording countdown", isOn: $showCountdown).settingIdentifier(RecordingLeadIn.countdownKey)
                    .helpTag("Show the count-in and pre-roll in the recording controls when either is set up.")
            }
            SettingsSection(.transportRecord) {
                Toggle("Use Record Dictation for the waveform Record button", isOn: $dictationButton)
                    .settingIdentifier("recordButtonDictation")
                    .helpTag("Record from the playhead using the dictation input.")
            }
            SettingsSection(.inputWarnings) {
                Toggle("Show live input warnings", isOn: $showWarnings)
                    .settingIdentifier(RecordingWarningOptions.showLiveKey)
                Picker("Recording type", selection: warningProfile) {
                    ForEach(RecordingWarningOptions.Use.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("recording.warningType")
                let warningUse = warningProfile.wrappedValue
                WarningFields(use: warningUse).id(warningUse)
            }
            .onSettingsReveal { key in
                if let selected = RecordingWarningOptions.Use.allCases.first(where: { $0 != .waveform && key.hasPrefix($0.key("")) }) {
                    warningProfile.wrappedValue = selected
                } else if [RecordingWarningOptions.enabledKey, RecordingWarningOptions.thresholdKey,
                           RecordingWarningOptions.delayKey, RecordingWarningOptions.dropoutKey].contains(key) {
                    warningProfile.wrappedValue = .waveform
                }
            }
            SettingsSection(.takeFiles) {
                TextField("Take name prefix", text: $takeName).shortcutField("takeName").projectSetting("takeName")
                TextField("Take name pattern", text: $pattern, prompt: Text("{prefix}-{track}-{date}-{counter}")).shortcutField("takePattern")
                    .settingIdentifier("takePattern")
                Text("Use {prefix}, {track}, {date}, {time} and {counter}. Leave blank for the original date and unique ID.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Example", value: TakeFilePolicy(defaults).name(tracks: ["Interview"], now: exampleDate, counter: 1, id: exampleID))
                Picker("Split take files", selection: $split) {
                    ForEach(TakeFilePolicy.Rule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.settingIdentifier("takeSplitRule")
                if split == .seconds {
                    TextField("Seconds per part", value: $splitSeconds, format: .number)
                        .settingIdentifier("takeSplitSeconds")
                        .onSubmit { splitSeconds = min(604_800, max(1, splitSeconds)) }
                } else if split == .megabytes {
                    TextField("Maximum MB per part", value: $splitMB, format: .number)
                        .settingIdentifier("takeSplitMB")
                        .onSubmit { splitMB = min(1_000_000, max(1, splitMB)) }
                }
            }
            InputCalibrationSettings(defaults: defaults)
            SettingsSection(.quickRecording) {
                SharedSetting("Recording menu bar item", pane: .recording, key: QuickRecordingPresets.menuBarKey) {
                    Toggle("Show AUdit Recording in the menu bar", isOn: $showInMenuBar)
                        .accessibilityIdentifier(QuickRecordingPresets.menuBarKey)
                }
                QuickRecordingPresetControls(defaults: defaults)
            }
            SettingsSection(.recordingHistory) {
                RecordingHistoryFields()
                ArchivedTakeFields(defaults: defaults)
            }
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
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var choices: [InputChoice]?

    init(title: String, key: String, defaults: UserDefaults) {
        self.title = title
        storageKey = key
        self.defaults = defaults
        _data = AppStorage(key)
    }
    private var route: RecordingRoute? { data.flatMap { try? JSONDecoder().decode(RecordingRoute.self, from: $0) } }
    private var isProjectInput: Bool { storageKey == "projectRecordingInput" }

    /// Show the actual selection while the chooser is closed. Keep a
    /// disconnected interface's identity and channels until the user edits it.
    private var summary: String {
        guard data != nil else { return "No preference" }
        guard let route, isProjectInput ? route.validProjectConfiguration : route.validConfiguration else { return "Invalid input" }
        guard let choices else { return "Checking input…" }
        guard let input = choices.first(where: { $0.id == route.source }) else { return "Unavailable input" }
        guard route.isAvailable(in: input) else { return input.name + " · Unavailable channel" }
        let first = route.firstChannel + 1
        let last = route.firstChannel + route.channels
        return input.name + (route.channels == 1 ? " · Ch \(first)" : " · Ch \(first)–\(last)")
    }

    var body: some View {
        let override = navigation?.project?.overrides(key: storageKey) == true
        DisclosureGroup(isExpanded: $expanded) {
            RecordingRouteFields(route: Binding(get: { route }, set: { route in
                data = route.flatMap { try? JSONEncoder().encode($0) }
            }), error: $error, chooseAutomatically: false, preserveUnavailable: true,
                                 roles: isProjectInput ? EquipmentRole.inputChoices(defaults) : [],
                                 allowsMultichannel: isProjectInput)
            if let error { Text(error) }
        } label: {
            LabeledContent {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(summary).lineLimit(2).truncationMode(.middle)
                    if override { Text("Project override").font(.callout) }
                }.foregroundStyle(.secondary)
            } label: { Text(title).layoutPriority(1) }
        }
        .accessibilityIdentifier(storageKey)
        .accessibilityLabel(title)
        .accessibilityValue(summary + (override ? ", Project override" : ""))
        .projectSetting(storageKey)
        .task(id: route?.source) {
            choices = nil
            guard let route else { return }
            if case .role = route.source {
                choices = EquipmentRole.inputChoices(defaults)
            } else {
                let inputs = try? await RecordingRouteFields.inventory().0
                guard !Task.isCancelled else { return }
                choices = inputs ?? []
            }
        }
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
            Toggle("Separate warnings for \(use.rawValue)", isOn: $separate).settingIdentifier(use.key("separate"))
            if !separate { Text("Uses the waveform warning settings.").foregroundStyle(.secondary) }
        }
        if use == .waveform || separate {
            Toggle("Record input warnings", isOn: $collectWarnings).settingIdentifier(use.key(RecordingWarningOptions.enabledKey))
                .helpTag("Keep input warnings in Recording History, even with live captions turned off.")
            TextField("Quiet input threshold (dBFS)", value: $quietThreshold, format: .number)
                .settingIdentifier(use.key(RecordingWarningOptions.thresholdKey))
                .helpTag("Set the sample level below which an input channel counts as quiet. Enter a value from minus 100 to minus 20 dBFS.")
                .onSubmit { quietThreshold = quietThreshold.isFinite ? min(-20, max(-100, quietThreshold)) : -60 }
            TextField("Quiet input warning delay (seconds)", value: $quietDelay, format: .number)
                .settingIdentifier(use.key(RecordingWarningOptions.delayKey))
                .helpTag("Set how long an input must remain quiet before showing a warning. Enter 0.25 to 30 seconds.")
                .onSubmit { quietDelay = quietDelay.isFinite ? min(30, max(0.25, quietDelay)) : 2 }
            TextField("Minimum live dropout (milliseconds)", value: $dropout, format: .number)
                .settingIdentifier(use.key(RecordingWarningOptions.dropoutKey))
                .helpTag("Set the shortest stretch of digital silence between active samples that AUdit flags as a possible dropout. Enter 1 to 500 milliseconds.")
                .onSubmit { dropout = dropout.isFinite ? min(500, max(1, dropout)) : 5 }
        }
    }
}
