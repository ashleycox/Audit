import AudioToolbox
import Darwin
import CryptoKit
import Foundation

/// A plan binds each range to the particular file inspected in File Merger.
/// Frame numbers in the editor omit codec priming and trailing padding.
struct CompressedEdit: Sendable {
    enum Method: String, CaseIterable, Sendable {
        case copy = "Stream copy"
        case encode = "Full re-encode"
        case pcm = "Exact PCM (WAV)"
    }

    struct Source: Sendable, Identifiable {
        var id = UUID()
        let url: URL
        let revision: AudioFiles.WrittenFileIdentity
        let encoding: AudioEncoding
        let rate: Double
        let channels: Int
        let frames: Int
        let packets: Int
        let block: Int
        let delay: Int
        let cookie: Data
        let cues: [AudioClip.Cue]
        var start = 0
        var end: Int
        var title: String

        func checkRevision() throws {
            guard try AudioFiles.WrittenFileIdentity(at: url) == revision else {
                throw ToolFailure.problem("\(url.lastPathComponent) has changed. Reopen Trim and Join.")
            }
        }
    }

    struct Piece: Sendable {
        let source: Source
        let audio: Range<Int>
        let packets: Range<Int>
        let outputStart: Int

        /// Report both signed differences, including a shared packet edge at
        /// which a later passage can start earlier than requested.
        var boundaries: String {
            func difference(_ n: Int) -> String { n > 0 ? "+\(n)" : String(n) }
            let start = difference(audio.lowerBound - source.start)
            let end = difference(audio.upperBound - source.end)
            return "Start \(source.start) → \(audio.lowerBound) (\(start)), end \(source.end) → \(audio.upperBound) (\(end))"
        }
    }

    let method: Method
    let pieces: [Piece]
    let output: AudioEncoding
    let frames: Int
    let cues: [AudioClip.Cue]
    let priming: Int
    let remainder: Int

    init(_ sources: [Source], method: Method, mark: Bool) throws {
        guard let first = sources.first else { throw ToolFailure.problem("Add a recording first.") }
        var plan = [Piece](), markers = [AudioClip.Cue]()
        var total = 0, leading = 0, trailing = 0
        for (i, item) in sources.enumerated() {
            guard item.rate == first.rate, item.channels == first.channels else {
                throw ToolFailure.problem("Use Save Merged File to convert differing rates or channel counts.")
            }
            guard item.start >= 0, item.end > item.start, item.end <= item.frames else {
                throw ToolFailure.problem("Choose a nonempty range from 0 to \(item.frames) in \(item.url.lastPathComponent).")
            }
            var start = item.start, end = item.end
            var span = 0..<0
            if method == .copy {
                guard item.encoding == first.encoding, item.block == first.block,
                      item.cookie == first.cookie, item.block > 0 else {
                    throw ToolFailure.problem("The packet formats or decoder settings differ. Choose Full re-encode or Exact PCM.")
                }
                // Keep two warm-up packets before a first audible sample.
                // Only the outer edges can carry delay and padding. Every
                // interior join is rounded inwards and shown before export.
                let a = start + item.delay, b = end + item.delay, block = item.block
                // A chapter split on the same recording has one shared
                // boundary. Rounding both sides separately loses a packet.
                let continuous = i > 0 && sources[i - 1].revision == item.revision && sources[i - 1].end == start
                let lo = i == 0 ? max(0, a / block - 2) : (continuous ? a / block : (a + block - 1) / block)
                let tail = item.encoding == .mp3 ? 529 : 0
                let hi = i == sources.count - 1 ? min(item.packets, (b + tail + block - 1) / block) : b / block
                if i == 0 { leading = a - lo * block } else { start = lo * block - item.delay }
                if i == sources.count - 1 { trailing = hi * block - b } else { end = hi * block - item.delay }
                guard lo < hi, end > start, hi <= item.packets, trailing >= 0,
                      item.encoding != .mp3 || (leading <= 4095 && (i != sources.count - 1 || trailing >= tail)) else {
                    throw ToolFailure.problem("The range in \(item.url.lastPathComponent) cannot fit a complete join. Choose Exact PCM.")
                }
                span = lo..<hi
            }
            let range = start..<end
            guard total <= Int.max - range.count else { throw AudioEditError.invalidRange }
            plan.append(Piece(source: item, audio: range, packets: span, outputStart: total))
            if mark { markers.append(.init(frame: total, name: item.title)) }
            for cue in item.cues where range.contains(cue.frame) && (!mark || cue.frame != start) {
                markers.append(.init(frame: total + (cue.frame - start), name: cue.name))
            }
            total += range.count
        }
        self.method = method
        output = method == .pcm ? .wave : first.encoding
        pieces = plan
        frames = total
        cues = markers
        priming = leading
        remainder = trailing
    }

    @concurrent static func inspect(_ urls: [URL]) async throws -> [Source] {
        try urls.map { original in
            try Task.checkCancellation()
            let access = original.startAccessingSecurityScopedResource()
            defer { if access { original.stopAccessingSecurityScopedResource() } }
            let url = original.resolvingSymlinksInPath()
            let revision = try AudioFiles.WrittenFileIdentity(at: url)
            let stream = try PacketStream(url)
            let format = stream.format
            let encoding: AudioEncoding
            switch (format.mFormatID, url.pathExtension.lowercased()) {
            case (kAudioFormatMPEGLayer3, "mp3"): encoding = .mp3
            case (kAudioFormatMPEG4AAC, "m4a"): encoding = .aac
            default: throw ToolFailure.problem("Choose MP3 or AAC-LC in an M4A file for Trim and Join.")
            }
            guard (1...2).contains(format.mChannelsPerFrame), format.mSampleRate.isFinite,
                  format.mSampleRate > 0 else { throw AudioEditError.invalidFormat }
            let tags = try EncodedFileMetadata.read(url, encoding: encoding)
            let chapters = try AudioChapters.read(tags, encoding: encoding)
            let cues = AudioChapters.cues(chapters, encoding: encoding, rate: format.mSampleRate, frames: stream.valid)
            let source = Source(url: url, revision: revision, encoding: encoding, rate: format.mSampleRate,
                                channels: Int(format.mChannelsPerFrame), frames: stream.valid, packets: stream.count,
                                block: stream.block, delay: stream.delay, cookie: stream.cookie, cues: cues,
                                end: stream.valid, title: url.deletingPathExtension().lastPathComponent)
            try source.checkRevision()
            return source
        }
    }
}

extension CompressedEdit {
    /// Never publish a partly joined stream or replace an input (including
    /// through a link). The final rename claims a previously unused name.
    @concurrent func save(to destination: URL) async throws {
        let scoped = (pieces.map(\.source.url) + [destination]).filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }
        let stage = destination.deletingLastPathComponent().appending(path: "." + UUID().uuidString)
            .appendingPathExtension(output.fileExtension)
        defer { try? FileManager.default.removeItem(at: stage) }
        guard let first = pieces.first?.source else { throw AudioEditError.invalidRange }
        for item in pieces { try item.source.checkRevision() }
        if method == .copy {
            let digest = try output == .aac ? copyAAC(to: stage) : copyMP3(to: stage)
            _ = try EncodedFileMetadata.writeChapters(cues, frames: frames, rate: first.rate, to: stage, encoding: output)
            if output == .aac { try EncodedFileMetadata.setAACPresentation(stage, frames: frames, rate: first.rate) }
            let result = try PacketStream(stage)
            guard result.valid == frames, result.delay == priming, result.format.mSampleRate == first.rate,
                  result.format.mChannelsPerFrame == first.channels, result.count * result.block - priming - frames == remainder else {
                throw ToolFailure.problem("The saved packet timing differs from the plan. Choose Exact PCM.")
            }
            var check = SHA256()
            try result.read(0..<result.count) { _, data, _ in check.update(data: data) }
            guard check.finalize() == digest else { throw ToolFailure.problem("Saved packet verification failed.") }
        } else {
            let spool = try AudioSpool(sampleRate: first.rate, channels: first.channels)
            for item in pieces {
                try Task.checkCancellation()
                let clip = try AudioFiles.read(item.source.url)
                guard clip.frameCount == item.source.frames, clip.sampleRate == first.rate,
                      clip.channelCount == first.channels else { throw AudioEditError.invalidFormat }
                for start in stride(from: item.audio.lowerBound, to: item.audio.upperBound, by: 8192) {
                    try Task.checkCancellation()
                    try spool.append(clip.interleaved(start..<min(item.audio.upperBound, start + 8192)))
                }
            }
            var audio = try spool.finish()
            audio.cuePoints = cues
            var options = EncoderSettings(encoding: output)
            if output == .wave { options.sampleType = .float32 }
            try AudioFiles.write(audio, to: stage, settings: options)
        }
        for item in pieces { try item.source.checkRevision() }
        try Task.checkCancellation()
        try publishNewAudioFile(stage, to: destination)
    }

    /// The decoder configuration must match, including the AudioSpecificConfig
    /// carried in the cookie. Only a single delay/padding pair can be written.
    private func copyAAC(to url: URL) throws -> SHA256.Digest {
        guard let first = pieces.first?.source, let lead = Int32(exactly: priming),
              let tail = Int32(exactly: remainder) else { throw AudioEditError.invalidRange }
        var format = try PacketStream(first.url).format
        var file: AudioFileID?
        guard AudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &format, [], &file) == noErr,
              let file else { throw AudioEditError.invalidFormat }
        var closed = false
        defer { if !closed { AudioFileClose(file) } }
        let configured = first.cookie.withUnsafeBytes {
            AudioFileSetProperty(file, kAudioFilePropertyMagicCookieData, UInt32($0.count), $0.baseAddress!)
        }
        guard configured == noErr else { throw AudioEditError.invalidFormat }
        var cursor: Int64 = 0
        var digest = SHA256()
        for piece in pieces {
            let input = try PacketStream(piece.source.url)
            try input.read(piece.packets) { _, bytes, packets in
                var count = UInt32(packets.count)
                let status = bytes.withUnsafeBytes {
                    AudioFileWritePackets(file, false, UInt32(bytes.count), packets, cursor, &count, $0.baseAddress!)
                }
                guard status == noErr, count == packets.count else { throw CocoaError(.fileWriteUnknown) }
                cursor += Int64(count)
                digest.update(data: bytes)
            }
        }
        var table = AudioFilePacketTableInfo(mNumberValidFrames: Int64(frames), mPrimingFrames: lead, mRemainderFrames: tail)
        guard AudioFileSetProperty(file, kAudioFilePropertyPacketTableInfo, UInt32(MemoryLayout.size(ofValue: table)), &table) == noErr else {
            throw AudioEditError.invalidFormat
        }
        closed = true
        guard AudioFileClose(file) == noErr else { throw CocoaError(.fileWriteUnknown) }
        return digest.finalize()
    }
}
