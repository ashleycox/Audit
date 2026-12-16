import AppKit

/// Only a working copy of a sound with tracks carries this record. Saved projects
/// use the same track archive and remain independent project documents.
struct LayeredSoundRecovery: Codable, Sendable {
    static let filename = "SoundRecovery.plist"
    let documentType: String
    let encoder: EncoderSettings?

    static func read(from directory: URL) throws -> Self? {
        let url = directory.appending(path: filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value = try PropertyListDecoder().decode(Self.self, from: LocalAudioPackage.readManifest(at: url))
        guard SoundDocument.encoding(for: value.documentType, source: nil) != nil else { throw CocoaError(.fileReadCorruptFile) }
        try value.encoder?.validate()
        return value
    }
}

final class AudioDocumentController: ConcurrentDocumentController {
    weak var launch: DocumentLaunch?
    private var opening = 0
    var hasOpenOrOpeningDocuments: Bool { opening > 0 || !documents.isEmpty }

    /// AppKit may still be reading an explicitly opened file or a restored
    /// autosave on another queue. Neither appears in documents until the
    /// read succeeds. Keep the counters and completions on the main actor.
    override func openDocument(withContentsOf url: URL, display: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        opening += 1
        super.openDocument(withContentsOf: url, display: display) { [self] document, existing, error in
            opening -= 1
            completionHandler(document, existing, error)
        }
    }

    override func reopenDocument(for url: URL?, withContentsOf contentsURL: URL, display: Bool,
                                 completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        opening += 1
        super.reopenDocument(for: url, withContentsOf: contentsURL, display: display) { [self] document, existing, error in
            opening -= 1
            completionHandler(document, existing, error)
        }
    }

    /// All successful opens, including Finder, Open Recent and File → New,
    /// reach this point. Cancelling an Open panel leaves the chooser intact.
    override func addDocument(_ document: NSDocument) {
        super.addDocument(document)
        launch?.dismissChooser()
    }

    override nonisolated func makeDocument(for url: URL?, withContentsOf contentsURL: URL, ofType typeName: String) throws -> NSDocument {
        if typeName == SoundDocument.projectType, url?.standardizedFileURL != contentsURL.standardizedFileURL {
            let saved = try LayeredSoundRecovery.read(from: contentsURL)
            // Earlier autosaves have the original audio URL but no separate record.
            let type = saved?.documentType ?? url.flatMap(Self.audioType)
            if let type {
                let sound = try SoundDocument.reopen(original: url, contents: contentsURL, type: type)
                try sound.restoreLayeredEncoder(saved: saved, original: url)
                return sound
            }
        }
        return try super.makeDocument(for: url, withContentsOf: contentsURL, ofType: typeName)
    }

    nonisolated static func audioType(_ url: URL) -> String? {
        // Infer the underlying audio type for a reopened sound when the autosaved contents are a
        // project package.
        guard let encoding = try? AudioFiles.inferredEncoding(url, clip: .empty) else { return nil }
        switch encoding {
        case .wave: return "com.microsoft.waveform-audio"
        case .aiff: return "public.aiff-audio"
        case .flac: return "org.xiph.flac"
        case .mp3: return "public.mp3"
        case .aac, .alac: return "com.apple.m4a-audio"
        case .opus: return "org.xiph.opus"
        case .vorbis: return "org.xiph.ogg-audio"
        }
    }
}
