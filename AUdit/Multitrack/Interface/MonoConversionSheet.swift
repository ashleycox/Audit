import SwiftUI

struct MonoConversionSheet: View {
    let name: String
    let canPreview: Bool
    let previewAudio: @MainActor () async throws -> AudioClip
    let onConvert: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var transport = AudioTransport()
    @State private var previewTask: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mix \(name) to Mono").font(.headline)
            Text("Left and right are averaged into one channel. Preview the marked passage before converting the whole track.")
                .fixedSize(horizontal: false, vertical: true)
            if let message { Text(message).foregroundStyle(.secondary) }
            HStack {
                Button("Preview") { preview() }.disabled(!canPreview)
                Button("Stop Preview") { stop() }.disabled(previewTask == nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Convert") {
                    stop()
                    onConvert()
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.frame(width: 400).padding(20).shortcutScope("Mix Track to Mono")
        .onDisappear { stop() }
    }

    private func preview() {
        stop()
        message = nil
        previewTask = Task {
            do {
                let audio = try await previewAudio()
                try Task.checkCancellation()
                try transport.start(audio, at: 0, rate: 1, until: audio.frameCount)
                // Keep the preview task alive while the output is running so cancellation and an
                // output interruption can update the sheet state.
                while transport.isRunning {
                    try await Task.sleep(for: .milliseconds(100))
                }
                try Task.checkCancellation()
                if transport.interrupted { message = "The preview output stopped." }
                stop()
            } catch is CancellationError {} catch { message = error.localizedDescription; stop() }
        }
    }

    private func stop() {
        previewTask?.cancel()
        previewTask = nil
        transport.stop()
    }
}
