import CryptoKit
import Foundation

extension CompressedEdit {
    /// MPEG-1 Layer III can keep up to 511 bytes of the next frame's
    /// compressed payload in earlier packets. Bring those bytes forward
    /// at a splice without decoding or requantising the audio.
    func copyMP3(to url: URL) throws -> SHA256.Digest {
        guard let origin = pieces.first?.source, origin.block == 1152, [32000, 44100, 48000].contains(origin.rate),
              let rate = Int(exactly: origin.rate) else { throw MP3Splice.incompatible }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let side = origin.channels == 1 ? 21 : 36
        var header = Data(count: 144000 * 128 / rate)
        try file.write(contentsOf: header)
        var digest = SHA256(), checksum: UInt16 = 0
        var total = header.count, offsets = [UInt32]()
        var previous: Piece?
        for part in pieces {
            let contiguous = previous?.source.revision == part.source.revision && previous?.packets.upperBound == part.packets.lowerBound
            previous = part
            let input = try PacketStream(part.source.url)
            var reservoir = Data()
            // At 48 kHz even a 32 kb/s stereo frame contributes 60 bytes.
            // Ten packets cover the maximum legal backwards distance.
            let first = part.packets.lowerBound
            try input.read(max(0, first - 10)..<part.packets.upperBound) { index, bytes, descriptions in
                var batch = Data()
                for (i, description) in descriptions.enumerated() {
                    let start = Int(description.mStartOffset)
                    var packet = bytes.subdata(in: start..<(start + Int(description.mDataByteSize)))
                    guard packet.count > side, packet[0] == 0xff, packet[1] == 0xfb,
                          (packet[3] >> 6 == 3) == (side == 21) else { throw MP3Splice.incompatible }
                    if index + i < first {
                        reservoir.append(packet.dropFirst(side))
                        reservoir = Data(reservoir.suffix(511))
                        continue
                    }
                    if index + i == first, !contiguous {
                        packet = try MP3Splice.independent(packet, preceding: reservoir, side: side, rate: rate)
                    }
                    if offsets.isEmpty {
                        header.replaceSubrange(0..<4, with: packet.prefix(4))
                        header[2] = (header[2] & 0x0c) | 0x90
                    }
                    guard let offset = UInt32(exactly: total), offsets.count < UInt32.max else { throw MP3Splice.incompatible }
                    offsets.append(offset)
                    batch.append(packet)
                    total += packet.count
                }
                try file.write(contentsOf: batch)
                digest.update(data: batch)
                checksum = MP3Splice.crc(batch, starting: checksum)
            }
        }
        guard let size = UInt32(exactly: total), !offsets.isEmpty else { throw MP3Splice.incompatible }
        // Rebuild the seek table from output byte offsets. ReplayGain and
        // peak fields from a single input would be misleading for a join.
        let tag = side + 120
        func write(_ value: UInt32, at index: Int) {
            withUnsafeBytes(of: value.bigEndian) { header.replaceSubrange(index..<(index + 4), with: $0) }
        }
        header.replaceSubrange(side..<(side + 4), with: "Xing".utf8)
        write(15, at: side + 4)
        write(UInt32(offsets.count), at: side + 8)
        write(size, at: side + 12)
        for i in 1..<100 {
            header[side + 16 + i] = UInt8(Int(offsets[i * offsets.count / 100]) * 256 / total)
        }
        // The LAME extension is the gapless timing convention recognised
        // by Core Audio. Version zero indicates no LAME encode on this pass.
        header.replaceSubrange(tag..<(tag + 9), with: "LAME0.000".utf8)
        header[tag + 21] = UInt8(priming >> 4)
        header[tag + 22] = UInt8((priming & 15) << 4 | remainder >> 8)
        header[tag + 23] = UInt8(truncatingIfNeeded: remainder)
        write(size, at: tag + 28)
        header[tag + 32] = UInt8(checksum >> 8)
        header[tag + 33] = UInt8(truncatingIfNeeded: checksum)
        let tagCRC = MP3Splice.crc(header.prefix(tag + 34), starting: 0)
        header[tag + 34] = UInt8(tagCRC >> 8)
        header[tag + 35] = UInt8(truncatingIfNeeded: tagCRC)
        try file.seek(toOffset: 0)
        try file.write(contentsOf: header)
        try file.close()
        return digest.finalize()
    }
}

private enum MP3Splice {
    static let incompatible = ToolFailure.problem("This MP3 splice cannot be copied safely. Choose Full re-encode or Exact PCM.")

    static func independent(_ frame: Data, preceding: Data, side: Int, rate: Int) throws -> Data {
        let back = Int(frame[4]) * 2 + Int(frame[5] >> 7)
        guard back > 0 else { return frame }
        guard preceding.count >= back else { throw incompatible }
        // Read the MPEG-1 part2_3_length fields for each granule and
        // channel. The following reservoir must remain flush with the
        // end of this packet so later back pointers are still correct.
        var bit = 32 + (side == 21 ? 18 : 20)
        var bits = 0
        for _ in 0..<(side == 21 ? 2 : 4) {
            var length = 0
            for k in bit..<(bit + 12) {
                length = (length << 1) | Int((frame[k / 8] >> (7 - k % 8)) & 1)
            }
            bits += length
            bit += 59
        }
        let body = Data(preceding.suffix(back)) + frame.dropFirst(side)
        let used = (bits + 7) / 8
        guard used <= body.count else { throw incompatible }
        let rates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        guard let index = rates.firstIndex(where: { 144000 * $0 / rate >= side + body.count }) else { throw incompatible }
        var result = Data(frame.prefix(side))
        result[2] = UInt8(index << 4) | (frame[2] & 0x0c)
        result[4] = 0
        result[5] &= 0x7f
        result.append(body.prefix(used))
        result.append(Data(count: 144000 * rates[index] / rate - side - body.count))
        result.append(body.dropFirst(used))
        return result
    }

    private static let table: [UInt16] = (0..<256).map { seed in
        var value = UInt16(seed)
        for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xa001) }
        return value
    }

    static func crc(_ data: Data, starting: UInt16) -> UInt16 {
        data.reduce(starting) { ($0 >> 8) ^ table[Int(($0 ^ UInt16($1)) & 255)] }
    }
}
