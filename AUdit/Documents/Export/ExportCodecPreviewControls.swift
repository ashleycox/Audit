import SwiftUI

struct ExportCodecPreviewControls: View {
    let source: ExportSource
    let scope: ExportScope
    let items: [ExportSource.Item]
    let settings: EncoderSettings
    let playback: ExportPreviewPlayback
    @State private var selection = 0

    private var input: ExportCodecPreview.Input? {
        guard !items.isEmpty else { return nil }
        // The source range or scope can reduce this list between renders. Clamp the stored menu
        // index before reading the current item.
        let item = items[min(selection, items.count - 1)]
        return .init(source: source, choice: .init(scope: scope, item: item, settings: settings))
    }

    var body: some View {
        if ExportCodecPreview.supports(settings.encoding) {
            VStack(alignment: .leading, spacing: 6) {
                if items.count > 1 {
                    Picker("Preview source", selection: $selection) {
                        ForEach(items.indices, id: \.self) { index in
                            let item = items[index]
                            Text(item.cueName.isEmpty ? item.name : "\(item.name), interval \(item.cueNumber), \(item.cueName)").tag(index)
                        }
                    }.accessibilityIdentifier("export.codecPreview.source")
                }
                ViewThatFits(in: .horizontal) {
                    HStack { buttons }
                    VStack(alignment: .leading) { buttons }
                }
                if playback.mode?.isCodec == true {
                    Text(playback.preparing ? "Preparing preview…" : playback.mode == .encoded ? "Playing encoded audio" : "Playing original audio")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let error = playback.codecError { Text(error).foregroundStyle(.red) }
            }
            .onChange(of: items) { if !items.indices.contains(selection) { selection = 0 } }
            .onChange(of: input?.choice) { playback.resetCodec() }
            .onDisappear { playback.resetCodec() }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Play Original") { if let input { playback.play(.original, input: input) } }
            .disabled(input == nil || playback.mode == .original)
            .accessibilityIdentifier("export.codecPreview.original")
            .helpTag("Listen to up to the first eight seconds at the chosen sample rate and channel layout before encoding.")
        Button("Play Encoded") { if let input { playback.play(.encoded, input: input) } }
            .disabled(input == nil || playback.mode == .encoded)
            .accessibilityIdentifier("export.codecPreview.encoded")
            .helpTag("Listen to the same passage encoded with the current settings.")
        Button("Stop Preview") { playback.stop() }
            .disabled(playback.mode?.isCodec != true)
            .accessibilityIdentifier("export.codecPreview.stop")
    }
}
