import SwiftUI

struct QuickRecordingView: View {
    let recorder: QuickRecorder
    let record: () -> Void
    let openLatest: () -> Void
    let managePresets: () -> Void
    let canRecord: () -> Bool
    @AppStorage private var savedLibrary: Data?
    @State private var warningTake: RecoverableTake?

    init(recorder: QuickRecorder, record: @escaping () -> Void, openLatest: @escaping () -> Void,
         managePresets: @escaping () -> Void, canRecord: @escaping () -> Bool = { true }) {
        self.recorder = recorder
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
            if let source = recorder.source, recorder.active { LabeledContent("Input", value: source) }
            LabeledContent("Status", value: recorder.phase.rawValue)
            if recorder.active {
                LabeledContent("Recorded time", value: recorder.duration).monospacedDigit()
                RecordingInputPeakView(peak: recorder.peak)
                RecordingInputWarningsView(warnings: recorder.liveWarnings)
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
                    Button("Quick Record", action: record).accessibilityIdentifier("quickRecording.record").disabled(!canRecord())
                }
            }
        }
        .padding(20).frame(width: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .defaultAppStorage(recorder.defaults)
        .shortcutScope("Quick Recording")
        .sheet(item: $warningTake) { RecordingHistorySheet(take: $0, filter: .warning) }
    }
}
