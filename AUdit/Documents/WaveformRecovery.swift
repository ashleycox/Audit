import CryptoKit
import Foundation

/// The working samples and document metadata have a different lifetime from the
/// user's encoded file. Only an explicit save should apply that file's encoding.
final class WaveformRecovery: Sendable {
    static let type = "com.tbmw.audit.waveform-recovery"
    static let manifestName = "Waveform.plist"
    private let media = ArchivedTimelineMedia()

    struct Location: Codable, Sendable {
        let position: Int
        let selection: Range<Int>
        let channels: IndexSet?
    }

    struct Snapshot: Sendable {
        let audio: AudioClip
        let documentType: String
        let encoder: EncoderSettings?
        let location: Location?
        let encoded: EncodedDocumentCopy?
    }

    private struct Manifest: Codable {
        var version = 1
        let documentType: String
        let encoder: EncoderSettings?
        let frames: Int
        let channels: Int
        let rate: Double
        let format: AudioClip.SourceFormat?
        let cues: [AudioClip.Cue]
        let namedRanges: [TimelineNamedRange]?
        let location: Location?
        let encodedFingerprint: Data?
        let rack: RackPlan?
    }

    // Save a recovery snapshot independently of the document's normal encoder so autosaving
    // preserves the editable waveform and location.
    func write(_ snapshot: Snapshot, to destination: URL) throws {
        let target = try SaveDestination(destination, packageManifest: Self.manifestName)
        let manager = FileManager.default
        let temporary = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: temporary) }
        let staged = temporary.appending(path: "Waveform", directoryHint: .isDirectory)
        try manager.createDirectory(at: staged, withIntermediateDirectories: false)
        let audio = snapshot.audio
        let pcm = staged.appending(path: "Samples.caf")
        let byteCount: Int64
        // Reuse the verified PCM when its sample storage matches. Location or metadata edits need
        // not rewrite the sample payload.
        if let reused = try media.stage(audio.sampleIdentity, clip: audio, at: pcm, allowClone: true) {
            byteCount = reused.payloadBytes
        } else {
            try TimelinePCM.write(audio, to: pcm)
            byteCount = try TimelinePCM.verify(pcm, against: audio)
        }

        // Tag-only edits can still save their original compressed packets after a restart.
        // The independent PCM above also covers a previous lossy save of edited samples.
        var fingerprint: Data?
        if let copy = snapshot.encoded, let encoding = snapshot.encoder?.encoding, audio.frameCount > 0 {
            let encoded = staged.appending(path: "Encoded." + encoding.fileExtension)
            do {
                try copy.file.copy(to: encoded, encoding: encoding, patch: copy.patch)
                fingerprint = try Self.digest(encoded)
            } catch {
                try Task.checkCancellation()
                // A source changed outside AUdit can no longer supply its original packets.
                // The independent recovery audio and metadata are still valid.
                if manager.fileExists(atPath: encoded.path) { try manager.removeItem(at: encoded) }
            }
        }
        if let rack = audio.rack {
            try rack.validate(for: audio)
            try LocalAudioPackage.write(rack.dry, to: staged.appending(path: "Original.caf"))
        }
        let manifest = Manifest(documentType: snapshot.documentType, encoder: snapshot.encoder, frames: audio.frameCount,
                                channels: audio.channelCount, rate: audio.sampleRate, format: audio.sourceFormat,
                                cues: audio.cuePoints, namedRanges: audio.namedRanges.isEmpty ? nil : audio.namedRanges,
                                location: snapshot.location, encodedFingerprint: fingerprint, rack: audio.rack?.plan)
        let meta = staged.appending(path: Self.manifestName)
        try PropertyListEncoder().encode(manifest).write(to: meta, options: .atomic)
        // Read and validate the staged manifest before replacing the older recovery package.
        _ = try Self.manifest(at: staged)
        guard let revision = ArchivedTimelineMedia.Revision(at: pcm) else { throw CocoaError(.fileWriteUnknown) }
        try target.publish(staged)
        remember(audio, in: destination, revision: revision, bytes: byteCount)
    }

    private static func manifest(at package: URL) throws -> Manifest {
        let data = try LocalAudioPackage.readManifest(at: package.appending(path: manifestName))
        let value = try PropertyListDecoder().decode(Manifest.self, from: data)
        guard value.version == 1, SoundDocument.encoding(for: value.documentType, source: value.format) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try AudioClip.validate(frames: value.frames, rate: value.rate, channels: value.channels)
        try value.encoder?.validate()
        guard value.cues.allSatisfy({ (0...value.frames).contains($0.frame) }) else { throw CocoaError(.fileReadCorruptFile) }
        if let ranges = value.namedRanges {
            guard ranges.allSatisfy({ $0.frames.upperBound <= value.frames }), Set(ranges.map(\.id)).count == ranges.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        if let location = value.location {
            guard (0...value.frames).contains(location.position), location.selection.lowerBound >= 0,
                  location.selection.upperBound <= value.frames,
                  location.channels.map({ !$0.isEmpty && $0.last.map { $0 < value.channels } == true }) ?? true else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return value
    }

    func read(from package: URL) throws -> (Snapshot, SavedAudioRevision?) {
        let value = try Self.manifest(at: package)
        let pcm = package.appending(path: "Samples.caf")
        guard let original = ArchivedTimelineMedia.Revision(at: pcm) else { throw CocoaError(.fileReadCorruptFile) }
        var audio = try LinearPCM.read(pcm)
        guard audio.frameCount == value.frames, audio.sampleRate == value.rate, audio.channelCount == value.channels,
              let bytes = TimelinePCM.archivedByteCount(pcm, for: audio) else { throw CocoaError(.fileReadCorruptFile) }
        if let plan = value.rack {
            audio.rack = try RackSnapshot.read(plan, from: package.appending(path: "Original.caf"), for: audio)
        }
        audio.sourceFormat = value.format
        audio.cuePoints = value.cues
        audio.namedRanges = value.namedRanges ?? []
        var revision: SavedAudioRevision?
        // Treat the original encoded packets as an optimization. Only use them when their digest
        // matches the optional manifest value.
        if let fingerprint = value.encodedFingerprint, let settings = value.encoder {
            let encoded = package.appending(path: "Encoded." + settings.encoding.fileExtension)
            if ArchivedTimelineMedia.Revision(at: encoded) != nil, let file = OriginalAudioFile(encoded),
               let actual = try? Self.digest(encoded), actual == fingerprint {
                try file.verifyOpenedPath()
                revision = SavedAudioRevision(file, clip: audio, settings: settings)
            }
        }
        try Task.checkCancellation()
        // Reusing a replacement file for a later metadata-only save
        // would silently substitute new audio under the original edit.
        guard original == ArchivedTimelineMedia.Revision(at: pcm) else { throw CocoaError(.fileReadCorruptFile) }
        remember(audio, in: package, revision: original, bytes: bytes)
        return (Snapshot(audio: audio, documentType: value.documentType, encoder: value.encoder, location: value.location, encoded: nil), revision)
    }

    // Hash the recovery audio independently of its filename so the manifest can detect stale or
    // mismatched media.
    private static func digest(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let bytes = try file.read(upToCount: 256 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        return Data(hash.finalize())
    }

    private func remember(_ audio: AudioClip, in package: URL, revision: ArchivedTimelineMedia.Revision, bytes: Int64) {
        let entry = ArchivedTimelineMedia.Entry(samples: audio.sampleIdentity, revision: revision, payloadBytes: bytes)
        media.remember([audio.sampleIdentity: entry], mediaDirectory: package)
    }
}
