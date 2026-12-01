import SwiftUI

struct SoundSearchSheet: View {
    let session: EditorSession
    let mode: NavigationDialog
    @State private var seconds: Double
    @AppStorage("searchThresholdDB") private var threshold = -40.0
    @AppStorage("automaticCueGap") private var gap = 0.5
    @Environment(\.dismiss) private var dismiss

    init(session: EditorSession, mode: NavigationDialog) {
        self.session = session
        self.mode = mode
        let duration = SignalGeneratorValues(.silence, defaults: session.defaults).duration
        _seconds = State(initialValue: duration > 0 && duration <= 86_400 ? duration : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if mode == .silence {
                TextField("Duration in seconds", value: $seconds, format: .number)
            } else {
                TextField("Audio threshold (dBFS)", value: $threshold, format: .number)
                if mode == .autoCues {
                    TextField("Minimum silence between markers (seconds)", value: $gap, format: .number)
                        .accessibilityIdentifier("Minimum silence between cues (seconds)")
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .silence ? "Insert" : mode == .autoCues ? "Add Markers" : "Find") {
                    if mode == .silence { session.insertSilence(seconds: seconds) }
                    else { session.findPassages(threshold: threshold, quiet: mode == .autoCues ? gap : 0, addCues: mode == .autoCues) }
                    dismiss()
                }.accessibilityIdentifier(mode == .silence ? "Insert" : mode == .autoCues ? "Add Cues" : "Find")
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(20).frame(minWidth: 330)
            .shortcutScope(mode == .autoCues ? "Add Cues at Audio Onsets in Selection" : title)
    }

    // Check that the current numeric values can be used by the requested search before
    // enabling it.
    private var valid: Bool {
        if mode == .silence { return !session.isBusy && seconds.isFinite && seconds * session.clip.sampleRate >= 0.5 && seconds <= 86_400 }
        return (-150...0).contains(threshold) && (mode != .autoCues || (0.001...3600).contains(gap))
    }

    private var title: String {
        switch mode {
        case .silence: "Insert Silence at Playhead"
        case .autoCues: "Add Markers at Audio Onsets in Selection"
        default: "Find Audio from Playhead"
        }
    }
}
