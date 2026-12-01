import Foundation
import AudioToolbox

enum OggCodec {
    private typealias ReadOpen = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<Int32>,
        UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int64>) -> OpaquePointer?
    private typealias Read = @convention(c) (OpaquePointer, UnsafeMutablePointer<Float>, Int32) -> Int32
    private typealias TagCount = @convention(c) (OpaquePointer) -> Int32
    private typealias Tag = @convention(c) (OpaquePointer, Int32, UnsafeMutablePointer<Int32>) -> UnsafePointer<CChar>?
    private typealias Open = @convention(c) (UnsafePointer<CChar>, Int32, Int32, Int32,
        UnsafePointer<UnsafePointer<CChar>?>?, Int32, Int32, Float) -> OpaquePointer?
    private typealias Write = @convention(c) (OpaquePointer, UnsafePointer<Float>, Int32) -> Int32
    private typealias Finish = @convention(c) (OpaquePointer) -> Int32
    private typealias Close = @convention(c) (OpaquePointer) -> Void

    private static let routes: [[Int]] = [[], [0], [0, 1], [0, 2, 1], [0, 1, 2, 3],
        [0, 2, 1, 3, 4], [0, 2, 1, 5, 3, 4], [0, 2, 1, 6, 5, 3, 4], [0, 2, 1, 7, 5, 6, 3, 4]]

    enum Mapping: Int32 {
        case vorbis = -1, monoOrStereo = 0, surround = 1, discrete = 255

        func route(channels: Int) -> [Int] {
            self == .discrete ? Array(0..<channels) : OggCodec.routes[channels]
        }

        static func discreteLayout(channels: Int) -> Data {
            [kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels), 0, 0].withUnsafeBytes { Data($0) }
        }

        static func forOpus(_ clip: AudioClip) -> Mapping {
            if clip.sourceFormat?.channelLayout == discreteLayout(channels: clip.channelCount) { return .discrete }
            if clip.channelCount <= 2 { return .monoOrStereo }
            return StereoDownmix.labels(clip) == nil ? .discrete : .surround
        }
    }

    struct Format {
        var mapping: Mapping
        var opus: Bool { mapping != .vorbis }
        var sampleRate: Double
        var channels: Int
        var frames: Int
    }

    private static func withReader<T>(_ url: URL, body: (BundledCodec, OpaquePointer, Format) throws -> T) throws -> T {
        let library = try BundledCodec("libAUditOgg.dylib")
        defer { withExtendedLifetime(library) {} }
        let open = try library.function("audio_ogg_read_open_mapped", ReadOpen.self)
        let close = try library.function("audio_ogg_reader_close", Close.self)
        var family: Int32 = -1, rate: Int32 = 0, channels: Int32 = 0
        var frames: Int64 = 0
        guard let reader = open(url.path, &family, &rate, &channels, &frames) else {
            throw AudioEditError.unreadableAudio
        }
        defer { close(reader) }
        guard frames >= 0, (1...8).contains(channels), let mapping = Mapping(rawValue: family) else {
            throw AudioEditError.unreadableAudio
        }
        return try body(library, reader, Format(mapping: mapping, sampleRate: Double(rate), channels: Int(channels), frames: Int(frames)))
    }

    static func format(of url: URL) throws -> Format {
        try withReader(url) { _, _, format in format }
    }

    static func sourceBitrate(_ url: URL) throws -> Int {
        try withReader(url) { library, reader, _ in
            let read = try library.function("audio_ogg_source_bitrate", TagCount.self)
            return Int(read(reader))
        }
    }

    static func read(_ url: URL) throws -> AudioClip {
        try withReader(url) { library, reader, format in
            let read = try library.function("audio_ogg_read", Read.self)
            let tagCount = try library.function("audio_ogg_tag_count", TagCount.self)
            let tagAt = try library.function("audio_ogg_tag", Tag.self)
            let spool = try AudioSpool(sampleRate: format.sampleRate, channels: format.channels)
            var samples = [Float](repeating: 0, count: 8_192 * format.channels)
            // Xiph channel order differs from the WAVE order used for editor
            // channels in surround files. Map once while decoding.
            let route = format.mapping.route(channels: format.channels)
            while true {
                try Task.checkCancellation()
                let count = read(reader, &samples, 8_192)
                guard count >= 0, count <= 8_192 else { throw AudioEditError.unreadableAudio }
                if count == 0 { break }
                var output = [Double](repeating: 0, count: Int(count) * format.channels)
                for frame in 0..<Int(count) {
                    let offset = frame * format.channels
                    for channel in route.indices { output[offset + channel] = Double(samples[offset + route[channel]]) }
                }
                try spool.append(output)
            }
            var clip = try spool.finish()
            guard clip.frameCount == format.frames else { throw AudioEditError.unreadableAudio }
            var comments = [String]()
            var info = [String: String]()
            let tagTotal = tagCount(reader)
            guard tagTotal >= 0 else { throw AudioEditError.unreadableAudio }
            for index in 0..<tagTotal {
                var length: Int32 = 0
                guard let text = tagAt(reader, index, &length), length >= 0 else { throw AudioEditError.unreadableAudio }
                let value = String(decoding: UnsafeRawBufferPointer(start: text, count: Int(length)), as: UTF8.self)
                comments.append(value)
                if let equal = value.firstIndex(of: "=") {
                    info[value[..<equal].lowercased()] = String(value[value.index(after: equal)...])
                }
            }
            let tags = try PropertyListEncoder().encode(comments)
            let layout = format.mapping == .discrete ? Mapping.discreteLayout(channels: format.channels)
                : StereoDownmix.standardFileLayout(channels: format.channels)
            clip.sourceFormat = .init(fileExtension: url.pathExtension.lowercased(),
                                      formatID: format.opus ? kAudioFormatOpus : 0x766f7262 /* vorb */, bits: 0,
                                      floatingPoint: false, metadata: info, channelLayout: layout,
                                      containerTags: ["Ogg comments": tags])
            return clip
        }
    }

    static func encode(_ clip: AudioClip, to url: URL, settings: EncoderSettings) throws {
        let opus = settings.encoding == .opus
        guard (1...8).contains(clip.channelCount), let sampleRate = Int32(exactly: clip.sampleRate),
              (8_000...192_000).contains(sampleRate) else {
            throw AudioEditError.unsupportedEncoding("Ogg export supports one to eight channels from 8 to 192 kHz.")
        }
        let library = try BundledCodec("libAUditOgg.dylib")
        defer { withExtendedLifetime(library) {} }
        let open = try library.function("audio_ogg_open_mapped", Open.self)
        let write = try library.function("audio_ogg_write", Write.self)
        let finish = try library.function("audio_ogg_finish", Finish.self)
        let close = try library.function("audio_ogg_close", Close.self)
        let keys = ["artist": "ARTIST", "album": "ALBUM", "title": "TITLE", "genre": "GENRE",
                    "track number": "TRACKNUMBER", "comments": "COMMENT", "year": "DATE", "copyright": "COPYRIGHT"]
        let comments: [String]
        if let data = clip.sourceFormat?.containerTags["Ogg comments"] {
            comments = try PropertyListDecoder().decode([String].self, from: data)
        } else {
            comments = (clip.sourceFormat?.metadata ?? [:]).compactMap { name, value in
                keys[name.lowercased()].map { $0 + "=" + value }
            }
        }
        let tags = comments.map { strdup($0) }
        defer { tags.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = tags.map { pointer in pointer.map { UnsafePointer($0) } }
        let mapping: Mapping = opus ? .forOpus(clip) : .vorbis
        // The mapping fixes the file's channel order. Convert editor-ordered samples when writing
        // so they decode back into the same channel positions.
        let route = mapping.route(channels: clip.channelCount)
        let writer = pointers.withUnsafeBufferPointer { values in
            open(url.path, mapping.rawValue, sampleRate, Int32(clip.channelCount), values.baseAddress, Int32(values.count),
                 Int32(settings.bitrate), Float(settings.vorbisQuality) / 100)
        }
        guard let writer else { throw AudioEditError.unsupportedEncoding(opus ? "Ogg Opus" : "Ogg Vorbis") }
        defer { close(writer) }
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(start + 8_192, clip.frameCount)
            let input = clip.interleaved(range)
            var encoded = [Float](repeating: 0, count: input.count)
            for index in input.indices {
                let channel = index % clip.channelCount
                encoded[index - channel + route[channel]] = Float(input[index])
            }
            guard write(writer, encoded, Int32(range.count)) == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
        guard finish(writer) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
