import AudioToolbox
import Foundation

enum LinearPCMSnapshot {
    /// A private clone remains valid through in-place external writes, truncation and atomic replacement.
    /// Across volumes copy only the packed samples into the chosen scratch folder.
    static func read(_ file: AudioFileID, original: OriginalAudioFile, packing: PackedPCM,
                                 rate: Double, channels: Int, scratch: () throws -> URL) throws -> AudioClip? {
        var type: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout.size(ofValue: type))
        guard AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &size, &type) == noErr else { return nil }
        guard [kAudioFileWAVEType, kAudioFileRF64Type, kAudioFileAIFFType, kAudioFileAIFCType, kAudioFileCAFType].contains(type) else { return nil }
        var offset: Int64 = 0, length: UInt64 = 0
        size = 8
        guard AudioFileGetProperty(file, kAudioFilePropertyDataOffset, &size, &offset) == noErr, size == 8,
              AudioFileGetProperty(file, kAudioFilePropertyAudioDataByteCount, &size, &length) == noErr, size == 8,
              offset >= 0, let count = Int(exactly: length), count.isMultiple(of: packing.width * channels) else { return nil }
        let frames = count / (packing.width * channels)
        try AudioClip.validate(frames: frames, rate: rate, channels: channels)
        if frames == 0 { return try .silence(frames: 0, sampleRate: rate, channels: channels) }
        // Keep small inputs packed too. A later project save can write the original sample words.
        if count <= 128 * 1024 {
            let memory = AudioMemoryReservation()
            if memory.extend(by: count) {
                var data = Data(count: count)
                try data.withUnsafeMutableBytes { try readPayload(file, from: 0, into: $0) }
                let store = AudioSampleStore(snapshot: data, offset: 0, frames: frames, packing: packing, memory: memory)
                return AudioClip(store: store, frames: frames, rate: rate, channels: channels)
            }
        }
        let directory = try scratch()
        let clone = directory.appending(path: UUID().uuidString)
        if try original.clone(to: clone) {
            defer { try? FileManager.default.removeItem(at: clone) }
            let bytes = try Data(contentsOf: clone, options: .alwaysMapped)
            guard offset <= bytes.count, count <= bytes.count - Int(offset) else { throw AudioEditError.unreadableAudio }
            if contiguousPayload(bytes, offset: Int(offset), count: count, type: type) {
                AudioWorkMetrics.current?.clonedSource()
                let store = AudioSampleStore(snapshot: bytes, offset: Int(offset), frames: frames, packing: packing)
                return AudioClip(store: store, frames: frames, rate: rate, channels: channels)
            }
        }
        // When the source cannot be cloned and mapped as a single payload, copy the logical audio
        // bytes in blocks. Keep the original sample representation even on the fallback path.
        let packed = directory.appending(path: UUID().uuidString)
        let fd = open(packed.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: packed) }
        var block = [UInt8](repeating: 0, count: min(count, 256 * 1024)), copied = 0
        while copied < count {
            let length = min(count - copied, block.count)
            try block.withUnsafeMutableBytes { raw in
                let destination = UnsafeMutableRawBufferPointer(rebasing: raw.prefix(length))
                try readPayload(file, from: copied, into: destination)
                try handle.write(contentsOf: UnsafeRawBufferPointer(destination))
            }
            AudioWorkMetrics.current?.wroteScratch(length)
            copied += length
        }
        try handle.close()
        let data = try Data(contentsOf: packed, options: .alwaysMapped)
        guard data.count == count else { throw AudioEditError.unreadableAudio }
        let store = AudioSampleStore(snapshot: data, offset: 0, frames: frames, packing: packing)
        return AudioClip(store: store, frames: frames, rate: rate, channels: channels)
    }

    private static func readPayload(_ file: AudioFileID, from offset: Int, into bytes: UnsafeMutableRawBufferPointer) throws {
        var read = 0
        while read < bytes.count {
            try Task.checkCancellation()
            var length = UInt32(bytes.count - read)
            let status = AudioFileReadBytes(file, false, Int64(offset + read), &length, bytes.baseAddress! + read)
            guard (status == noErr || status == -39), length > 0 else { throw AudioEditError.unreadableAudio }
            read += Int(length)
        }
    }

    /// Only map a single on-disk payload. AudioFile may present several chunks as one logical stream.
    private static func contiguousPayload(_ bytes: Data, offset: Int, count: Int, type: AudioFileTypeID) -> Bool {
        bytes.withUnsafeBytes { raw in
            func tag(_ position: Int, _ expected: UInt32) -> Bool {
                raw.loadUnaligned(fromByteOffset: position, as: UInt32.self).bigEndian == expected
            }
            switch type {
            case kAudioFileWAVEType, kAudioFileRF64Type:
                guard offset >= 8, tag(offset - 8, 0x64617461) else { return false } // data
                let size = raw.loadUnaligned(fromByteOffset: offset - 4, as: UInt32.self).littleEndian
                if Int(size) == count { return true }
                guard type == kAudioFileRF64Type, size == UInt32.max, offset >= 44,
                      tag(12, 0x64733634) else { return false } // ds64
                return raw.loadUnaligned(fromByteOffset: 28, as: UInt64.self).littleEndian == count
            case kAudioFileCAFType:
                guard offset >= 16, tag(offset - 16, 0x64617461) else { return false }
                let size = raw.loadUnaligned(fromByteOffset: offset - 12, as: Int64.self).bigEndian
                return size >= 4 && size - 4 == count || size == -1 && count == raw.count - offset
            default:
                guard offset >= 16, tag(offset - 16, 0x53534E44) else { return false } // SSND
                let size = raw.loadUnaligned(fromByteOffset: offset - 12, as: UInt32.self).bigEndian
                return size >= 8 && Int(size - 8) == count && raw.loadUnaligned(fromByteOffset: offset - 8, as: UInt32.self) == 0
            }
        }
    }
}
