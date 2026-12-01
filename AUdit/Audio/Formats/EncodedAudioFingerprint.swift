import AudioToolbox
import CryptoKit
import Foundation

/// Compare compressed packets directly. Decoding could conceal a changed encoder header or padding.
enum EncodedAudioFingerprint {
    static func read(_ url: URL, encoding: AudioEncoding) throws -> SHA256.Digest {
        switch encoding {
        case .opus, .vorbis: return try ogg(url)
        case .flac: return try flac(url)
        default: return try coreAudio(url)
        }
    }

    private static func coreAudio(_ url: URL) throws -> SHA256.Digest {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { throw AudioEditError.unreadableAudio }
        defer { AudioFileClose(file) }
        var hash = SHA256(), framing = SHA256()
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &formatSize, &format) == noErr else {
            throw AudioEditError.unreadableAudio
        }
        append(format.mSampleRate.bitPattern, to: &hash)
        for field in [format.mFormatID, format.mFormatFlags, format.mBytesPerPacket, format.mFramesPerPacket,
                      format.mBytesPerFrame, format.mChannelsPerFrame, format.mBitsPerChannel] { append(field, to: &hash) }
        for key in [kAudioFilePropertyMagicCookieData, kAudioFilePropertyPacketTableInfo, kAudioFilePropertyChannelLayout] {
            try includeProperty(key, of: file, in: &hash)
        }
        var count: UInt64 = 0, maxPacket: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: count))
        guard AudioFileGetProperty(file, kAudioFilePropertyAudioDataPacketCount, &size, &count) == noErr else { throw AudioEditError.unreadableAudio }
        size = UInt32(MemoryLayout.size(ofValue: maxPacket))
        guard AudioFileGetProperty(file, kAudioFilePropertyPacketSizeUpperBound, &size, &maxPacket) == noErr,
              maxPacket > 0, maxPacket <= 64 * 1024 * 1024, count <= Int64.max else { throw AudioEditError.unreadableAudio }
        // Bound the reusable read buffer by both packet count and the largest possible packet. A
        // single large packet still needs enough room to read in full.
        let batch = min(4096, max(1, 131_072 / Int(maxPacket)))
        var bytes = [UInt8](repeating: 0, count: batch * Int(maxPacket))
        var packets = [AudioStreamPacketDescription](repeating: .init(), count: batch)
        append(count, to: &hash)
        var cursor: UInt64 = 0
        while cursor < count {
            try Task.checkCancellation()
            var requested = UInt32(min(count - cursor, UInt64(batch)))
            var length = UInt32(bytes.count)
            let result = AudioFileReadPacketData(file, false, &length, &packets, Int64(cursor), &requested, &bytes)
            guard result == noErr || result == kAudioFileEndOfFileError, requested > 0, length > 0,
                  length <= bytes.count, UInt64(requested) <= count - cursor else { throw AudioEditError.unreadableAudio }
            if format.mBytesPerPacket == 0 {
                for description in packets.prefix(Int(requested)) {
                    guard description.mDataByteSize > 0 else { throw AudioEditError.unreadableAudio }
                    append(description.mDataByteSize, to: &framing)
                    append(description.mVariableFramesInPacket, to: &framing)
                }
            }
            bytes.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(Int(length)))) }
            cursor += UInt64(requested)
        }
        hash.update(data: Data(framing.finalize()))
        return hash.finalize()
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to hash: inout SHA256) {
        withUnsafeBytes(of: value.littleEndian) { hash.update(bufferPointer: $0) }
    }

    // The cookie configures the decoder, the packet table trims priming/padding, and the layout assigns speakers.
    private static func includeProperty(_ key: AudioFilePropertyID, of file: AudioFileID, in hash: inout SHA256) throws {
        var length: UInt32 = 0
        let status = AudioFileGetPropertyInfo(file, key, &length, nil)
        append(key, to: &hash)
        if status == kAudioFileUnsupportedPropertyError || status == kAudioFileInvalidChunkError ||
            (length == 0 && (status == noErr || status == kAudioFileBadPropertySizeError)) {
            append(UInt32.zero, to: &hash)
            return
        }
        guard status == noErr, length <= 16 * 1024 * 1024 else { throw AudioEditError.unreadableAudio }
        var data = Data(count: Int(length))
        let read = data.withUnsafeMutableBytes { AudioFileGetProperty(file, key, &length, $0.baseAddress!) }
        if read == kAudioFileInvalidChunkError || read == kAudioFileUnsupportedPropertyError {
            append(UInt32.zero, to: &hash)
            return
        }
        guard read == noErr, length <= data.count else { throw AudioEditError.unreadableAudio }
        append(length, to: &hash)
        hash.update(data: data.prefix(Int(length)))
    }

    private static func flac(_ url: URL) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { throw AudioEditError.unreadableAudio }
        var hash = SHA256(), first = true
        while true {
            guard let header = try file.read(upToCount: 4), header.count == 4 else { throw AudioEditError.unreadableAudio }
            let length = header.dropFirst().reduce(0) { $0 << 8 | Int($1) }
            let offset = try file.offset()
            guard offset <= end, UInt64(length) <= end - offset else { throw AudioEditError.unreadableAudio }
            if first {
                guard header[0] & 127 == 0, length == 34, let stream = try file.read(upToCount: length),
                      stream.count == length else { throw AudioEditError.unreadableAudio }
                hash.update(data: stream)
                first = false
            } else { try file.seek(toOffset: offset + UInt64(length)) }
            if header[0] & 128 != 0 { break }
        }
        while let data = try file.read(upToCount: 131_072), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize()
    }

    private static func ogg(_ url: URL) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var stream = SHA256(), packet = SHA256(), number = 0, eos = false
        while let header = try file.read(upToCount: 27), !header.isEmpty {
            try Task.checkCancellation()
            guard header.count == 27, header.starts(with: "OggS".utf8), header[4] == 0 else { throw AudioEditError.unreadableAudio }
            if header[5] & 2 != 0 { number = 0; packet = SHA256(); eos = false }
            let segments = Int(header[26])
            let laces = segments == 0 ? Data() : try file.read(upToCount: segments) ?? Data()
            guard laces.count == segments else { throw AudioEditError.unreadableAudio }
            let size = laces.reduce(0) { $0 + Int($1) }
            let body = size == 0 ? Data() : try file.read(upToCount: size) ?? Data()
            guard size == body.count else { throw AudioEditError.unreadableAudio }
            var offset = 0
            body.withUnsafeBytes { bytes in
                for length in laces {
                    let next = offset + Int(length)
                    // Packet 1 is OpusTags or the Vorbis comment packet. Page boundaries may change on retag.
                    if number != 1 { packet.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[offset..<next])) }
                    if length < 255 {
                        if number != 1 { stream.update(data: Data(packet.finalize())) }
                        packet = SHA256()
                        number += 1
                    }
                    offset = next
                }
            }
            if header[5] & 4 != 0 { stream.update(data: header[6..<14]); eos = true }
        }
        guard number >= 2, eos else { throw AudioEditError.unreadableAudio }
        return stream.finalize()
    }
}
