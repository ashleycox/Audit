import Foundation

/// Load the encoder supplied inside this application. Each export owns a new encoder
/// instance and releases it before unloading the library.
enum MP3Encoder {
    private typealias Handle = OpaquePointer
    private typealias Init = @convention(c) () -> Handle?
    private typealias SetInt = @convention(c) (Handle, Int32) -> Int32
    private typealias Action = @convention(c) (Handle) -> Int32
    private typealias Encode = @convention(c) (Handle, UnsafePointer<Float>, UnsafePointer<Float>,
                                               Int32, UnsafeMutablePointer<UInt8>, Int32) -> Int32
    private typealias Flush = @convention(c) (Handle, UnsafeMutablePointer<UInt8>, Int32) -> Int32
    private typealias Tag = @convention(c) (Handle, UnsafeMutablePointer<UInt8>, Int) -> Int

    static func encode(_ clip: AudioClip, to url: URL, settings: EncoderSettings) throws {
        guard (1...2).contains(clip.channelCount), let rate = Int32(exactly: clip.sampleRate),
              [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000].contains(rate) else {
            throw AudioEditError.unsupportedEncoding("MP3 requires mono or stereo audio at a supported sample rate.")
        }
        let library = try BundledCodec("libmp3lame.dylib")
        defer { withExtendedLifetime(library) {} }
        let allocate = try library.function("lame_init", Init.self)
        let close = try library.function("lame_close", Action.self)
        guard let encoder = allocate() else { throw AudioEditError.invalidFormat }
        defer { _ = close(encoder) }

        let setRate = try library.function("lame_set_in_samplerate", SetInt.self)
        let setOutputRate = try library.function("lame_set_out_samplerate", SetInt.self)
        let setChannels = try library.function("lame_set_num_channels", SetInt.self)
        let setVBR = try library.function("lame_set_VBR", SetInt.self)
        let setQuality = try library.function("lame_set_VBR_q", SetInt.self)
        let initialize = try library.function("lame_init_params", Action.self)
        let configured: Bool
        switch settings.mp3Mode {
        case .variable:
            configured = setVBR(encoder, 4) == 0 && setQuality(encoder, Int32(settings.mp3Quality)) == 0
        case .constant:
            let setBitrate = try library.function("lame_set_brate", SetInt.self)
            let kbps = settings.bitrate == 0 ? 128 : settings.bitrate / 1000
            let supported = rate >= 32_000 ? [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] :
                [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
            guard supported.contains(kbps) else {
                throw AudioEditError.unsupportedEncoding("This MP3 bitrate is unavailable at the selected sample rate.")
            }
            configured = setVBR(encoder, 0) == 0 && setBitrate(encoder, Int32(kbps)) == 0
        case .average:
            let setBitrate = try library.function("lame_set_VBR_mean_bitrate_kbps", SetInt.self)
            let kbps = settings.bitrate == 0 ? 128 : settings.bitrate / 1000
            configured = (8...320).contains(kbps) && setVBR(encoder, 3) == 0 && setBitrate(encoder, Int32(kbps)) == 0
        }
        guard setRate(encoder, rate) == 0, setOutputRate(encoder, rate) == 0, setChannels(encoder, Int32(clip.channelCount)) == 0,
              configured, initialize(encoder) >= 0 else {
            throw AudioEditError.unsupportedEncoding("MP3 sample rate or channels")
        }
        let encode = try library.function("lame_encode_buffer_ieee_float", Encode.self)
        let flush = try library.function("lame_encode_flush", Flush.self)
        let tag = try library.function("lame_get_lametag_frame", Tag.self)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        var bytes = [UInt8](repeating: 0, count: 18_432)
        let capacity = Int32(bytes.count)
        func append(_ count: Int32) throws {
            guard count >= 0, count <= capacity else { throw AudioEditError.unreadableAudio }
            try file.write(contentsOf: bytes.prefix(Int(count)))
        }
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(start + 8_192, clip.frameCount)
            let left = clip.samples(channel: 0, in: range)
            let right = clip.channelCount == 1 ? left : clip.samples(channel: 1, in: range)
            let count = encode(encoder, left, right, Int32(range.count), &bytes, capacity)
            try append(count)
        }
        let remainder = flush(encoder, &bytes, capacity)
        try append(remainder)
        // The finalized LAME tag depends on the frames encoded and the data flushed. Retrieve it
        // after flushing and use it to update the beginning of the staged output.
        let length = tag(encoder, &bytes, Int(capacity))
        guard length > 0, length <= capacity else { throw AudioEditError.unreadableAudio }
        try file.seek(toOffset: 0)
        try file.write(contentsOf: bytes.prefix(length))
        try file.close()
    }
}
