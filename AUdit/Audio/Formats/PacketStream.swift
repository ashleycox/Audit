import AudioToolbox
import Foundation

/// Confine an open AudioFile to the worker doing the read. Read fixed frame
/// count audio in bounded batches even when the packet byte sizes vary.
final class PacketStream {
    let file: AudioFileID
    let format: AudioStreamBasicDescription
    let count: Int
    let block: Int
    let valid: Int
    let delay: Int
    let cookie: Data
    private let capacity: Int

    init(_ url: URL) throws {
        var descriptor: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &descriptor) == noErr,
              let descriptor else { throw AudioEditError.unreadableAudio }
        var owned = false
        defer { if !owned { AudioFileClose(descriptor) } }
        func property<T: BitwiseCopyable>(_ key: AudioFilePropertyID, _ value: T) throws -> T {
            var result = value, size = UInt32(MemoryLayout<T>.size)
            guard AudioFileGetProperty(descriptor, key, &size, &result) == noErr,
                  size == MemoryLayout<T>.size else { throw AudioEditError.unreadableAudio }
            return result
        }
        let asbd = try property(kAudioFilePropertyDataFormat, AudioStreamBasicDescription())
        let packets = try property(kAudioFilePropertyAudioDataPacketCount, UInt64(0))
        let limit = try property(kAudioFilePropertyPacketSizeUpperBound, UInt32(0))
        let width = Int(asbd.mFramesPerPacket)
        guard (1...8192).contains(width), (1...1_048_576).contains(limit),
              packets > 0, packets < UInt64((Int.max - 65536) / width) else { throw AudioEditError.invalidFormat }
        let table = try? property(kAudioFilePropertyPacketTableInfo, AudioFilePacketTableInfo())
        let length = Int(packets) * width
        let trim = Int(table?.mPrimingFrames ?? 0)
        let padding = Int(table?.mRemainderFrames ?? 0)
        guard trim >= 0, padding >= 0, trim + padding < length,
              table == nil || table?.mNumberValidFrames == Int64(length - trim - padding) else {
            throw ToolFailure.problem("Inconsistent delay or padding in \(url.lastPathComponent). Open the waveform to check its length.")
        }
        var config = Data()
        if asbd.mFormatID == kAudioFormatMPEG4AAC {
            var size: UInt32 = 0
            guard AudioFileGetPropertyInfo(descriptor, kAudioFilePropertyMagicCookieData, &size, nil) == noErr,
                  (1...65536).contains(size) else { throw AudioEditError.invalidFormat }
            config = Data(count: Int(size))
            let status = config.withUnsafeMutableBytes {
                AudioFileGetProperty(descriptor, kAudioFilePropertyMagicCookieData, &size, $0.baseAddress!)
            }
            guard status == noErr, size == config.count else { throw AudioEditError.invalidFormat }
        }
        file = descriptor
        format = asbd
        count = Int(packets)
        block = width
        valid = length - trim - padding
        delay = trim
        cookie = config
        capacity = Int(limit)
        owned = true
    }

    deinit { AudioFileClose(file) }

    func read(_ range: Range<Int>, consume: (Int, Data, [AudioStreamPacketDescription]) throws -> Void) throws {
        guard range.lowerBound >= 0, range.upperBound <= count else { throw AudioEditError.invalidRange }
        var index = range.lowerBound
        let batch = max(1, min(1024, 262144 / capacity))
        var bytes = [UInt8](repeating: 0, count: capacity * batch)
        var descriptions = [AudioStreamPacketDescription](repeating: .init(), count: batch)
        while index < range.upperBound {
            try Task.checkCancellation()
            let requested = min(batch, range.upperBound - index)
            var n = UInt32(requested), size = UInt32(bytes.count)
            let status = AudioFileReadPacketData(file, false, &size, &descriptions, Int64(index), &n, &bytes)
            guard (status == noErr || status == kAudioFileEndOfFileError), n > 0, n <= requested,
                  size <= bytes.count else { throw AudioEditError.unreadableAudio }
            var cursor = 0
            for item in descriptions.prefix(Int(n)) {
                guard item.mStartOffset == cursor, item.mDataByteSize > 0,
                      item.mVariableFramesInPacket == 0 || item.mVariableFramesInPacket == block else {
                    throw AudioEditError.invalidFormat
                }
                cursor += Int(item.mDataByteSize)
            }
            guard cursor == size else { throw AudioEditError.unreadableAudio }
            try consume(index, Data(bytes.prefix(cursor)), Array(descriptions.prefix(Int(n))))
            index += Int(n)
        }
    }
}
