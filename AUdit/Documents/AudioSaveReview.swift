import AppKit
import UniformTypeIdentifiers

/// Describe the same source, channel policy and encoder that the document
/// will write. This calculation must never render samples or open a file.
struct AudioSaveReview {
    let summary: String
    let changesFormat: Bool

    init(audio: AudioClip, options: EncoderSettings, project: TimelineProject? = nil) {
        var input = audio
        input.sourceFormat = project?.originalSound?.format ?? audio.sourceFormat
        let original = input.sourceFormat
        let channels = project.map { LayeredSound.mixChannels($0, source: audio) } ?? audio.channelCount
        let rate = project?.sampleRate ?? audio.sampleRate
        let count = options.channels == 0 ? channels : options.channels
        let outputRate = options.sampleRate == 0 ? rate : Double(options.sampleRate)
        let encoding = options.encoding
        let markers = project?.mixCues.count ?? audio.cuePoints.count
        let hasMarkers = options.includeCues && [.wave, .aiff, .flac, .aac, .alac, .mp3].contains(encoding)
        let channelDescription = count == 1 ? "mono" : count == 2 ? "stereo" : "\(count) channels"
        var parts = [encoding.displayName, "\(outputRate.formatted()) Hz", channelDescription]
        let oldChannels = project?.originalSound?.channels ?? channels
        var change = oldChannels != count || rate != outputRate || (markers > 0 && !hasMarkers)
        if let original {
            let url = URL(fileURLWithPath: "/source").appendingPathExtension(original.fileExtension)
            change = change || (try? AudioFiles.inferredEncoding(url, clip: input)) != encoding
        }

        // Source-matched precision is container-specific. In particular FLAC
        // and ALAC never preserve floating point, even for a WAV source.
        if options.sampleTypes.isEmpty {
            parts.append("lossy re-encoding")
            change = true
        } else {
            let floating = [.wave, .aiff].contains(encoding) ? options.floatDepth(for: input) : nil
            let depth = floating ?? options.integerDepth(for: input)
            parts.append("\(depth)-bit " + (floating == nil ? "integer" : "float"))
            if let original, original.bits > 0 {
                change = change || depth != original.bits || original.floatingPoint != (floating != nil)
            }
        }
        var retained = [options.includeTags ? "Supported tags" : "No text tags",
                        options.includeArtwork ? "artwork if supported" : "no artwork"]
        if markers == 0 { retained.append("no markers") }
        else { retained.append("\(markers) marker\(markers == 1 ? "" : "s") " + (hasMarkers ? "included" : "omitted")) }
        summary = parts.joined(separator: " · ") + "\n" + retained.joined(separator: ", ") + "."
        changesFormat = change
    }

    @MainActor static func confirm(at url: URL, clip: AudioClip, encoding: AudioEncoding, otherNotice: String?,
                                   settings: EncoderSettings?, encodedCopy: EncodedDocumentCopy?) async throws -> Bool {
        let losesSheet = try await AudioExport.destinationLosesCueSheet(url, clip: clip, encoding: encoding,
                                                                       settings: settings, encodedCopy: encodedCopy)
        let messages = [otherNotice, losesSheet ? AudioFiles.flacCueSheetWarning : nil].compactMap { $0 }
        guard !messages.isEmpty else { return false }
        let alert = replacementAlert(for: url, messages: messages)
        switch alert.runModal() {
        case .alertFirstButtonReturn: return losesSheet
        case .alertSecondButtonReturn:
            let panel = NSSavePanel()
            panel.title = "Save a Separate Copy"
            panel.prompt = "Save Copy"
            panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + " copy." + encoding.fileExtension
            panel.allowedContentTypes = [UTType(filenameExtension: encoding.fileExtension) ?? .audio]
            guard panel.runModal() == .OK, let output = panel.url else { throw CocoaError(.userCancelled) }
            try await saveCopy(clip, settings: settings ?? EncoderSettings(encoding: encoding), encoded: encodedCopy, to: output)
            // The original NSDocument save was declined. Do not mark its
            // history as saved, change its URL or let a pending close proceed.
            throw CocoaError(.userCancelled)
        default: throw CocoaError(.userCancelled)
        }
    }

    @MainActor static func replacementAlert(for url: URL, messages: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(url.lastPathComponent)”?"
        alert.informativeText = (messages + ["Choose Save a Separate Copy to write a new file. Your changes stay open and unsaved in this document."]).joined(separator: "\n\n")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Save a Separate Copy…")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.window.identifier = .init("AUdit.Surface.Review Audio Save")
        return alert
    }

    /// Even if a link points to the original, or a sibling export races this
    /// save, the separate copy must never replace a file.
    @concurrent static func saveCopy(_ clip: AudioClip, settings: EncoderSettings, encoded: EncodedDocumentCopy?, to url: URL) async throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let stage = url.deletingLastPathComponent().appending(path: "." + UUID().uuidString).appendingPathExtension(settings.encoding.fileExtension)
        defer { try? FileManager.default.removeItem(at: stage) }
        if let encoded {
            try encoded.file.copy(to: stage, encoding: settings.encoding, patch: encoded.patch)
        } else {
            try AudioFiles.write(clip, to: stage, settings: settings)
        }
        try WaveformRangeMetadata.write(clip, to: stage, replacing: url)
        try Task.checkCancellation()
        try publishNewAudioFile(stage, to: url)
    }
}
