import SwiftUI

struct SpectrogramInspector: View {
    private static let scope = "Inspect Spectrogram"
    private static let frameID = "spectrogramInspector.frame"
    private static let frequencyID = "spectrogramInspector.frequency"
    private static let closeID = "spectrogramInspector.close"
    private static let showID = "spectrogramInspector.showPoint"

    static let shortcutTargets: Set<ShortcutTarget> = Set([
        (frameID, "Sample frame", "Focus"),
        (frequencyID, "Frequency (Hz)", "Focus"),
        (closeID, "Close", "Activate"),
        (showID, "Show Point", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    let session: EditorSession
    let clip: AudioClip
    let channel: Int
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusFrame: Bool
    @State private var frame: String
    @State private var frequency: String
    @State private var measured: (SpectrogramProbe, SpectrogramMeasurement)?
    @State private var failed: SpectrogramProbe?

    init(session: EditorSession) {
        self.session = session
        clip = session.clip
        channel = session.spectrogramChannel
        let axis = SpectrogramFrequencyAxis(rate: clip.sampleRate, options: SpectrogramOptions(session.defaults))
        let initial = session.spectrogramProbe
        _frame = State(initialValue: String(initial?.frame ?? max(0, min(session.position, clip.frameCount - 1))))
        _frequency = State(initialValue: (initial?.frequency ?? min(axis.maximum, 1000)).formatted(
            .number.grouping(.never).precision(.fractionLength(0...6))))
    }

    private var probe: SpectrogramProbe? {
        // Probe positions refer to actual samples, so the exclusive end of the document
        // cannot be measured as a frame.
        guard let value = Int(frame), (0..<clip.frameCount).contains(value),
              let hertz = try? Double(frequency, format: .number.grouping(.never), lenient: false),
              hertz.isFinite, (0...(clip.sampleRate / 2)).contains(hertz) else { return nil }
        return SpectrogramProbe(frame: value, frequency: hertz)
    }

    var body: some View {
        let probe = probe
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
            Form {
                LabeledContent("Channel", value: "\(channel + 1)")
                TextField("Sample frame", text: $frame)
                    .accessibilityIdentifier(Self.frameID)
                    .focused($focusFrame)
                TextField("Frequency (Hz)", text: $frequency)
                    .accessibilityIdentifier(Self.frequencyID)
                if let probe {
                    reading("Time", value: EditorTime.spoken(probe.frame, rate: clip.sampleRate, units: "seconds", precision: 6))
                    if let measured, measured.0 == probe {
                        let result = measured.1
                        reading("Measured frequency", value: result.frequency.formatted(.number.precision(.fractionLength(0...2))) + " Hz")
                        reading("Level", value: result.level.formatted(.number.precision(.fractionLength(1))) + " dBFS")
                    } else {
                        Text(failed == probe ? "This point could not be measured." : "Measuring…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Enter a frame inside the sound and a frequency between 0 and \((clip.sampleRate / 2).formatted()) Hz.")
                        .foregroundStyle(.secondary)
                }
            }
            let options = SpectrogramOptions(session.defaults)
            let axis = SpectrogramFrequencyAxis(rate: clip.sampleRate, options: options)
            Text(options.resolution(rate: clip.sampleRate)).font(.callout).foregroundStyle(.secondary)
            if axis.adjusted {
                Text("Frequency limits adjusted to \(axis.minimum.formatted())–\(axis.maximum.formatted()) Hz.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(Self.closeID)
                Button("Show Point") {
                    guard let probe, session.showSpectrogramPoint(probe, for: clip.sampleIdentity) else { return }
                    dismiss()
                }
                .disabled(probe == nil || session.clip.sampleIdentity != clip.sampleIdentity || !session.canPerform(.inspectSpectrogram))
                .accessibilityIdentifier(Self.showID)
            }
        }
        .padding(20)
        .frame(width: 390)
        .shortcutScope(Self.scope)
        .onAppear { focusFrame = true }
        // A valid new point starts a new measurement. The result is associated with that
        // probe so editing either field cannot relabel old data.
        .task(id: probe) {
            guard let probe else { return }
            do {
                let result = try await SpectrogramMeasurement.measure(probe, in: clip, channel: channel, options: SpectrogramOptions(session.defaults))
                try Task.checkCancellation()
                measured = (probe, result)
                failed = nil
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failed = probe }
            }
        }
    }

    private func reading(_ label: String, value: String) -> some View {
        LabeledContent(label, value: value)
            .accessibilityRepresentation {
                Text("\(label), \(value)")
            }
    }
}

