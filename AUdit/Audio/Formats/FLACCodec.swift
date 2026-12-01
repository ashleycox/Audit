import Foundation
import AudioToolbox

enum FLACCodec {
    private typealias Received = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<UnsafePointer<Int32>?>,
                                                 UInt32, UInt32, UInt32) -> Int32
    private typealias Decode = @convention(c) (UnsafePointer<CChar>, Received, UnsafeMutableRawPointer) -> Int32
    private typealias Open = @convention(c) (UnsafePointer<CChar>, UInt32, UInt32, UInt32, UInt64, UInt32) -> OpaquePointer?
    private typealias Write = @convention(c) (OpaquePointer, UnsafePointer<Int32>, UInt32) -> Int32
    private typealias Finish = @convention(c) (OpaquePointer) -> Int32
    private typealias Close = @convention(c) (OpaquePointer) -> Void

    struct Format {
        var rate: Double, channels: Int, bits: Int, frames: Int
    }

    static func format(of url: URL) throws -> Format {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 42), header.count == 42,
              header.prefix(4) == Data("fLaC".utf8), header[4] & 0x7f == 0, header[7] == 34 else {
            throw AudioEditError.unreadableAudio
        }
        let field = header[18..<26].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let format = Format(rate: Double(field >> 44), channels: Int((field >> 41) & 7) + 1,
                            bits: Int((field >> 36) & 31) + 1, frames: Int(field & 0xf_ffff_ffff))
        guard format.rate > 0, format.bits >= 4 else { throw AudioEditError.invalidFormat }
        return format
    }

    private final class Sink {
        let spool: AudioSpool
        let format: Format
        var error: Error?
        init(format: Format) throws {
            self.format = format
            self.spool = try AudioSpool(sampleRate: format.rate, channels: format.channels)
        }
    }

    static func read(_ url: URL) throws -> AudioClip {
        let format = try format(of: url)
        let library = try BundledCodec("libAUditFLAC.dylib")
        defer { withExtendedLifetime(library) {} }
        let read = try library.function("audio_flac_read", Decode.self)
        let sink = try Sink(format: format)
        let result = read(url.path, { context, planes, frames, channels, bits in
            // The decoder calls this synchronously on the calling worker thread.
            let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
            do {
                try Task.checkCancellation()
                guard channels == sink.format.channels, bits == sink.format.bits else { throw AudioEditError.invalidFormat }
                let scale = pow(2, Double(bits - 1))
                var block = [Double](repeating: 0, count: Int(frames) * Int(channels))
                for ch in 0..<Int(channels) {
                    guard let plane = planes[ch] else { throw AudioEditError.invalidFormat }
                    for index in 0..<Int(frames) { block[index * Int(channels) + ch] = Double(plane[index]) / scale }
                }
                try sink.spool.append(block)
                return 0
            } catch { sink.error = error; return -1 }
        }, Unmanaged.passUnretained(sink).toOpaque())
        // The C decoder callback signals failure with a return code. Preserve the Swift error on
        // the sink so the caller can see why processing stopped.
        if let error = sink.error { throw error }
        guard result == 0 else { throw AudioEditError.unreadableAudio }
        let clip = try sink.spool.finish()
        // A zero total count is permitted for an unseekable encoder input.
        guard format.frames == 0 || clip.frameCount == format.frames else { throw AudioEditError.unreadableAudio }
        return clip
    }

    /// A valid STREAMINFO header alone cannot detect damaged metadata boundaries
    /// or a corrupted payload. libFLAC verifies the stream MD5 while decoding.
    static func verify(_ url: URL, against clip: AudioClip) throws {
        let format = try format(of: url)
        guard format.rate == clip.sampleRate, format.channels == clip.channelCount, format.frames == clip.frameCount else {
            throw AudioEditError.unreadableAudio
        }
        let library = try BundledCodec("libAUditFLAC.dylib")
        defer { withExtendedLifetime(library) {} }
        let decode = try library.function("audio_flac_read", Decode.self)
        var frames = 0
        let status = withUnsafeMutablePointer(to: &frames) { counter in
            decode(url.path, { context, _, length, _, _ in
                guard !Task.isCancelled else { return -1 }
                let count = context.assumingMemoryBound(to: Int.self)
                let (total, overflow) = count.pointee.addingReportingOverflow(Int(length))
                guard !overflow else { return -1 }
                count.pointee = total
                return 0
            }, counter)
        }
        try Task.checkCancellation()
        guard status == 0, frames == clip.frameCount else { throw AudioEditError.unreadableAudio }
    }

    static func encode(_ clip: AudioClip, to url: URL, settings: EncoderSettings, dither: Bool) throws {
        let depth = settings.integerDepth(for: clip)
        guard (4...32).contains(depth), (1...8).contains(clip.channelCount),
              let rate = UInt32(exactly: clip.sampleRate), rate > 0, rate <= 655_350,
              clip.frameCount <= 0xf_ffff_ffff else { throw AudioEditError.unsupportedEncoding("FLAC sample rate, channels, or duration") }
        let library = try BundledCodec("libAUditFLAC.dylib")
        defer { withExtendedLifetime(library) {} }
        let open = try library.function("audio_flac_open_configured", Open.self)
        let write = try library.function("audio_flac_write", Write.self)
        let finish = try library.function("audio_flac_finish", Finish.self)
        let close = try library.function("audio_flac_close", Close.self)
        guard let encoder = open(url.path, rate, UInt32(clip.channelCount), UInt32(depth), UInt64(clip.frameCount), UInt32(settings.flacCompression)) else {
            throw AudioEditError.unsupportedEncoding("FLAC")
        }
        defer { close(encoder) }
        var quantizer = PCMQuantizer(bits: depth, dither: dither)
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(clip.frameCount, start + 8_192)
            let pcm = clip.interleaved(range).map { value in
                Int32(quantizer.quantize(value))
            }
            guard write(encoder, pcm, UInt32(range.count)) == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
        guard finish(encoder) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
