import SwiftUI

struct GeneratorSheet: View {
    let session: EditorSession
    let action: GeneratorAction
    @Environment(\.dismiss) private var dismiss
    @State private var values: SignalGeneratorValues

    init(session: EditorSession, action: GeneratorAction) {
        self.session = session
        self.action = action
        _values = State(initialValue: SignalGeneratorValues(action.isTone ? .tone : .noise, defaults: session.defaults,
                                                             sampleRate: session.clip.sampleRate))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(action.title).font(.headline).accessibilityAddTraits(.isHeader)
                let at = action.replacesSelection ? session.selection.lowerBound : session.position
                let time = EditorTime.string(frame: at, rate: session.clip.sampleRate)
                Text("\(session.channelSummary) · \(action.replacesSelection ? "Selection starts" : "Insert") at \(time)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Form {
                if action.replacesSelection {
                    LabeledContent("Selection length", value: "\(session.selection.count.formatted()) frames")
                }
                SignalGeneratorFields(values: $values, sampleRate: session.clip.sampleRate,
                                      showsDuration: !action.replacesSelection, showsChannelSignals: session.selectedChannels.count > 1)
            }
            if let validationError {
                Text(validationError).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action.replacesSelection ? "Replace" : "Insert") {
                    // Check both the generation parameters and the editor's availability at
                    // confirmation. A presented sheet can outlive the conditions that
                    // initially allowed it to open.
                    guard validationError == nil, !session.isBusy else { return }
                    let signal: GeneratedSignal = action.isTone ? .tone(values.tone) : .noise(values.noise)
                    let frames = Int(exactly: (values.duration * session.clip.sampleRate).rounded()) ?? 0
                    session.generate(signal, action: action, insertionFrames: frames)
                    dismiss()
                }
                .accessibilityIdentifier("generator.apply")
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil || session.isBusy)
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .shortcutScope(action.title)
    }

    private var validationError: String? {
        if action.replacesSelection && session.selection.isEmpty { return "Select at least one sample frame." }
        return values.validationError(sampleRate: session.clip.sampleRate, checkDuration: !action.replacesSelection)
    }
}
