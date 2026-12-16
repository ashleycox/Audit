import SwiftUI

struct CrossfadeSheet: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var duration: Double
    @State private var prepend = false
    @State private var equalPower = true
    @State private var previewTask: Task<Void, Never>?
    @State private var previewAudio = AudioTransport()
    @State private var previewing = false
    @State private var previewError: String?

    init(session: EditorSession) {
        self.session = session
        _previewAudio = State(initialValue: AudioTransport(defaults: session.defaults))
        let selectedDuration = Double(session.selection.count) / session.clip.sampleRate
        let clipboardDuration = EditorSession.clipboard.map { Double($0.frameCount) / $0.sampleRate } ?? 0
        let preferences = FadeDefaults(defaults: session.defaults)
        _equalPower = State(initialValue: preferences.clipboardPower)
        _duration = State(initialValue: preferences.shorten ? min(preferences.clipboardOverlap, selectedDuration, clipboardDuration)
                                                           : preferences.clipboardOverlap)
    }

    private var limit: Double {
        let selected = Double(session.selection.count) / session.clip.sampleRate
        return min(selected, EditorSession.clipboard.map { Double($0.frameCount) / $0.sampleRate } ?? 0)
    }

    private var valid: Bool {
        EditorSession.clipboard != nil && duration.isFinite && duration >= 0 && duration <= limit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Crossfade Clipboard").font(.headline)
            Form {
                Picker("Clipboard placement", selection: $prepend) {
                    Text("After selection").tag(false); Text("Before selection").tag(true)
                }
                TextField("Overlap in seconds", value: $duration, format: .number.precision(.fractionLength(0...6)))
                Picker("Fade curve", selection: $equalPower) {
                    Text("Equal power").tag(true); Text("Equal gain").tag(false)
                }
            }
            if !valid {
                Text("Enter an overlap from 0 to \(limit.formatted(.number.precision(.fractionLength(0...9)))) seconds.")
            } else if duration == limit, FadeDefaults(defaults: session.defaults).clipboardOverlap > limit {
                Text("Overlap shortened to fit the selection and clipboard.").foregroundStyle(.secondary)
            }
            if let previewError { Text(previewError).foregroundStyle(.red) }
            HStack {
                Button(previewing ? "Stop Preview" : "Preview") {
                    if previewing { stopPreview() } else { preview() }
                }.accessibilityIdentifier("crossfade.preview").disabled(!valid && !previewing)
                Spacer()
                Button("Cancel") { stopPreview(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let clip = EditorSession.clipboard, duration.isFinite, duration >= 0, duration <= limit else { return }
                    stopPreview()
                    let channels = session.selectedChannels, total = session.clip.channelCount
                    let rate = session.clip.sampleRate, seconds = duration, before = prepend, curve = equalPower
                    session.process(name: "Crossfade") { original in
                        try await ChannelEditing.crossfade(original, clipboard: clip, seconds: seconds, rate: rate,
                                                          channels: channels, sourceCount: total, before: before, equalPower: curve)
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
        }.padding(20).frame(width: 410).shortcutScope("Crossfade")
        .onChange(of: duration) { stopPreview() }
        .onChange(of: prepend) { stopPreview() }
        .onChange(of: equalPower) { stopPreview() }
        .onDisappear { stopPreview() }
    }

    // Cancel any render and stop the independent preview transport. The crossfade edit is
    // applied only by the confirmation action.
    private func stopPreview() {
        previewTask?.cancel()
        previewAudio.stop()
        previewing = false
    }

    private func preview() {
        // Capture the clipboard at the start of the preview. The preview task can suspend
        // while the render runs.
        guard valid, let clipboard = EditorSession.clipboard else { return }
        stopPreview()
        session.halt()
        let channels = session.selectedChannels, count = session.clip.channelCount
        let rate = session.clip.sampleRate, seconds = duration, before = prepend, curve = equalPower
        let source = session.clip.sliced(session.selection)
        let context = AuditionContext(.clipboard, session.defaults)
        func excerpt(_ clip: AudioClip, tail: Bool) -> AudioClip {
            let padding = tail ? context.leadIn : context.leadOut
            let frames = Int(min(Double(clip.frameCount), ((seconds + padding) * clip.sampleRate).rounded(.up)))
            return clip.sliced(tail ? (clip.frameCount - frames)..<clip.frameCount : 0..<frames)
        }
        let outgoing = excerpt(source, tail: !before), incoming = excerpt(clipboard, tail: before)
        previewing = true
        previewError = nil
        previewTask = Task {
            do {
                let input = try await ChannelEditing.selected(outgoing, channels: channels)
                let output = try await ChannelEditing.crossfade(input, clipboard: incoming, seconds: seconds, rate: rate,
                                                               channels: channels, sourceCount: count, before: before, equalPower: curve)
                let routed = try await ChannelEditing.audition(output, channels: channels, sourceCount: count)
                try Task.checkCancellation()
                let sequence = try context.sequence(for: 0..<routed.frameCount, rate: routed.sampleRate)
                try previewAudio.start(routed, at: 0, rate: 1, until: routed.frameCount, sequence: sequence)
                while previewAudio.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                previewing = false
            } catch is CancellationError {} catch {
                if !Task.isCancelled { previewError = error.localizedDescription; previewing = false }
            }
        }
    }
}
