import SwiftUI

struct QuickRecordingView: View {
    let recorder: QuickRecorder
    let record: () -> Void
    let openLatest: () -> Void
    let managePresets: () -> Void
    let canRecord: () -> Bool
    var inventory: RecordingPathInventory?
    @AppStorage private var savedLibrary: Data?
    @State private var warningTake: RecoverableTake?
    @State private var trigger = CapturePlan.Trigger.immediate
    @State private var scheduled = false
    @State private var start = Date.now.addingTimeInterval(3600)
    @State private var limited = false
    @State private var duration = "60"
    @State private var level = "-36"
    @State private var history = "2"

    private func seconds(_ value: String) -> Double {
        (try? Double(value, format: .number, lenient: false)) ?? .nan
    }

    private var plan: CapturePlan {
        CapturePlan(trigger: trigger, thresholdDB: trigger == .level ? seconds(level) : -36,
                    historySeconds: trigger == .immediate ? 0 : seconds(history),
                    start: scheduled ? Calendar.current.dateInterval(of: .minute, for: start)?.start : nil, duration: limited ? seconds(duration) : nil)
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Write audio", selection: $trigger) {
                ForEach(CapturePlan.Trigger.allCases, id: \.self) { Text($0.rawValue) }
            }.accessibilityIdentifier("quickRecording.trigger")
            if trigger == .level {
                LabeledContent("Threshold in dBFS") {
                    TextField("Threshold in dBFS", text: $level).labelsHidden().frame(width: 86)
                        .accessibilityIdentifier("quickRecording.level")
                }
            }
            if trigger != .immediate {
                LabeledContent("Keep preceding seconds") {
                    TextField("Keep preceding seconds", text: $history).labelsHidden().frame(width: 86)
                        .accessibilityIdentifier("quickRecording.history")
                }
            }
            HStack {
                Toggle("Schedule input", isOn: $scheduled).accessibilityIdentifier("quickRecording.schedule")
                Spacer()
                DatePicker("Start input", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden().disabled(!scheduled).accessibilityIdentifier("quickRecording.date")
            }
            HStack {
                Toggle("Limit take to seconds", isOn: $limited).accessibilityIdentifier("quickRecording.limit")
                Spacer()
                TextField("Maximum seconds", text: $duration).frame(width: 86).disabled(!limited)
                    .accessibilityIdentifier("quickRecording.duration")
            }
        }
    }

    init(recorder: QuickRecorder, record: @escaping () -> Void, openLatest: @escaping () -> Void,
         managePresets: @escaping () -> Void, trigger: CapturePlan.Trigger = .immediate,
         inventory: RecordingPathInventory? = nil, canRecord: @escaping () -> Bool = { true }) {
        self.inventory = inventory
        self.recorder = recorder
        _trigger = State(initialValue: trigger)
        self.record = record
        self.openLatest = openLatest
        self.managePresets = managePresets
        self.canRecord = canRecord
        _savedLibrary = AppStorage(QuickRecordingPresets.libraryKey, store: recorder.defaults)
    }

    var body: some View {
        let _ = savedLibrary
        // During a take show the preset that actually opened the input. Editing the saved default
        // only changes the next take.
        let preset = recorder.active ? recorder.preset : QuickRecordingPresets(in: recorder.defaults).defaultPreset
        VStack(alignment: .leading, spacing: 12) {
            if let preset { LabeledContent("Preset", value: preset.name) }
            else { Text("Create a recording preset to choose an input for Quick Record.").foregroundStyle(.secondary) }
            if let preset {
                RecordingPathView(targets: [.init(name: preset.name, route: preset.route)], rate: Double(preset.rate),
                                  defaults: recorder.defaults, standalone: true,
                                  active: recorder.active && recorder.phase != .scheduled ? recorder.meters.current : nil,
                                  preview: inventory)
            }
            LabeledContent("Status", value: recorder.phase.rawValue)
            if recorder.active {
                if let date = recorder.plan.start, recorder.phase == .scheduled {
                    LabeledContent("Input opens", value: date.formatted(date: .abbreviated, time: .standard))
                }
                if recorder.waiting {
                    Text("Keeping up to " + recorder.plan.historySeconds.formatted() + " preceding seconds in memory.")
                    Button("Write Now") { recorder.writeNow() }.accessibilityIdentifier("quickRecording.write")
                }
                RecordingHealthView(readings: recorder.meters.current)
                RecordingInputPeakView(peak: recorder.peak, meters: recorder.meters)
                RecordingInputWarningsView(warnings: recorder.liveWarnings)
            }
            if !recorder.active, preset != nil {
                if let suggestion = preset?.suggestion {
                    Button("Load Trigger") {
                        trigger = suggestion.trigger
                        level = suggestion.thresholdDB.formatted()
                        history = suggestion.historySeconds.formatted()
                    }
                    .accessibilityIdentifier("quickRecording.loadTrigger")
                    .helpTag("Load the preset’s suggested trigger and preceding audio for this take.")
                }
                configuration
            }
            if let error = recorder.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if let message = recorder.message, !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            if recorder.active {
                HStack(spacing: 8) {
                    Button(recorder.phase == .paused ? "Resume Recording" : "Pause Recording") { recorder.togglePause() }
                        .accessibilityIdentifier("quickRecording.pause").disabled(!recorder.canPause)
                    Button("Set Recording Marker") { recorder.markCue() }.accessibilityIdentifier("quickRecording.markCue").disabled(!recorder.canPause)
                    Spacer()
                    Button("Stop Recording") { recorder.stop() }.accessibilityIdentifier("quickRecording.stop").disabled(!recorder.canStop)
                }
            } else {
                if let take = recorder.recentWarningTake {
                    Button("Review Recording Warnings", systemImage: "exclamationmark.triangle") { warningTake = take }
                        .accessibilityIdentifier("quickRecording.reviewWarnings")
                        .helpTag("Open the latest take’s recording history with its warnings selected.")
                }
                HStack(spacing: 8) {
                    Button("Recording Presets…", action: managePresets).accessibilityIdentifier("quickRecording.managePresets")
                    Button("Open Latest Take", action: openLatest)
                        .accessibilityIdentifier("quickRecording.openLatest").disabled(recorder.openingLatest)
                    Spacer()
                    Button(scheduled ? "Schedule" : trigger == .immediate ? "Quick Record" : "Arm Input") {
                        guard let preset else { record(); return }
                        // Only this explicit action uses the window's one-shot settings.
                        if recorder.start(preset, plan: plan) != nil {
                            scheduled = false
                            limited = false
                            trigger = .immediate
                        }
                    }.accessibilityIdentifier("quickRecording.record").disabled(!canRecord())
                }
            }
        }
        .padding(20).frame(width: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .defaultAppStorage(recorder.defaults)
        .shortcutScope("Quick Recording")
        .onDisappear { clearPlan() }
        .onChange(of: preset?.id) { clearPlan() }
        .sheet(item: $warningTake) { RecordingHistorySheet(take: $0, filter: .warning) }
    }

    private func clearPlan() {
        scheduled = false
        limited = false
        trigger = .immediate
        level = "-36"
        history = "2"
        duration = "60"
        start = Date.now.addingTimeInterval(3600)
    }

}
