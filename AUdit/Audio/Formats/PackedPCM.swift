import Accelerate
import AudioToolbox
import Foundation

/// The byte layout reported by AudioFile for one channel's stored PCM sample.
struct PackedPCM: Sendable {
    let width: Int
    private let bits: Int
    private let floating: Bool
    private let signed: Bool
    private let bigEndian: Bool
    private let shift: Int
    private let scale: Double

    /// CAF represents full-width signed integer and IEEE floating-point PCM in either byte order.
    var cafFlags: AudioFormatFlags? {
        guard bits == width * 8, floating || signed else { return nil }
        let numeric = floating ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger
        return numeric | kAudioFormatFlagIsPacked | (bigEndian && width > 1 ? kAudioFormatFlagIsBigEndian : 0)
    }

    init(_ description: AudioStreamBasicDescription) throws {
        bits = Int(description.mBitsPerChannel)
        let channels = Int(description.mChannelsPerFrame)
        // Derive per-sample width from the complete interleaved frame stride. Bit depth can be
        // smaller than the width when the format stores padding bits.
        let stride = Int(description.mBytesPerFrame)
        let flags = description.mFormatFlags
        guard description.mFramesPerPacket == 1, channels > 0, stride > 0, stride.isMultiple(of: channels),
              channels == 1 || flags & kAudioFormatFlagIsNonInterleaved == 0 else { throw AudioEditError.unsupportedEncoding("PCM sample packing") }
        width = stride / channels
        floating = flags & kAudioFormatFlagIsFloat != 0
        signed = flags & kAudioFormatFlagIsSignedInteger != 0
        bigEndian = flags & kAudioFormatFlagIsBigEndian != 0
        guard width <= 8, bits > 0, bits <= width * 8,
              floating ? bits == width * 8 && (bits == 32 || bits == 64) : bits <= 32 else {
            throw AudioEditError.unsupportedEncoding("PCM sample packing")
        }
        shift = !floating && flags & kAudioFormatFlagIsAlignedHigh != 0 ? width * 8 - bits : 0
        scale = 1 / Double(UInt64(1) << (bits - 1))
    }

    func decode(_ source: UnsafeRawPointer, count: Int) -> [Double] {
        var values = [Double](repeating: 0, count: count)
        guard count > 0 else { return values }
        values.withUnsafeMutableBufferPointer { buffer in
            let out = buffer.baseAddress!
            // Both supported Mac architectures use little-endian PCM natively.
            if !bigEndian && bits == width * 8 && Int(bitPattern: source).isMultiple(of: width) {
                let length = vDSP_Length(count)
                switch (floating, signed, bits) {
                case (true, _, 64):
                    UnsafeMutableRawPointer(out).copyMemory(from: source, byteCount: count * 8)
                    return
                case (true, _, 32):
                    vDSP_vspdp(source.assumingMemoryBound(to: Float.self), 1, out, 1, length)
                    return
                case (false, true, 16):
                    vDSP_vflt16D(source.assumingMemoryBound(to: Int16.self), 1, out, 1, length)
                case (false, true, 32):
                    vDSP_vflt32D(source.assumingMemoryBound(to: Int32.self), 1, out, 1, length)
                default: break
                }
                if !floating && signed && (bits == 16 || bits == 32) {
                    var factor = scale
                    vDSP_vsmulD(out, 1, &factor, out, 1, length)
                    return
                }
            }
            let bytes = source.assumingMemoryBound(to: UInt8.self)
            for i in 0..<count {
                var word: UInt64 = 0
                for byte in 0..<width {
                    let shift = (bigEndian ? width - 1 - byte : byte) * 8
                    word |= UInt64(bytes[i * width + byte]) << shift
                }
                word >>= shift
                if floating { out[i] = bits == 32 ? Double(Float(bitPattern: UInt32(word))) : Double(bitPattern: word) }
                else if signed {
                    let extend = 64 - bits
                    out[i] = Double(Int64(bitPattern: word << extend) >> extend) * scale
                } else {
                    out[i] = Double(word & ((1 << bits) - 1)) * scale - 1
                }
            }
        }
        return values
    }
}
