import SwiftUI

struct QuickRecordingView: View {
    let recorder: QuickRecorder
    let record: () -> Void
    let openLatest: () -> Void
    let managePresets: () -> Void
    let canRecord: () -> Bool
    var inventory: RecordingPathInventory?
    @AppStorage private var savedLibrary: Data?
    @AppStorage("takeSplitRule") private var split = TakeFilePolicy.Rule.single
    @State private var warningTake: RecoverableTake?
    @State private var trigger = CapturePlan.Trigger.immediate
    @State private var expanded = false
    @State private var scheduled = false
    @State private var start = Date.now.addingTimeInterval(3600)
    @State private var expiredStart: Date?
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

    private func configuration(_ draft: CapturePlan, expired: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Write audio", selection: $trigger) {
                ForEach(CapturePlan.Trigger.allCases, id: \.self) { Text($0.rawValue) }
            }.accessibilityIdentifier("quickRecording.trigger")
            if trigger == .level {
                LabeledContent("Threshold in dBFS") {
                    TextField("Threshold in dBFS", text: $level).labelsHidden().frame(width: 86)
                        .accessibilityIdentifier("quickRecording.level")
                        .accessibilityHint(draft.thresholdProblem ?? "")
                }
                if let issue = draft.thresholdProblem { Label(issue, systemImage: "exclamationmark.triangle") }
            }
            if trigger != .immediate {
                LabeledContent("Keep preceding seconds") {
                    TextField("Keep preceding seconds", text: $history).labelsHidden().frame(width: 86)
                        .accessibilityIdentifier("quickRecording.history")
                        .accessibilityHint(draft.historyProblem ?? "")
                }
                if let issue = draft.historyProblem { Label(issue, systemImage: "exclamationmark.triangle") }
            }
            HStack {
                Toggle("Schedule input", isOn: $scheduled).accessibilityIdentifier("quickRecording.schedule")
                Spacer()
                DatePicker("Start input", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden().disabled(!scheduled).accessibilityIdentifier("quickRecording.date")
            }
            if expired {
                Label("Choose a future start date and time.", systemImage: "exclamationmark.triangle")
            }
            HStack {
                Toggle("Limit take to seconds", isOn: $limited).accessibilityIdentifier("quickRecording.limit")
                Spacer()
                TextField("Maximum seconds", text: $duration).frame(width: 86).disabled(!limited)
                    .accessibilityIdentifier("quickRecording.duration")
                    .accessibilityHint(draft.durationProblem ?? "")
            }
            if let issue = draft.durationProblem { Label(issue, systemImage: "exclamationmark.triangle") }
        }
    }

    init(recorder: QuickRecorder, record: @escaping () -> Void, openLatest: @escaping () -> Void,
         managePresets: @escaping () -> Void, trigger: CapturePlan.Trigger = .immediate,
         inventory: RecordingPathInventory? = nil, canRecord: @escaping () -> Bool = { true }) {
        self.inventory = inventory
        self.recorder = recorder
        _trigger = State(initialValue: trigger)
        _expanded = State(initialValue: trigger != .immediate)
        self.record = record
        self.openLatest = openLatest
        self.managePresets = managePresets
        self.canRecord = canRecord
        _savedLibrary = AppStorage(QuickRecordingPresets.libraryKey, store: recorder.defaults)
    }

    var body: some View {
        let _ = savedLibrary
        let draft = plan
        let expired = draft.start.map { $0 <= .now || $0 == expiredStart } ?? scheduled
        let invalid = expired || draft.thresholdProblem != nil || draft.historyProblem != nil || draft.durationProblem != nil
        // During a take show the preset that actually opened the input. Editing the saved default
        // only changes the next take.
        let preset = recorder.active ? recorder.preset : QuickRecordingPresets(in: recorder.defaults).defaultPreset
        VStack(alignment: .leading, spacing: 12) {
            if recorder.active && recorder.usingMacInput {
                LabeledContent("Input", value: "Mac sound input")
            } else if let preset {
                LabeledContent("Preset", value: preset.name)
            } else {
                Text("Quick Record uses the Mac’s sound input. Choose Recording Presets for another input, a schedule or a trigger.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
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
            if !recorder.active, let preset {
                if !expanded && (scheduled || limited || trigger != .immediate) {
                    Text(planDescription).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                RecordingOptionsDisclosure(expanded: $expanded) {
                    if let suggestion = preset.suggestion {
                        Button("Load Trigger") {
                            trigger = suggestion.trigger
                            level = suggestion.thresholdDB.formatted()
                            history = suggestion.historySeconds.formatted()
                        }
                        .accessibilityIdentifier("quickRecording.loadTrigger")
                        .helpTag("Load the preset’s suggested trigger and preceding audio for this take.")
                    }
                    configuration(draft, expired: expired)
                    RecordingSplitFields()
                }
                .revealShortcuts(optionKeys(suggestion: preset.suggestion != nil), whenExpanded: $expanded)
                if !expanded && invalid {
                    Text("Check the start time, trigger and duration in Recording Options.").foregroundStyle(.red)
                }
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
                    Button("Recording Problems", systemImage: "exclamationmark.triangle") { warningTake = take }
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
                        // A valid time can pass while the editor is idle.
                        // Keep the draft intact if that happens before a click.
                        if let date = draft.start, date <= .now {
                            expiredStart = date
                            return
                        }
                        // Only this explicit action uses the window's one-shot settings.
                        if recorder.start(preset, plan: draft) != nil {
                            scheduled = false
                            limited = false
                            trigger = .immediate
                        }
                    }.accessibilityIdentifier("quickRecording.record").disabled(!canRecord() || (preset != nil && invalid))
                        .helpTag(startHelp)
                }
            }
        }
        .padding(20).frame(width: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .defaultAppStorage(recorder.defaults)
        .shortcutScope("Quick Recording")
        .onDisappear { clearPlan() }
        .onChange(of: preset?.id) { clearPlan() }
        .onChange(of: start) { expiredStart = nil }
        .sheet(item: $warningTake) { RecordingHistorySheet(take: $0, filter: .warning) }
    }

    private var planDescription: String {
        var parts = [trigger.rawValue]
        if scheduled { parts.append(start.formatted(date: .abbreviated, time: .shortened)) }
        if trigger == .level { parts.append(level + " dBFS") }
        if limited { parts.append(duration + " seconds") }
        return parts.joined(separator: " · ")
    }

    private var startHelp: String {
        if scheduled { return "Open the input at the scheduled time and follow the chosen trigger." }
        switch trigger {
        case .immediate: return "Start a separate recording now. Stop to open it as a new sound."
        case .level: return "Wait for the input to reach the threshold or choose Write Now."
        case .manual: return "Open the input and wait for Write Now before saving audio."
        }
    }

    private func optionKeys(suggestion: Bool) -> [ShortcutTarget] {
        var names = ["trigger", "schedule", "limit"]
        if scheduled { names.append("date") }
        if limited { names.append("duration") }
        if trigger == .level { names.append("level") }
        if trigger != .immediate { names.append("history") }
        var keys = RecordingMenuController.shortcutTargets.filter { target in
            names.contains { target.controlName == "quickRecording." + $0 }
        }
        if suggestion {
            keys.insert(.init(kind: "control", context: "Quick Recording", name: "quickRecording.loadTrigger",
                              action: "Activate", label: "Load Trigger"))
        }
        keys.formUnion(RecordingShortcutCatalogue.availableOptions(scope: "Quick Recording", split: split))
        return Array(keys)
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
