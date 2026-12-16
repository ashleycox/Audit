import SwiftUI

struct RecordingSettings: View {
    let defaults: UserDefaults
    @AppStorage("recordCountIn") private var count = 0
    @AppStorage("recordTempo") private var tempo = 120
    @AppStorage("recordPreRoll") private var preRoll = 0.0
    @AppStorage("takeName") private var takeName = "Take"
    @AppStorage("monitorNewTracks") private var monitor = false
    @AppStorage(QuickRecordingPresets.menuBarKey) private var showInMenuBar = false
    @AppStorage(RecordingLeadIn.countdownKey) private var showCountdown = true
    @AppStorage(RecordingWarningOptions.enabledKey) private var collectWarnings = true
    @AppStorage(RecordingWarningOptions.showLiveKey) private var showWarnings = true
    @AppStorage(RecordingWarningOptions.thresholdKey) private var quietThreshold = -60.0
    @AppStorage(RecordingWarningOptions.delayKey) private var quietDelay = 2.0
    @AppStorage(RecordingWarningOptions.dropoutKey) private var dropout = 5.0
    @State private var devices: [InputChoice] = []
    @State private var calibrationDevice = ""
    @State private var rate = 48_000
    @State private var offset = 0

    var body: some View {
        Form {
            Section("Preferred inputs") {
                DefaultInputField(title: "Ordinary recording and new tracks", key: "recordingInput")
                DefaultInputField(title: "Dictation", key: "dictationInput")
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
                Toggle("Record input warnings", isOn: $collectWarnings).accessibilityIdentifier(RecordingWarningOptions.enabledKey)
                    .helpTag("Keep input warnings in Recording History, even with live captions turned off.")
                Toggle("Show live input warnings", isOn: $showWarnings).accessibilityIdentifier(RecordingWarningOptions.showLiveKey)
                    .helpTag("Show warnings in the recording controls until the take ends.")
                TextField("Quiet input threshold (dBFS)", value: $quietThreshold, format: .number)
                    .accessibilityIdentifier(RecordingWarningOptions.thresholdKey)
                    .helpTag("Set the sample level below which an input channel counts as quiet. Enter a value from minus 100 to minus 20 dBFS.")
                    .onSubmit { quietThreshold = quietThreshold.isFinite ? min(-20, max(-100, quietThreshold)) : -60 }
                TextField("Quiet input warning delay (seconds)", value: $quietDelay, format: .number)
                    .accessibilityIdentifier(RecordingWarningOptions.delayKey)
                    .helpTag("Set how long an input must remain quiet before showing a warning. Enter 0.25 to 30 seconds.")
                    .onSubmit { quietDelay = quietDelay.isFinite ? min(30, max(0.25, quietDelay)) : 2 }
                TextField("Minimum live dropout (milliseconds)", value: $dropout, format: .number)
                    .accessibilityIdentifier(RecordingWarningOptions.dropoutKey)
                    .helpTag("Set the shortest stretch of digital silence between active samples that AUdit flags as a possible dropout. Enter 1 to 500 milliseconds.")
                    .onSubmit { dropout = dropout.isFinite ? min(500, max(1, dropout)) : 5 }
            }
            Section("Take files") {
                TextField("Take name prefix", text: $takeName)
                WorkingFolderField("Recording folder", key: "takesFolder", defaults: defaults)
            }
            Section("Input timing correction") {
                Picker("Interface", selection: $calibrationDevice) {
                    Text("Choose an input interface").tag("")
                    ForEach(devices) { device in
                        if case .device(let uid) = device.id { Text(device.name).tag(uid) }
                    }
                }
                Picker("Recording sample rate", selection: $rate) {
                    ForEach(DocumentDefaults.rates, id: \.self) { Text("\($0) Hz").tag($0) }
                }
                TextField("Offset (frames)", value: $offset, format: .number)
                    .disabled(calibrationDevice.isEmpty)
                    .onSubmit {
                        offset = min(768_000, max(-768_000, offset))
                        var values = defaults.dictionary(forKey: "recordingOffsets") as? [String: Int] ?? [:]
                        values["\(calibrationDevice)/\(rate)"] = offset
                        defaults.set(values, forKey: "recordingOffsets")
                    }
                Text("Positive values advance the input. Press Return to store the correction for this interface and recording rate.")
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
        // Enumerate hardware off the main actor. Calibration controls remain tied to the
        // stored device and rate even when the inventory is still loading.
        .task { devices = (try? await Task.detached { try CaptureHardware.sources() }.value) ?? [] }
        // The measured offset is scoped to the selected device and rate. Refresh it when
        // either part of that lookup changes.
        .onChange(of: calibrationDevice) { readOffset() }.onChange(of: rate) { readOffset() }
    }
    private func readOffset() {
        offset = RecordingPreferences.offset(for: .init(source: .device(calibrationDevice), firstChannel: 0, channels: 1), rate: Double(rate), defaults: defaults)
    }
}

private struct DefaultInputField: View {
    let title: String
    let storageKey: String
    @AppStorage private var data: Data?
    @State private var expanded = false
    @State private var error: String?
    init(title: String, key: String) { self.title = title; storageKey = key; _data = AppStorage(key) }
    private var route: RecordingRoute? { data.flatMap { try? JSONDecoder().decode(RecordingRoute.self, from: $0) } }
    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded) {
            RecordingRouteFields(route: Binding(get: { route }, set: { route in
                data = route.flatMap { try? JSONEncoder().encode($0) }
            }), error: $error, chooseAutomatically: false, preserveUnavailable: true)
            if let error { Text(error) }
        }
        .accessibilityIdentifier(storageKey)
        .onSettingsReveal { key in
            if key == storageKey { expanded = true }
        }
    }
}
