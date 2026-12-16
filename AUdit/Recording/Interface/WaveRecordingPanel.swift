import AppKit
import SwiftUI

@MainActor
enum WaveRecordingPanel {
    private static var current: WaveCapturePanel? {
        (NSApp.keyWindow as? WaveCapturePanel) ?? (NSApp.mainWindow?.attachedSheet as? WaveCapturePanel)
    }

    static func model(for document: NSDocument) -> WaveRecorderModel? {
        document.windowControllers.lazy.compactMap { ($0.window?.attachedSheet as? WaveCapturePanel)?.model }.first
    }

    static func canHandle(_ command: EditorCommand) -> Bool {
        guard let model = current?.model else { return false }
        return model.active || (command == .stopRecording && model.starting)
    }

    @discardableResult static func handle(_ command: EditorCommand) -> Bool {
        guard let model = current?.model, canHandle(command) else { return false }
        switch command {
        case .pauseRecording: Task { await model.togglePause() }
        case .stopRecording: if model.starting { model.cancel() } else { Task { await model.stop() } }
        default: return false
        }
        return true
    }

    static func show(for editor: EditorSession, withinSelection: Bool = false) {
        guard let parent = NSApp.mainWindow, parent.attachedSheet == nil, !withinSelection || !editor.selection.isEmpty else { return }
        editor.halt()
        // Remember the playhead and waveform revision at the start of the operation so completion
        // can place audio against the intended edit state.
        let anchor = editor.position, revision = editor.waveformRevision
        let target = withinSelection ? editor.selection : nil, channels = editor.selectedChannels
        let panel = WaveCapturePanel()
        panel.title = withinSelection ? "Record in Selection" : "Record Audio"
        let duration = target.map { Double($0.count) / editor.clip.sampleRate }
        var placed = false
        let model = WaveRecorderModel(sampleRate: editor.clip.sampleRate, maximumDuration: duration, startFrame: target?.lowerBound ?? anchor, leadIn: editor.clip,
                                      defaults: editor.defaults, speech: editor.speech) { [weak panel, weak parent, weak editor] take in
            let history = panel?.model?.history, advance = panel?.model?.timingCorrection ?? 0
            guard let take else {
                if let panel, let parent { parent.endSheet(panel) }
                return
            }
            placed = false
            guard let editor, editor.waveformRevision == revision else { return }
            let attach: (Range<Int>) -> Void = { [weak editor] bounds in
                placed = true
                guard let editor else { return }
                editor.storeRecordingWarnings(history, at: bounds.lowerBound, advance: advance, in: bounds)
                guard let history else { return }
                let rows = history.landmarks(at: bounds.lowerBound, advance: advance, in: bounds, rate: editor.clip.sampleRate)
                AnalysisWindows.importRecording(rows, waveform: editor)
            }
            if let target { editor.record(take, into: target, channels: channels, didRecord: attach) }
            else { editor.insertRecording(take, at: anchor, didRecord: attach) }
        }
        model.reportWarning = { [weak editor] in editor?.warn($0) }
        model.waitForEdit = { [weak panel, weak parent, weak editor] in
            await editor?.awaitRecordingEdit()
            guard placed else { return false }
            if let panel, let parent { parent.endSheet(panel) }
            return true
        }
        panel.model = model
        panel.styleMask = [.titled, .resizable]
        let sizes = SheetDimensions(compact: .init(width: 460, height: duration == nil ? 282 : 310),
                                    expanded: .init(width: 460, height: duration == nil ? 514 : 542))
        let view = WaveRecorder(model: model, resize: { [weak panel] in sizes.resize(panel, expanded: $0) })
        panel.contentViewController = ShortcutSurface.hosting(view, sizing: [])
        panel.contentMinSize = .init(width: 420, height: 270)
        panel.setContentSize(sizes.compact)
        let previous = parent.firstResponder
        parent.beginSheet(panel) { [weak previous, weak parent] _ in
            guard let parent, let previous, (previous as? NSView)?.window === parent else { return }
            parent.makeFirstResponder(previous)
        }
    }
}

private final class WaveCapturePanel: NSPanel {
    weak var model: WaveRecorderModel?

    private func capture(_ event: NSEvent) -> Bool {
        guard !(firstResponder is NSTextView), let command = ShortcutStore.shared.command(for: event),
              command == .pauseRecording || command == .stopRecording else { return false }
        return event.isARepeat || WaveRecordingPanel.handle(command)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        capture(event) || super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if !capture(event) { super.keyDown(with: event) }
    }
}

struct WaveRecorder: View {
    let model: WaveRecorderModel
    @State private var route: RecordingRoute?

    private let inventory: RecordingPathInventory?
    private let didLoad: () -> Void
    private let resize: (Bool) -> Void

    init(model: WaveRecorderModel, inventory: RecordingPathInventory? = nil,
         resize: @escaping (Bool) -> Void = { _ in }, didLoad: @escaping () -> Void = {}) {
        self.resize = resize
        self.didLoad = didLoad
        self.model = model
        self.inventory = inventory
        _route = State(initialValue: RecordingPreferences.route(in: model.defaults))
    }

    @State private var check = RecordingLevelCheck()
    @State private var expanded = false
    @State private var monitor = false
    @State private var choices = [InputChoice]()
    @State private var refresh = UUID()

    private var scope: String { model.maximumDuration == nil ? "Record Audio" : "Record in Selection" }

    private var canStart: Bool {
        guard !model.busy, let route, route.validConfiguration,
              let resolved = try? EquipmentRole.resolved(route, defaults: model.defaults) else { return false }
        return choices.contains { resolved.isAvailable(in: $0) }
    }

    private func startCheck() {
        guard canStart, let route else { return }
        check.start([ArmedInput(track: UUID(), route: route, monitors: monitor && route.source.isHardware)], rate: model.sampleRate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let limit = model.maximumDuration {
                        LabeledContent("Maximum duration", value: Duration.seconds(limit).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3))))
                    }
                    if model.active || model.starting || model.finishing {
                        activeControls
                    } else {
                        setup
                    }
                    if let error = model.error ?? check.error {
                        Text(error).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            Divider()
            actions
        }
        .padding(14).frame(minWidth: 420, minHeight: 254)
        .defaultAppStorage(model.defaults)
        .shortcutScope(scope)
        .task(id: refresh) { await load() }
        .onChange(of: expanded) { resize(expanded) }
        .task(id: model.active) {
            while model.active && !Task.isCancelled {
                await model.update()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear { check.stop(); model.releaseResources() }
    }

    @ViewBuilder private var activeControls: some View {
        if let source = model.activeSource { LabeledContent("Input", value: source) }
        if model.starting { RecordingLeadInView(schedule: model.cueSchedule) }
        if model.finishing { ProgressView("Finishing recording…").controlSize(.small) }
        if model.active {
            RecordingInputPeakView(peak: model.peak, meters: model.meters)
            if model.paused { Text("Paused").font(.headline) }
            RecordingHealthView(readings: model.meters.current)
            RecordingInputWarningsView(warnings: model.liveWarnings)
            if let caption = model.liveCaption {
                LiveRecordingCaptionView(text: caption) { Task { await model.markCue() } }
            }
            if let route { path(route, active: model.meters.current) }
        }
    }

    private func path(_ route: RecordingRoute, active: RecordingReadings?) -> some View {
        RecordingPathView(targets: [.init(name: model.maximumDuration == nil ? "Insert" : "Selection",
                                          route: route, monitor: monitor && route.source.isHardware)],
                          rate: model.sampleRate, defaults: model.defaults,
                          active: active, preview: inventory, check: check, canCheckInput: canStart, checkSetup: startCheck)
    }

    @ViewBuilder private var setup: some View {
        let stereo = ShortcutTarget(kind: "control", context: scope, name: "Record stereo pair", action: "Activate")
        RecordingInputFields(route: $route, choices: choices)
            .disabled(check.running)
            .onChange(of: route) { before, after in
                if before?.source != after?.source { monitor = false }
                model.error = nil
            }
            // Preserve the old toggle binding even though the channel
            // picker now carries both channel count and starting channel.
            .shortcutAction(stereo, enabled: !check.running && canTogglePair) {
                guard var selected = route, canTogglePair else { return }
                selected.channels = selected.channels == 2 ? 1 : 2
                route = selected
            }
        RecordingSetupLevel(check: check, enabled: canStart, start: startCheck)
        if let route { path(route, active: check.running ? check.meters.current : nil) }
        RecordingSetupOptions(expanded: $expanded, scope: scope, monitor: route?.source.isHardware == true ? $monitor : nil) {
            check.stop()
            model.cancel()
            ApplicationActions.run(.showQuickRecording)
        }
        .disabled(check.running)
    }

    private var canTogglePair: Bool {
        guard let route, let choice = choices.first(where: { $0.id == route.source }) else { return false }
        return route.firstChannel >= 0 && route.firstChannel < choice.channels - 1
    }

    private var actions: some View {
        HStack {
            if !model.active && !model.busy {
                Button("Refresh Inputs") { refresh = UUID() }
                    .accessibilityIdentifier("recordSetup.refresh").disabled(check.running)
            }
            Spacer()
            if model.active {
                Button(model.paused ? "Resume" : "Pause") { Task { await model.togglePause() } }
                    .accessibilityIdentifier("recording.pauseResume")
                Button(model.maximumDuration == nil ? "Stop and Insert" : "Stop and Replace") { Task { await model.stop() } }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel") { check.stop(); model.cancel() }.disabled(!model.canCancel).keyboardShortcut(.cancelAction)
                Button("Start Recording") {
                    guard canStart, let route else { return }
                    let stopped = check.stop()
                    Task { await model.start(route: route, monitor: monitor, afterCheck: stopped) }
                }.disabled(!canStart).keyboardShortcut(.defaultAction)
                    .helpTag(model.maximumDuration == nil
                             ? "Insert the take at the playhead when recording stops."
                             : "Replace the selection up to its end or the point where you stop recording.")
            }
        }
    }

    private func load() async {
        guard model.canCancel, !model.starting else { return }
        do {
            let hardware: [InputChoice]
            if let inventory { hardware = inventory.inputs }
            else { hardware = try await RecordingRouteFields.inventory().0 }
            try Task.checkCancellation()
            choices = EquipmentRole.inputChoices(model.defaults) + hardware.filter { $0.channels > 0 }
            if route != nil {
                if !canStart { model.error = "Reconnect the saved input or choose available channels." }
                else { model.error = nil }
            } else if let source = hardware.first(where: { $0.channels > 0 }) {
                // Keep the waveform recorder's existing Mac audio default.
                // A dictation microphone or equipment role is not a fallback.
                route = RecordingRoute(source: source.id, firstChannel: 0, channels: 1)
            } else { model.error = "Connect an input and choose Refresh Inputs." }
            didLoad()
        } catch is CancellationError {} catch { model.error = error.localizedDescription }
    }
}
