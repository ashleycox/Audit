import SwiftUI

/// A single channel choice carries both the offset and the channel count.
/// Projects also support wider channel spans than the waveform recorder.
struct RecordingInputFields: View {
    @Binding var route: RecordingRoute?
    let choices: [InputChoice]
    var width = 1
    var allowsMultichannel = false
    // Settings can show other input pickers at the same time. Distinguish
    // these four without renaming existing controls in the recording sheet.
    var projectDefaults = false

    static func summary(_ route: RecordingRoute?, choices: [InputChoice]) -> String {
        guard let route else { return "No input" }
        guard let choice = choices.first(where: { $0.id == route.source }) else { return "Unavailable input" }
        guard route.isAvailable(in: choice) else { return "Unavailable channels" }
        return choice.name + " · " + channels(route)
    }

    static func channels(_ route: RecordingRoute) -> String {
        let start = route.firstChannel + 1
        if route.channels == 1 { return "Mono \(start)" }
        let span = "\(start)–\(route.firstChannel + route.channels)"
        return route.channels == 2 ? "Stereo \(span)" : "Channels \(span)"
    }

    private var selected: InputChoice? { choices.first { $0.id == route?.source } }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Text("Input").accessibilityHidden(true)
                Picker("Input", selection: Binding(get: { route?.source }, set: { source in
                    let count = choices.first { $0.id == source }?.channels ?? 1
                    route = source.map { RecordingRoute(source: $0, firstChannel: 0, channels: min(count, width)) }
                })) {
                    Text("Choose an input").tag(Optional<CaptureSource>.none)
                    if let current = route, selected == nil { Text("Unavailable input").tag(Optional(current.source)) }
                    ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                }
                // A hidden picker label remains its accessible name.
                // Reapplying it makes AppKit announce it twice.
                .labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.source" : "Input")
            }
            GridRow {
                Text("Channels").accessibilityHidden(true)
                Picker("Channels", selection: $route) {
                    if let selected {
                        if let current = route, !current.isAvailable(in: selected) {
                            Text("Unavailable channels").tag(Optional(current))
                        }
                        ForEach(0..<selected.channels, id: \.self) { start in
                            choice(selected, start: start, count: 1)
                        }
                        if selected.channels > 1 {
                            Divider()
                            ForEach(0..<(selected.channels - 1), id: \.self) { start in
                                choice(selected, start: start, count: 2)
                            }
                        }
                        if allowsMultichannel, selected.channels > 2 {
                            Divider()
                            if let route, route.channels > 2, route.isAvailable(in: selected) {
                                Text(Self.channels(route)).tag(Optional(route))
                            } else {
                                Text("Multiple channels").tag(Optional(RecordingRoute(source: selected.id, firstChannel: 0, channels: 3)))
                            }
                        }
                    } else { Text("Choose an input first").tag(route) }
                }
                .labelsHidden()
                // The original First channel binding still opens this picker.
                .accessibilityIdentifier(projectDefaults ? "recordSetup.project.channels" : "First channel").disabled(selected == nil)
            }
            if allowsMultichannel, let selected, let route, route.channels > 2, route.isAvailable(in: selected) {
                GridRow {
                    Text("First channel").accessibilityHidden(true)
                    Picker("First channel", selection: Binding(get: { route.firstChannel }, set: {
                        self.route = .init(source: selected.id, firstChannel: $0, channels: min(route.channels, selected.channels - $0))
                    })) {
                        ForEach(0..<(selected.channels - 2), id: \.self) { Text(($0 + 1).formatted()).tag($0) }
                    }.labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.first" : "recordSetup.first")
                }
                GridRow {
                    Text("Channel count").accessibilityHidden(true)
                    Picker("Channel count", selection: Binding(get: { route.channels }, set: {
                        self.route = .init(source: selected.id, firstChannel: route.firstChannel, channels: $0)
                    })) {
                        ForEach(3...(selected.channels - route.firstChannel), id: \.self) { Text($0.formatted()).tag($0) }
                    }.labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.count" : "recordSetup.count")
                }
            }
        }
    }

    private func choice(_ source: InputChoice, start: Int, count: Int) -> some View {
        let value = RecordingRoute(source: source.id, firstChannel: start, channels: count)
        return Text(Self.channels(value)).tag(Optional(value))
    }
}

/// A line check is opt-in. Never open a microphone, request access or
/// produce level announcements just because the setup sheet appeared.
/// Join the previous capture before a new check or a take claims its device.
@MainActor @Observable
final class RecordingLevelCheck {
    private(set) var meters = RecordingMeters()
    private(set) var error: String?
    private(set) var running = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ inputs: [ArmedInput], rate: Double, project: TimelineSession? = nil, plan: ProjectRecordingPlan? = nil) {
        guard !running, !inputs.isEmpty else { return }
        let previous = task
        running = true
        error = nil
        meters = RecordingMeters()
        let domain = project?.preferences?.domain
        let mix = MonitorMix(sampleRate: rate, gainDB: project?.project.masterGainDB ?? 0,
                             inserts: project?.project.masterInserts ?? [])
        task = Task { [weak self, weak project] in
            await previous?.value
            guard !Task.isCancelled else { return }
            let capture = RecordingSession()
            do {
                try await capture.start(inputs, projectRate: rate, at: 0, checking: true, mix: mix,
                                        projectDomain: domain, projectPlan: plan)
                while !Task.isCancelled, self != nil {
                    let progress = await capture.progress()
                    let readings = await capture.meterReadings()
                    try Task.checkCancellation()
                    if let readings { self?.meters.update(readings) }
                    if progress.failed {
                        self?.error = readings?.interruption ?? "The input stopped delivering audio."
                        break
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    if let changed = error as? ProjectRecordingPlan.ChangedInputs { project?.applyInputChange(changed) }
                    self?.error = error.localizedDescription
                }
            }
            await capture.discardActiveResources()
            if !Task.isCancelled { self?.running = false }
        }
    }

    @discardableResult func stop() -> Task<Void, Never>? {
        task?.cancel()
        running = false
        return task
    }
}

struct RecordingSetupLevel: View {
    let check: RecordingLevelCheck
    let enabled: Bool
    let start: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RecordingInputPeakView(peak: 0, meters: check.running ? check.meters : RecordingMeters())
            Button(check.running ? "Finish Input Check" : "Check Input") {
                if check.running { check.stop() } else { start() }
            }
            .disabled(!enabled && !check.running)
            .accessibilityIdentifier("recordSetup.check")
            .helpTag("Read the recording level without saving a take.")
            .fixedSize()
        }
    }
}

/// These controls edit the same preference domain as Recording settings.
/// Count-in and split values are intentionally separate from one-take input
/// choices, and follow project inheritance in the project setup sheet.
struct RecordingSetupOptions: View {
    @Binding var expanded: Bool
    var scope = "Record Audio"
    var project = false
    var monitor: Binding<Bool>?
    let quickRecording: () -> Void
    @AppStorage("takeSplitRule") private var split = TakeFilePolicy.Rule.single
    @AppStorage("recordCountIn") private var beats = 0
    @AppStorage("recordTempo") private var tempo = 120
    @AppStorage("recordPreRoll") private var preRoll = 0.0
    @AppStorage(RecordingLeadIn.countdownKey) private var countdown = true
    @AppStorage(RecordingWarningOptions.showLiveKey) private var warnings = true

    var body: some View {
        RecordingOptionsDisclosure(expanded: $expanded) {
            if let monitor {
                Toggle("Monitor input", isOn: monitor).accessibilityIdentifier("recordSetup.monitor")
                if monitor.wrappedValue {
                    Text("Use headphones to avoid feedback.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Text(project ? "These defaults apply to this project." : "These defaults apply to later recordings on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
            Stepper("Count-in: \(beats) beats", value: $beats, in: 0...16)
                .accessibilityIdentifier("recordSetup.beats")
            if beats > 0 {
                Stepper("Tempo: \(tempo) beats per minute", value: $tempo, in: 20...300)
                    .accessibilityIdentifier("recordSetup.tempo")
            }
            Stepper("Pre-roll: \(preRoll.formatted()) seconds", value: $preRoll, in: 0...30, step: 0.1)
                .accessibilityIdentifier("recordSetup.preRoll")
            Toggle("Show countdown", isOn: $countdown).accessibilityIdentifier("recordSetup.countdown")
            Toggle("Show live input warnings", isOn: $warnings).accessibilityIdentifier("recordSetup.warnings")
            RecordingSplitFields()
            Button("Quick Recording…", action: quickRecording).accessibilityIdentifier("recordSetup.quick")
                .helpTag("Close setup and open Quick Recording for scheduled or triggered takes.")
        }
        .revealShortcuts(RecordingShortcutCatalogue.availableOptions(scope: scope, split: split, beats: beats,
                                                                      monitor: monitor != nil), whenExpanded: $expanded)
    }
}

struct RecordingOptionsDisclosure<Content: View>: View {
    @Binding var expanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded.toggle()
            } label: {
                Label("Recording Options", systemImage: expanded ? "chevron.down" : "chevron.right")
                    .fontWeight(.medium)
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("recordSetup.options")
            if expanded { content() }
        }
    }
}

struct RecordingSplitFields: View {
    @AppStorage("takeSplitRule") private var rule = TakeFilePolicy.Rule.single
    @AppStorage("takeSplitSeconds") private var seconds = 3600
    @AppStorage("takeSplitMB") private var megabytes = 1000

    var body: some View {
        Picker("Split take files", selection: $rule) {
            ForEach(TakeFilePolicy.Rule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("recordSetup.split")
        switch rule {
        case .single: EmptyView()
        case .seconds:
            TextField("Seconds per part", value: $seconds, format: .number)
                .shortcutField("recordSetup.seconds")
                .onSubmit { seconds = min(604_800, max(1, seconds)) }
        case .megabytes:
            TextField("Maximum MB per part", value: $megabytes, format: .number)
                .shortcutField("recordSetup.megabytes")
                .onSubmit { megabytes = min(1_000_000, max(1, megabytes)) }
        }
    }
}
