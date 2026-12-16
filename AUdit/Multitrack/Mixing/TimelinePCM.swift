import AudioToolbox
import AVFAudio
import Foundation

enum TimelinePCM {
    /// The raw words of a packed source can be copied directly to a CAF. All other
    /// clips use their full editing precision, independently of mutable source metadata.
    private struct Payload {
        let clip: AudioClip
        let bytes: Data?
        let description: AudioStreamBasicDescription
        let layout: Data?

        init(_ clip: AudioClip) throws {
            guard let format = AVAudioFormat.interleavedPCM(rate: clip.sampleRate, channels: clip.channelCount) else {
                throw TimelineFailure.invalid("Cannot prepare the project media format.")
            }
            self.clip = clip
            layout = format.settings[AVChannelLayoutKey] as? Data
            var description = format.streamDescription.pointee
            // Preserve directly representable PCM packing when writing project media so unchanged
            // samples can be copied without repacking.
            if let source = clip.packedSamples, let flags = source.packing.cafFlags {
                let stride = UInt32(clip.channelCount * source.packing.width)
                description.mFormatFlags = flags
                description.mBytesPerPacket = stride
                description.mBytesPerFrame = stride
                description.mBitsPerChannel = UInt32(source.packing.width * 8)
                bytes = source.bytes
            } else {
                bytes = nil
            }
            self.description = description
        }

        var strideBytes: Int { Int(description.mBytesPerFrame) }
        var blockFrames: Int { max(1, min(16_384, (1 << 20) / strideBytes)) }

        func withBytes<T>(in range: Range<Int>, _ consume: (UnsafeRawBufferPointer) throws -> T) rethrows -> T {
            if let bytes {
                return try bytes.withUnsafeBytes { raw in
                    try consume(.init(rebasing: raw[(range.lowerBound * strideBytes)..<(range.upperBound * strideBytes)]))
                }
            } else {
                return try clip.interleaved(range).withUnsafeBytes(consume)
            }
        }
    }

    static func write(_ clip: AudioClip, to url: URL) throws {
        let source = try Payload(clip)
        var format = source.description, opened: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &format, .eraseFile, &opened))
        guard let file = opened else { throw AudioEditError.invalidFormat }
        var closed = false
        defer { if !closed { AudioFileClose(file) } }
        if let layout = source.layout, !layout.isEmpty {
            try layout.withUnsafeBytes { bytes in
                try check(AudioFileSetProperty(file, kAudioFilePropertyChannelLayout, UInt32(bytes.count), bytes.baseAddress!))
            }
        }
        for frame in stride(from: 0, to: clip.frameCount, by: source.blockFrames) {
            try Task.checkCancellation()
            let end = frame + min(source.blockFrames, clip.frameCount - frame)
            var packets = UInt32(end - frame)
            try source.withBytes(in: frame..<end) { bytes in
                try check(AudioFileWritePackets(file, false, UInt32(bytes.count), nil, Int64(frame), &packets, bytes.baseAddress!))
            }
            // PCM stores one packet per frame. A short write leaves the stage incomplete even if
            // Audio File Services reports success.
            guard packets == end - frame else { throw CocoaError(.fileWriteUnknown) }
        }
        let status = AudioFileClose(file)
        closed = true
        try check(status)
    }

    private static func openArchive(_ url: URL) throws -> AudioFileID {
        var opened: AudioFileID?
        try check(AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileCAFType, &opened))
        guard let file = opened else { throw AudioEditError.unreadableAudio }
        return file
    }

    /// The caller decoded this revision successfully and checks its identity again
    /// before remembering it. An existing project may contain an older Float32 CAF.
    static func archivedByteCount(_ url: URL, for clip: AudioClip) -> Int64? {
        guard let file = try? openArchive(url) else { return nil }
        defer { AudioFileClose(file) }
        return try? archiveFormat(file, clip: clip).bytes
    }

    private static func archiveFormat(_ file: AudioFileID, clip: AudioClip) throws -> (packing: PackedPCM, bytes: Int64) {
        var type: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout.size(ofValue: type))
        try check(AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &size, &type))
        var format = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout.size(ofValue: format))
        try check(AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format))
        var packets: UInt64 = 0
        size = UInt32(MemoryLayout.size(ofValue: packets))
        try check(AudioFileGetProperty(file, kAudioFilePropertyAudioDataPacketCount, &size, &packets))
        var count: UInt64 = 0
        size = UInt32(MemoryLayout.size(ofValue: count))
        try check(AudioFileGetProperty(file, kAudioFilePropertyAudioDataByteCount, &size, &count))
        guard type == kAudioFileCAFType, format.mFormatID == kAudioFormatLinearPCM,
              format.mBytesPerFrame == format.mBytesPerPacket, format.mFramesPerPacket == 1,
              format.mChannelsPerFrame == clip.channelCount, format.mSampleRate == clip.sampleRate,
              packets == clip.frameCount else { throw AudioEditError.unreadableAudio }
        let packing = try PackedPCM(format)
        guard packing.cafFlags != nil,
              count == clip.frameCount * clip.channelCount * packing.width else { throw AudioEditError.unreadableAudio }
        return (packing, Int64(count))
    }

    /// Check the actual stored packing and compare each reopened byte, including NaN payloads.
    static func verify(_ url: URL, against clip: AudioClip) throws -> Int64 {
        let file = try openArchive(url)
        defer { AudioFileClose(file) }
        let actual = try archiveFormat(file, clip: clip)
        let source = try Payload(clip), expected = try PackedPCM(source.description)
        guard expected.width == actual.packing.width, expected.cafFlags == actual.packing.cafFlags else {
            throw AudioEditError.unreadableAudio
        }
        let block = source.blockFrames, strideBytes = source.strideBytes
        var buffer = [UInt8](repeating: 0, count: min(block, clip.frameCount) * strideBytes)
        for start in stride(from: 0, to: clip.frameCount, by: block) {
            try Task.checkCancellation()
            let frames = min(block, clip.frameCount - start)
            var bytes = UInt32(frames * strideBytes)
            try check(AudioFileReadBytes(file, false, Int64(start * strideBytes), &bytes, &buffer))
            guard bytes == frames * strideBytes else { throw AudioEditError.unreadableAudio }
            // Compare against the bytes from the same packing selected at write time. Numeric
            // equality would miss different NaN payloads and signs of zero.
            let same = buffer.withUnsafeBytes { actual in
                source.withBytes(in: start..<(start + frames)) { expected in
                    memcmp(expected.baseAddress!, actual.baseAddress!, Int(bytes)) == 0
                }
            }
            guard same else { throw AudioEditError.unreadableAudio }
        }
        return actual.bytes
    }

    static func read(_ url: URL, at sampleRate: Double) throws -> AudioClip {
        let original = try AudioFiles.read(url)
        // Skip conversion for media already at project rate. This keeps the original packed sample
        // storage available for archiving.
        if original.sampleRate == sampleRate { return original }
        return try original.converted(toSampleRate: sampleRate, channels: original.channelCount)
    }

    @concurrent static func importMedia(_ urls: [URL], rate: Double,
                                        progress: (@MainActor @Sendable (Int, URL) -> Void)? = nil) async throws -> [(String, AudioClip)] {
        var media: [(String, AudioClip)] = []
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            await progress?(index, url)
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let audio = try read(url, at: rate)
            guard audio.frameCount > 0 else { throw TimelineFailure.invalid("The selected recording contains no audio.") }
            media.append((url.deletingPathExtension().lastPathComponent, audio))
        }
        return media
    }

    static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
