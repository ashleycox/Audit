import SwiftUI
import UniformTypeIdentifiers

enum AudioExport {
    @concurrent static func writeSelection(_ clip: AudioClip, range: Range<Int>, channels: [Int],
                                           url: URL, codec: AudioEncoding, settings: EncoderSettings? = nil) async throws {
        // Validate the source interval before taking a channel-scoped subclip. An empty export has
        // no audio for the encoder to write.
        guard range.lowerBound >= 0, range.upperBound <= clip.frameCount, !range.isEmpty else {
            throw AudioEditError.invalidRange
        }
        let selected = try clip.sliced(range).selectingChannels(channels)
        try await write(selected, url: url, codec: codec, settings: settings)
    }

    @discardableResult @concurrent static func write(_ clip: AudioClip, url: URL, codec: AudioEncoding,
                                                     settings: EncoderSettings? = nil) async throws -> AudioFiles.WrittenFormat {
        let approved = try await confirmReplacement(at: url, clip: clip, encoding: codec, settings: settings)
        try Task.checkCancellation()
        return try AudioFiles.write(clip, to: url, encoding: codec, allowingCueSheetReplacement: approved, settings: settings)
    }

    @concurrent private static func destinationLosesCueSheet(_ url: URL, clip: AudioClip, encoding: AudioEncoding, settings: EncoderSettings?, encodedCopy: EncodedDocumentCopy?) async throws -> Bool {
        if let encodedCopy { return try encodedCopy.file.discReplacementNeedsConsent(at: url, encoding: encoding) }
        guard try EncodedFileMetadata.flacCueSheetInDestination(url) else { return false }
        let output = try settings?.prepare(clip) ?? clip
        return try AudioFiles.discReplacementNeedsConsent(at: url, with: output, encoding: encoding)
    }

    @MainActor static func confirmReplacement(at url: URL, clip: AudioClip, encoding: AudioEncoding, otherNotice: String? = nil, settings: EncoderSettings? = nil, encodedCopy: EncodedDocumentCopy? = nil) async throws -> Bool {
        let hasCueSheet = try await destinationLosesCueSheet(url, clip: clip, encoding: encoding, settings: settings, encodedCopy: encodedCopy)
        let messages = [otherNotice, hasCueSheet ? AudioFiles.flacCueSheetWarning : nil].compactMap { $0 }
        if !messages.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Save changes to " + url.lastPathComponent + "?"
            alert.informativeText = messages.joined(separator: " ")
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { throw CocoaError(.userCancelled) }
        }
        return hasCueSheet
    }
}

@MainActor @Observable
final class ExportAudioPanel {
    private let panel = NSSavePanel()
    private var options = EncoderSettings.defaults(for: .wave)

    static func choose(name: String, downmix: DownmixInput? = nil, beforePreview: @escaping () -> Void = {},
                       completion: @escaping (URL, EncoderSettings) -> Void) {
        let presenter = ExportAudioPanel()
        presenter.panel.nameFieldStringValue = name
        let binding = Binding<EncoderSettings>(get: { presenter.options }, set: {
            let changed = presenter.options.encoding != $0.encoding
            presenter.options = $0
            if changed { presenter.updateType() }
        })
        let playback = ExportPreviewPlayback(beforePlayback: beforePreview)
        let host = NSHostingView(rootView: ExportEncodingPicker(settings: binding, downmix: downmix, previewPlayback: playback)
            .environment(\.accessibilityEnabled, true).padding(8))
        host.frame.size = host.fittingSize
        presenter.panel.accessoryView = host
        presenter.panel.isExtensionHidden = false
        presenter.updateType()
        presenter.panel.begin { response in
            playback.stop()
            presenter.panel.accessoryView = nil
            if response == .OK, let url = presenter.panel.url { completion(url, presenter.options) }
        }
    }

    private func updateType() {
        let ext = options.encoding.fileExtension
        let typedName = panel.nameFieldStringValue as NSString
        let hasAudioSuffix = AudioEncoding.allCases.contains { $0.fileExtension == typedName.pathExtension.lowercased() }
        let base = hasAudioSuffix ? typedName.deletingPathExtension : String(typedName)
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = base + "." + ext
    }
}

struct ExportEncodingPicker: View {
    @Binding var settings: EncoderSettings
    var downmix: DownmixInput?
    var previewPlayback = ExportPreviewPlayback()
    @State private var editing = false

    var body: some View {
        HStack {
            Picker("Output encoding", selection: Binding(get: { settings.encoding }, set: { settings = .defaults(for: $0) })) {
                ForEach(AudioEncoding.allCases, id: \.self) { Text($0.exportName).tag($0) }
            }.fixedSize()
            Button("Encoder Settings…") { editing = true }
        }.sheet(isPresented: $editing) {
            VStack(alignment: .trailing, spacing: 0) {
                Form {
                    EncoderSettingsFields(settings: $settings)
                    if let downmix {
                        if settings.channels == 2, downmix.channels.count >= 2 {
                            DownmixFields(input: downmix, settings: $settings, playback: previewPlayback)
                        }
                        if ExportCodecPreview.supports(settings.encoding) {
                            let source = ExportSource.waveform(downmix.clip, downmix.range, downmix.channels)
                            let items = (try? source.items(scope: .marked, documentName: "Selection")) ?? []
                            ExportCodecPreviewControls(source: source, scope: .marked, items: items, settings: settings, playback: previewPlayback)
                        }
                    }
                }.formStyle(.grouped)
                Button("Done") { editing = false }.keyboardShortcut(.defaultAction).padding(12)
            }.frame(minWidth: 380, minHeight: 320).shortcutScope("Export Encoder Settings")
        }
    }
}
