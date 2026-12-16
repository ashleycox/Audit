import Darwin
import Foundation
import Synchronization

/// A retained descriptor keeps the opened encoding available to Undo after an atomic Save replaces its pathname.
final class OriginalAudioFile: Sendable {
    let url: URL
    private let input: FileHandle
    private let size: off_t
    private let modified: timespec
    private let discSheets = Mutex<EncodedFileMetadata.DiscSheets?>(nil)

    init?(_ url: URL) {
        guard let input = try? FileHandle(forReadingFrom: url) else { return nil }
        var info = stat()
        guard fstat(input.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.input = input
        self.url = url
        size = info.st_size
        modified = info.st_mtimespec
    }

    private func checkSource() throws {
        var info = stat()
        guard fstat(input.fileDescriptor, &info) == 0, info.st_size == size,
              info.st_mtimespec.tv_sec == modified.tv_sec, info.st_mtimespec.tv_nsec == modified.tv_nsec else {
            throw ToolFailure.problem("The encoded source changed while it was open. Reopen the file to use its current audio.")
        }
    }

    private func matchesFile(at path: URL) -> Bool {
        var opened = stat(), current = stat()
        return fstat(input.fileDescriptor, &opened) == 0 && stat(path.path, &current) == 0 &&
            opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }

    /// Save may have moved the staged file to its final path.
    func verifyCurrentFile(_ destination: URL) throws {
        try checkSource()
        guard matchesFile(at: destination) else { throw CocoaError(.fileReadCorruptFile) }
    }

    func verifyOpenedPath() throws {
        try checkSource()
        guard matchesFile(at: url) else {
            throw ToolFailure.problem("The file was replaced while opening. Open the current file again.")
        }
    }

    func discReplacementNeedsConsent(at destination: URL, encoding: AudioEncoding) throws -> Bool {
        guard try EncodedFileMetadata.flacCueSheetInDestination(destination) else { return false }
        guard encoding == .flac else { return true }
        try checkSource()
        if matchesFile(at: destination) { return false }
        // Undo may reference the opened inode after a metadata save replaced its pathname.
        let source = try discSheets.withLock { cached in
            if let cached { return cached }
            let sheets = try EncodedFileMetadata.rawDiscSheets(in: input)
            cached = sheets
            return sheets
        }
        let existing = try EncodedFileMetadata.rawDiscSheets(at: destination)
        return source != existing
    }

    func clone(to destination: URL) throws -> Bool {
        try checkSource()
        guard try StagedFileCopy.clone(from: input.fileDescriptor, to: destination) else { return false }
        do {
            try checkSource()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return true
    }

    func copy(to destination: URL, encoding: AudioEncoding, patch: EmbeddedSoundInfo?, beforePublishing: ((URL) throws -> Void)? = nil) throws {
        try checkSource()
        let stage = destination.deletingLastPathComponent().appending(path: ".AUdit-" + UUID().uuidString + "." + encoding.fileExtension)
        let fm = FileManager.default
        // Clone the retained inode, including when Save has since replaced the original path.
        if try !clone(to: stage) {
            try StagedFileCopy.stream(from: input.fileDescriptor, byteCount: size, to: stage)
        }
        defer { try? fm.removeItem(at: stage) }
        try checkSource()
        // Retag the staged file and verify its compressed audio fingerprint before publishing. This
        // lets a metadata edit reuse the original encoded samples.
        if let patch {
            let before = try EncodedAudioFingerprint.read(stage, encoding: encoding)
            let sheets = encoding == .flac ? try EncodedFileMetadata.rawDiscSheets(at: stage) : .init()
            try patch.write(to: stage, transferring: false)
            if encoding == .flac, try EncodedFileMetadata.rawDiscSheets(at: stage) != sheets {
                try EncodedFileMetadata.restoreDiscFieldNames(at: stage, from: sheets)
                guard try EncodedFileMetadata.rawDiscSheets(at: stage) == sheets else {
                    throw ToolFailure.problem("The tag change altered an embedded FLAC cue sheet. The file could not be saved.")
                }
            }
            guard try EncodedAudioFingerprint.read(stage, encoding: encoding) == before else {
                throw ToolFailure.problem("The tag change altered encoded audio. The file could not be saved.")
            }
        }
        try Task.checkCancellation()
        try checkSource()
        try beforePublishing?(stage)
        // Preparing the final metadata can be interrupted even on a clone.
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: stage) }
        else { try fm.moveItem(at: stage, to: destination) }
    }
}

struct SavedAudioRevision: Sendable {
    let file: OriginalAudioFile
    let settings: EncoderSettings
    private let samples: UUID
    private let cues: [AudioClip.Cue]
    private let format: AudioClip.SourceFormat?

    init(_ file: OriginalAudioFile, clip: AudioClip, settings: EncoderSettings) {
        self.file = file
        self.settings = settings
        samples = clip.sampleIdentity
        cues = clip.cuePoints
        format = clip.sourceFormat
    }

    func copy(for clip: AudioClip, settings: EncoderSettings) -> EncodedDocumentCopy? {
        guard self.settings == settings, samples == clip.sampleIdentity, cues == clip.cuePoints else { return nil }
        var previous = format, current = clip.sourceFormat
        previous?.fileInformation = nil
        current?.fileInformation = nil
        // A new sound acquires its first source-format record when the user adds file information.
        guard previous == nil || previous == current else { return nil }
        let old = format?.fileInformation?.values ?? .init()
        let new = clip.sourceFormat?.fileInformation?.values ?? .init()
        var patch = EmbeddedSoundInfo(values: old)
        patch.update(new)
        return .init(file: file, patch: patch.changedFields.isEmpty && !patch.artworkChanged ? nil : patch)
    }
}

struct EncodedDocumentCopy: Sendable {
    let file: OriginalAudioFile
    let patch: EmbeddedSoundInfo?
}
