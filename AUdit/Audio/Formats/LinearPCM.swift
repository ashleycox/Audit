import AudioToolbox
import Foundation

/// Read and write on-disk samples directly. Some system sample converters pass
/// through Float32 even for a Float64 client, losing low bits from 32-bit PCM.
enum LinearPCM {
    static func read(_ url: URL, scratch: @escaping () throws -> URL = { WorkingFolders.scratch() }) throws -> AudioClip {
        let original = OriginalAudioFile(url)
        var file: AudioFileID?
        try check(AudioFileOpenURL(url as CFURL, .readPermission, 0, &file))
        guard let file else { throw AudioEditError.unreadableAudio }
        defer { AudioFileClose(file) }
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: description))
        try check(AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &description))
        guard description.mFormatID == kAudioFormatLinearPCM else { throw AudioEditError.unreadableAudio }
        let packing = try PackedPCM(description)
        let channels = Int(description.mChannelsPerFrame), stride = Int(description.mBytesPerFrame)
        if let original, let clip = try LinearPCMSnapshot.read(file, original: original, packing: packing,
                                                           rate: description.mSampleRate, channels: channels, scratch: scratch) {
            try original.verifyOpenedPath()
            return clip
        }
        var offset: Int64 = 0
        let block = max(1, min(8_192, (1 << 20) / stride))
        var bytes = [UInt8](repeating: 0, count: block * stride)
        let spool = try AudioSpool(sampleRate: description.mSampleRate, channels: channels, scratch: scratch)
        while true {
            try Task.checkCancellation()
            var count = UInt32(bytes.count)
            let status = AudioFileReadBytes(file, false, offset, &count, &bytes)
            guard status == noErr || status == -39 else { try check(status); break }
            guard count > 0 else { break }
            guard Int(count).isMultiple(of: stride) else { throw AudioEditError.unreadableAudio }
            let values = bytes.withUnsafeBytes { packing.decode($0.baseAddress!, count: Int(count) / packing.width) }
            try spool.append(values)
            offset += Int64(count)
        }
        try original?.verifyOpenedPath()
        return try spool.finish()
    }

    static func write(_ clip: AudioClip, to url: URL, wave: Bool, settings: EncoderSettings, dither: Bool) throws {
        let source = clip.sourceFormat
        let floatDepth = settings.floatDepth(for: clip)
        let floating = floatDepth != nil
        let bits = floatDepth ?? settings.integerDepth(for: clip)
        guard accepts(bits: bits, float: floating),
              clip.channelCount <= Int(UInt32.max) / (bits / 8) else { throw AudioEditError.invalidFormat }
        let width = bits / 8
        let strideBytes = clip.channelCount * width
        // | bits > 8 | Eight-bit WAVE samples are unsigned with a midpoint bias. Wider integer WAVE
        // samples and integer AIFF samples are signed.
        let signed = !wave || bits > 8
        var quantizer = PCMQuantizer(bits: bits, dither: dither)
        let bytes = Int64(clip.frameCount) * Int64(strideBytes)
        let oversized = bytes > Int64(UInt32.max) - 1_048_576
        if oversized && !wave { throw AudioEditError.unsupportedEncoding("AIFF has a 4 GB size limit.") }
        // Core Audio writes ordinary RIFF while it fits. Its RF64 writer reserves
        // a ds64-sized JUNK chunk so adding markers or tags can also cross 4 GiB.
        let reserveRF64 = oversized || !clip.cuePoints.isEmpty || source?.containerTags.isEmpty == false
        let type: AudioFileTypeID = wave
            ? (reserveRF64 ? kAudioFileRF64Type : kAudioFileWAVEType)
            : (floating ? kAudioFileAIFCType : kAudioFileAIFFType)
        var flags = kAudioFormatFlagIsPacked
        if !wave { flags |= kAudioFormatFlagIsBigEndian }
        if floating { flags |= kAudioFormatFlagIsFloat } else if signed { flags |= kAudioFormatFlagIsSignedInteger }
        var description = AudioStreamBasicDescription(mSampleRate: clip.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags, mBytesPerPacket: UInt32(strideBytes), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(strideBytes), mChannelsPerFrame: UInt32(clip.channelCount),
            mBitsPerChannel: UInt32(bits), mReserved: 0)
        var id: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, type, &description, .eraseFile, &id))
        guard let file = id else { throw AudioEditError.invalidFormat }
        var opened = true
        defer { if opened { AudioFileClose(file) } }
        if let layout = source?.channelLayout, !layout.isEmpty {
            try layout.withUnsafeBytes { buffer in
                try check(AudioFileSetProperty(file, kAudioFilePropertyChannelLayout, UInt32(buffer.count), buffer.baseAddress!))
            }
        }
        let block = max(1, min(8_192, (1 << 20) / strideBytes))
        for start in stride(from: 0, to: clip.frameCount, by: block) {
            try Task.checkCancellation()
            let range = start..<min(start + block, clip.frameCount)
            let values = clip.interleaved(range)
            var payload = [UInt8](repeating: 0, count: values.count * width)
            for i in values.indices {
                let word: UInt64
                if floating {
                    word = bits == 32 ? UInt64(Float(values[i]).bitPattern) : values[i].bitPattern
                } else {
                    let integer = quantizer.quantize(values[i])
                    word = signed ? UInt64(bitPattern: integer) : UInt64(integer + 128)
                }
                for byte in 0..<width {
                    let shift = (wave ? byte : width - 1 - byte) * 8
                    payload[i * width + byte] = UInt8(truncatingIfNeeded: word >> shift)
                }
            }
            var packets = UInt32(range.count)
            let status = AudioFileWritePackets(file, false, UInt32(payload.count), nil, Int64(start), &packets, payload)
            try check(status)
            guard packets == range.count else { throw CocoaError(.fileWriteUnknown) }
        }
        let closed = AudioFileClose(file)
        opened = false
        try check(closed)
    }

    private static func accepts(bits: Int, float: Bool) -> Bool {
        float ? [32, 64].contains(bits) : [8, 16, 24, 32].contains(bits)
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
