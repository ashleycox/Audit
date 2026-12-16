import AVFAudio
import Foundation

/// A split always applies to the whole interleaved stream. A track can then
/// use its original channel offset throughout the recording and after restore.
struct TakeFilePolicy: Sendable {
    enum Rule: String, CaseIterable, Sendable {
        case single = "One file", seconds = "By duration", megabytes = "By file size"
    }

    let pattern: String
    let rule: Rule
    let duration: Int
    let megabytes: Int
    let prefix: String

    init(_ defaults: UserDefaults) {
        pattern = defaults.string(forKey: "takePattern") ?? ""
        rule = Rule(rawValue: defaults.string(forKey: "takeSplitRule") ?? "") ?? .single
        duration = min(604_800, max(1, defaults.object(forKey: "takeSplitSeconds") as? Int ?? 3600))
        megabytes = min(1_000_000, max(1, defaults.object(forKey: "takeSplitMB") as? Int ?? 1000))
        prefix = defaults.string(forKey: "takeName") ?? "Take"
    }

    func frames(rate: Double, channels: Int) -> Int? {
        guard (1...768_000).contains(rate), (1...256).contains(channels) else { return nil }
        switch rule {
        case .single: return nil
        case .seconds: return max(1, Int((rate * Double(duration)).rounded()))
        case .megabytes:
            // Leave space for the CAF header and never split a sample frame.
            return (megabytes * 1_000_000 - 4096) / (4 * channels)
        }
    }

    func name(tracks: [String], now: Date, counter: Int, id: UUID = UUID()) -> String {
        let stamp = now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let track = tracks.isEmpty ? "Audio" : tracks.joined(separator: " + ")
        let index = String(format: "%03d", counter)
        let base: String
        if pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = "\(Self.component(prefix, limit: 60))-\(stamp)-\(id.uuidString)"
        } else {
            base = pattern.replacingOccurrences(of: "{prefix}", with: prefix)
                .replacingOccurrences(of: "{track}", with: track)
                .replacingOccurrences(of: "{date}", with: String(stamp.prefix(10)))
                .replacingOccurrences(of: "{time}", with: String(stamp.dropFirst(11).prefix(8)))
                .replacingOccurrences(of: "{counter}", with: index)
        }
        return Self.component(base, limit: 196)
    }

    private static func component(_ text: String, limit: Int) -> String {
        let allowed = text.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var short = String(allowed.prefix(limit))
        while short.utf8.count > limit { short.removeLast() }
        return short.isEmpty ? "Take" : short
    }

    /// Directory creation is the allocation operation. Never use a prior
    /// existence check as authority to overwrite a concurrent recording.
    func reserve(in parent: URL, tracks: [String], now: Date = .now) throws -> URL {
        let id = UUID()
        let first = name(tracks: tracks, now: now, counter: 1, id: id)
        var previous = first
        for counter in 1...100_000 {
            try Task.checkCancellation()
            var proposed = name(tracks: tracks, now: now, counter: counter, id: id)
            if counter > 1 && (proposed == first || proposed == previous) { proposed += String(format: "-%03d", counter) }
            previous = proposed
            let folder = parent.appending(path: proposed, directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                return folder
            } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
        }
        throw TimelineFailure.invalid("Choose a different take name or recording folder.")
    }
}

/// Only the serial capture writer accesses this object. Opening and closing
/// files must never occur inside the device callback.
final class TakeSegmentWriter {
    private let folder: URL
    private let limit: Int
    private var format: AudioStreamBasicDescription
    private var file: ExtAudioFileRef?
    private var index = 0
    private var offset = 0
    private(set) var written = 0

    init(folder: URL, frames: Int, rate: Double, channels: Int) throws {
        guard frames > 0, (1...768_000).contains(rate), (1...256).contains(channels) else { throw AudioEditError.invalidFormat }
        self.folder = folder
        limit = frames
        format = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: UInt32(channels * 4), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * 4), mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        try TimelinePCM.check(openNext())
    }

    deinit { _ = close() }

    private func openNext() -> OSStatus {
        index += 1
        let url = TakeSegments.url(in: folder, index: index)
        let status = ExtAudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &format, nil, 0, &file)
        guard status == noErr, let file else { return status == noErr ? kAudio_ParamError : status }
        offset = 0
        return ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: format)), &format)
    }

    func write(_ samples: UnsafePointer<Float>, count: Int) -> OSStatus {
        var done = 0
        let channels = format.mChannelsPerFrame
        while done < count {
            if offset == limit {
                let finish = close()
                guard finish == noErr else { return finish }
                let start = openNext()
                guard start == noErr else { return start }
            }
            guard let file else { return kAudio_ParamError }
            let n = min(count - done, limit - offset, 4096)
            let base = samples.advanced(by: done * Int(channels))
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: channels, mDataByteSize: UInt32(n) * format.mBytesPerFrame,
                mData: UnsafeMutableRawPointer(mutating: base)))
            let status = ExtAudioFileWrite(file, UInt32(n), &list)
            guard status == noErr else { return status }
            done += n
            written += n
            offset += n
        }
        return noErr
    }

    func close() -> OSStatus {
        guard let file else { return noErr }
        self.file = nil
        return ExtAudioFileDispose(file)
    }
}

/// The original single CAF is still the first part. A missing part ends the
/// recoverable prefix. Never join non-contiguous files or follow a symlink.
struct TakeSegments {
    struct Part {
        let url: URL
        let range: Range<Int>
        let revision: SaveDestination.Revision

        /// Restoring a split recording can take long enough for another
        /// process to change a later part. Never concatenate revisions or
        /// use a reviewed channel offset against a different file.
        func requireUnchanged() throws {
            guard revision == SaveDestination.Revision(at: url) else {
                throw TimelineFailure.invalid("“\(url.lastPathComponent)” changed. Open Recorded Takes again to check the recording.")
            }
        }
    }

    let parts: [Part]
    let rate: Double
    let channels: Int
    let bytes: Int
    let incomplete: Bool
    var frames: Int { parts.last?.range.upperBound ?? 0 }

    static func url(in folder: URL, index: Int) -> URL {
        folder.appending(path: index == 1 ? "Take.caf" : String(format: "Take-%06d.caf", index))
    }

    init(_ first: URL) throws {
        let folder = first.deletingLastPathComponent()
        let fm = FileManager.default
        let urls = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let expected = urls.filter { $0.lastPathComponent.hasPrefix("Take-") && $0.pathExtension == "caf" }.count + 1
        var loaded: [Part] = []
        var count = 0, size = 0
        var hz: Double = 0, width = 0
        for index in 1...expected {
            try Task.checkCancellation()
            let source = index == 1 ? first : Self.url(in: folder, index: index)
            guard let revision = SaveDestination.Revision(at: source), let bytes = Int(exactly: revision.bytes), bytes > 0,
                  let audio = try? AVAudioFile(forReading: source), let length = Int(exactly: audio.length), length > 0,
                  count <= Int.max - length, size <= Int.max - bytes,
                  revision == SaveDestination.Revision(at: source) else { break }
            if index == 1 { hz = audio.fileFormat.sampleRate; width = Int(audio.fileFormat.channelCount) }
            guard audio.fileFormat.sampleRate == hz, audio.fileFormat.channelCount == width else { break }
            loaded.append(Part(url: source, range: count..<(count + length), revision: revision))
            count += length
            size += bytes
        }
        guard !loaded.isEmpty else { throw AudioEditError.unreadableAudio }
        parts = loaded
        rate = hz
        channels = width
        bytes = size
        let health = TakeHealth.read(in: folder)
        incomplete = loaded.count != expected || health.map { $0.frames != count || $0.parts != loaded.count } == true
    }

    func audio(at targetRate: Double? = nil) throws -> AudioClip {
        // Preserve packed sample precision for unsplit takes. Convert only
        // after joining the raw clock so no resampler resets at a boundary.
        let joined: AudioClip
        if parts.count == 1 {
            let part = parts[0]
            try part.requireUnchanged()
            joined = try AudioFiles.read(part.url)
            try part.requireUnchanged()
            guard joined.channelCount == channels, joined.sampleRate == rate, joined.frameCount == frames else {
                throw AudioEditError.unreadableAudio
            }
        } else {
            joined = try excerpt(0..<frames, selecting: 0..<channels)
        }
        guard let targetRate, targetRate != joined.sampleRate else { return joined }
        return try joined.converted(toSampleRate: targetRate, channels: joined.channelCount)
    }

    func excerpt(_ range: Range<Int>, selecting channels: Range<Int>) throws -> AudioClip {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= frames, !channels.isEmpty,
              channels.lowerBound >= 0, channels.upperBound <= self.channels else { throw AudioEditError.invalidRange }
        var cursor = 0
        var reader: AVAudioFile?
        return try AudioClip.make(frames: range.count, sampleRate: rate, channels: channels.count) { block in
            var result = Array(repeating: [Float](repeating: 0, count: block.count), count: channels.count)
            var offset = 0
            while offset < block.count {
                let position = range.lowerBound + block.lowerBound + offset
                while cursor < parts.count && position >= parts[cursor].range.upperBound {
                    cursor += 1
                    reader = nil
                }
                guard cursor < parts.count else { throw AudioEditError.unreadableAudio }
                let part = parts[cursor]
                if reader == nil {
                    try part.requireUnchanged()
                    let next = try AVAudioFile(forReading: part.url, commonFormat: .pcmFormatFloat32, interleaved: false)
                    guard next.processingFormat.channelCount == self.channels, next.processingFormat.sampleRate == rate,
                          next.length == part.range.count else { throw AudioEditError.unreadableAudio }
                    next.framePosition = AVAudioFramePosition(position - part.range.lowerBound)
                    reader = next
                }
                let n = min(part.range.upperBound - position, block.count - offset)
                guard let reader, let pcm = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: UInt32(n)) else {
                    throw AudioEditError.invalidFormat
                }
                try reader.read(into: pcm, frameCount: UInt32(n))
                if position + n == min(part.range.upperBound, range.upperBound) { try part.requireUnchanged() }
                guard Int(pcm.frameLength) == n, let planes = pcm.floatChannelData else { throw AudioEditError.unreadableAudio }
                for (side, channel) in channels.enumerated() {
                    result[side].replaceSubrange(offset..<(offset + n), with: UnsafeBufferPointer(start: planes[channel], count: n))
                }
                offset += n
            }
            return result
        }
    }
}
