import AVFAudio
import AudioToolbox
import Foundation

extension EncoderSettings {
    /// Audio containers do not in general store the original encoder's private quality settings.
    /// Match the recorded parameters; use the measured average when a lossy stream omits a target.
    static func source(at url: URL, clip: AudioClip) throws -> Self {
        let encoding = try AudioFiles.inferredEncoding(url, clip: clip)
        var options = Self(encoding: encoding)
        switch encoding {
        case .wave, .aiff, .flac, .alac:
            if let source = clip.sourceFormat {
                options.sampleType = options.sampleTypes.first {
                    $0.bits == source.bits && (($0 == .float32 || $0 == .float64) == source.floatingPoint)
                } ?? .source
            }
        case .aac:
            if let id = clip.sourceFormat?.formatID, Self.aacFormats.contains(id) { options.sourceAACFormatID = id }
            let target = Self.aacTargetBitrate(of: url) ?? Self.bitRate(of: url)
            if target > 0 {
                let pcm = AVAudioFormat(standardFormatWithSampleRate: clip.sampleRate, channels: UInt32(clip.channelCount))
                let format = AVAudioFormat(settings: [AVFormatIDKey: options.sourceAACFormatID ?? kAudioFormatMPEG4AAC,
                                                       AVNumberOfChannelsKey: clip.channelCount, AVSampleRateKey: clip.sampleRate])
                if let pcm, let format, let rates = AVAudioConverter(from: pcm, to: format)?.applicableEncodeBitRates {
                    options.bitrate = rates.map(\.intValue).min { abs($0 - target) < abs($1 - target) } ?? 0
                }
            }
        case .mp3:
            let measured = Self.bitRate(of: url)
            if measured > 0 {
                options.mp3Mode = .average
                options.bitrate = max(8, min(320, (measured + 500) / 1000)) * 1000
            }
            try MP3Encoder.readSettings(at: url, into: &options)
        case .opus, .vorbis:
            let bitrate = try OggCodec.sourceBitrate(url)
            if encoding == .opus {
                // The measured average of silence can fall below the legal target of 500 bps.
                options.bitrate = bitrate > 0 ? min(512_000, max(500, bitrate)) : 0
            } else { options.bitrate = max(0, min(2_048_000, bitrate)) }
        }
        return options
    }

    private static func aacTargetBitrate(of url: URL) -> Int? {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return nil }
        defer { AudioFileClose(file) }
        var size: UInt32 = 0
        guard AudioFileGetPropertyInfo(file, kAudioFilePropertyMagicCookieData, &size, nil) == noErr,
              (1...65_536).contains(size) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        guard AudioFileGetProperty(file, kAudioFilePropertyMagicCookieData, &size, &bytes) == noErr else { return nil }

        // ISO/IEC 14496-1 ES_Descriptor and DecoderConfigDescriptor use 7-bit length groups.
        func payload(tag: UInt8, at start: Int, end: Int) -> Range<Int>? {
            guard start < end, bytes[start] == tag else { return nil }
            var offset = start + 1, length = 0
            for _ in 0..<4 where offset < end {
                let part = bytes[offset]
                length = (length << 7) | Int(part & 0x7f)
                offset += 1
                if part & 0x80 == 0 { return length <= end - offset ? offset..<(offset + length) : nil }
            }
            return nil
        }
        guard let stream = payload(tag: 3, at: 0, end: bytes.count), stream.count >= 3 else { return nil }
        // Optional MPEG-4 ES descriptor fields change the location of the decoder configuration.
        // Walk their encoded lengths before attempting to read the bitrate.
        let flags = bytes[stream.lowerBound + 2]
        var next = stream.lowerBound + 3
        if flags & 0x80 != 0 { next += 2 }
        if flags & 0x40 != 0 {
            guard next < stream.upperBound else { return nil }
            next += 1 + Int(bytes[next])
        }
        if flags & 0x20 != 0 { next += 2 }
        guard let config = payload(tag: 4, at: next, end: stream.upperBound), config.count >= 13 else { return nil }
        let first = config.lowerBound + 9
        let average = bytes[first..<(first + 4)].reduce(0) { ($0 << 8) | Int($1) }
        return average > 0 ? average : nil
    }

    private static func bitRate(of url: URL) -> Int {
        var handle: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &handle) == noErr, let handle else { return 0 }
        defer { AudioFileClose(handle) }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioFileGetProperty(handle, kAudioFilePropertyBitRate, &size, &value) == noErr else { return 0 }
        return Int(value)
    }
}

extension MP3Encoder {
    /// Read the first Layer III frame after any ID3v2 tag. A LAME tag records the encoding mode,
    /// the Xing quality scale, and a single-byte CBR/ABR target. Other encoders may omit the tag.
    static func readSettings(at url: URL, into options: inout EncoderSettings) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let id3 = try file.read(upToCount: 10) ?? Data()
        var start: UInt64 = 0
        if id3.count == 10 && id3.starts(with: "ID3".utf8) {
            guard id3[6..<10].allSatisfy({ $0 < 128 }) else { return }
            let tagSize = id3[6..<10].reduce(UInt64(0)) { ($0 << 7) | UInt64($1) }
            start = 10 + tagSize + (id3[3] == 4 && id3[5] & 0x10 != 0 ? 10 : 0)
        }
        try file.seek(toOffset: start)
        let bytes = try file.read(upToCount: 2048) ?? Data()
        guard bytes.count >= 200, bytes[0] == 0xff, bytes[1] & 0xe6 == 0xe2 else { return }
        let version = (bytes[1] >> 3) & 3
        guard version != 1 else { return }
        let mono = bytes[3] >> 6 == 3
        let sideInfo = version == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        let tag = 4 + sideInfo
        let signature = String(decoding: bytes[tag..<(tag + 4)], as: UTF8.self)
        let rates = version == 3 ? [0,32,40,48,56,64,80,96,112,128,160,192,224,256,320,0] :
            [0,8,16,24,32,40,48,56,64,80,96,112,128,144,160,0]
        let headerRate = rates[Int(bytes[2] >> 4)] * 1000
        // Older CBR encoders often wrote no Info tag. Check packet headers at actual frame
        // boundaries and the whole-file estimate before identifying an untagged stream as CBR.
        if signature != "Info" && signature != "Xing", headerRate > 0,
           abs(options.bitrate - headerRate) <= max(1000, headerRate / 40) {
            let sampleIndex = Int((bytes[2] >> 2) & 3)
            let frequencies = [44_100, 48_000, 32_000]
            if sampleIndex < frequencies.count {
                let rate = frequencies[sampleIndex] / (version == 3 ? 1 : version == 2 ? 2 : 4)
                var offset = 0, packets = 0
                while offset + 4 <= bytes.count && bytes[offset] == 0xff
                    && bytes[offset + 1] & 0xfe == bytes[1] & 0xfe
                    && bytes[offset + 2] & 0xfc == bytes[2] & 0xfc {
                    packets += 1
                    let padding = Int((bytes[offset + 2] >> 1) & 1)
                    offset += (version == 3 ? 144 : 72) * headerRate / rate + padding
                }
                if packets >= 2 && offset + 4 > bytes.count {
                    options.mp3Mode = .constant
                    options.bitrate = headerRate
                }
            }
        }
        if signature == "Info", headerRate > 0 {
            options.mp3Mode = .constant
            options.bitrate = headerRate
        }
        guard signature == "Info" || signature == "Xing" else { return }
        let flags = bytes[tag + 7]
        var offset = tag + 8
        if flags & 1 != 0 { offset += 4 }
        if flags & 2 != 0 { offset += 4 }
        if flags & 4 != 0 { offset += 100 }
        var quality: Int?
        if flags & 8 != 0 {
            let value = bytes[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
            if value <= 100 { quality = min(9, (100 - value) / 10) }
            offset += 4
        }
        guard bytes[offset..<(offset + 4)].elementsEqual("LAME".utf8) else { return }
        let method = bytes[offset + 9] & 0x0f
        let bitrate = Int(bytes[offset + 20])
        switch method {
        case 1:
            options.mp3Mode = .constant
            options.bitrate = headerRate
        case 2:
            options.mp3Mode = .average
            if (8...254).contains(bitrate) { options.bitrate = bitrate * 1000 }
        case 3...6:
            options.mp3Mode = .variable
            options.mp3Quality = quality ?? 2
        default: break
        }
    }
}
