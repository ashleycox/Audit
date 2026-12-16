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
        let model = WaveRecorderModel(sampleRate: editor.clip.sampleRate, maximumDuration: duration, startFrame: target?.lowerBound ?? anchor, leadIn: editor.clip.sliced(RecordingLeadIn(defaults: editor.defaults).range(before: target?.lowerBound ?? anchor, rate: editor.clip.sampleRate)),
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
        model.waitForEdit = { [weak panel, weak parent, weak editor] in
            await editor?.awaitRecordingEdit()
            guard placed else { return false }
            if let panel, let parent { parent.endSheet(panel) }
            return true
        }
        panel.model = model
        panel.contentViewController = ShortcutSurface.hosting(WaveRecorder(model: model))
        parent.beginSheet(panel)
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

    init(model: WaveRecorderModel, inventory: RecordingPathInventory? = nil, didLoad: @escaping () -> Void = {}) {
        self.didLoad = didLoad
        self.model = model
        self.inventory = inventory
        _route = State(initialValue: RecordingPreferences.route(in: model.defaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.maximumDuration == nil ? "Record Audio" : "Record in Selection").font(.title2.bold())
            if let limit = model.maximumDuration {
                LabeledContent("Maximum duration", value: Duration.seconds(limit).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3))))
            }
            RecordingRouteFields(route: $route, error: Binding(get: { model.error }, set: { model.error = $0 }), loadSources: {
                if let inventory { return (inventory.inputs, inventory.inputs.first?.id) }
                return try await RecordingRouteFields.inventory()
            }, didLoad: didLoad)
                .disabled(model.busy || model.active)
            if let route {
                RecordingPathView(targets: [.init(name: model.maximumDuration == nil ? "Insert" : "Selection", route: route)],
                                  rate: model.sampleRate, defaults: model.defaults,
                                  active: model.active ? model.meters.current : nil, preview: inventory)
            }
            if model.starting { RecordingLeadInView(schedule: model.cueSchedule) }
            if model.active {
                RecordingInputPeakView(peak: model.peak, meters: model.meters)
                if model.paused { Text("Paused").font(.headline) }
                RecordingHealthView(readings: model.meters.current)
                RecordingInputWarningsView(warnings: model.liveWarnings)
            }
            if model.active, let caption = model.liveCaption {
                LiveRecordingCaptionView(text: caption) { Task { await model.markCue() } }
            }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                if model.active {
                    Button(model.paused ? "Resume" : "Pause") { Task { await model.togglePause() } }
                        .accessibilityIdentifier("recording.pauseResume")
                    Button(model.maximumDuration == nil ? "Stop and Insert" : "Stop and Replace") { Task { await model.stop() } }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { model.cancel() }.disabled(!model.canCancel).keyboardShortcut(.cancelAction)
                    Button("Start Recording") {
                        guard let route else { return }
                        Task { await model.start(route: route) }
                    }.disabled(route == nil || model.busy).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24).frame(minWidth: 420)
        .defaultAppStorage(model.defaults)
        .task(id: model.active) {
            while model.active && !Task.isCancelled {
                await model.update()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear { model.releaseResources() }
    }
}
