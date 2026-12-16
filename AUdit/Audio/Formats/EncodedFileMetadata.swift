import Foundation

/// Preserve metadata that is richer than Audio File Services' string dictionary,
/// including embedded artwork and freeform tags. Regenerate audio-dependent seek
/// tables and encoder headers from the new stream.
enum EncodedFileMetadata {
    /// CUESHEET offsets refer to the original sample timeline. Record its presence
    /// independently of the metadata blocks that can be copied onto an edited stream.
    static let flacCueSheetPresent = "FLAC has embedded CUESHEET"

    private struct Atom {
        var type: String
        var offset: UInt64
        var header: UInt64
        var size: UInt64
    }

    static func read(_ url: URL, encoding: AudioEncoding) throws -> [String: Data] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        switch encoding {
        case .mp3:
            var values: [String: Data] = [:]
            if length >= 10 {
                let head = try bytes(file, at: 0, length: 10)
                if head.prefix(3) == Data("ID3".utf8), head[3] >= 2, head[3] <= 4,
                   head[6..<10].allSatisfy({ $0 < 128 }) {
                    let size = head[6..<10].reduce(0) { ($0 << 7) | Int($1) }
                    let footer = head[3] == 4 && head[5] & 0x10 != 0 ? 10 : 0
                    values["ID3v2"] = try bytes(file, at: 0, length: UInt64(10 + size + footer))
                }
            }
            if length >= 128 {
                let tail = try bytes(file, at: length - 128, length: 128)
                if tail.prefix(3) == Data("TAG".utf8) { values["ID3v1"] = tail }
            }
            return values
        case .flac:
            return try readFLAC(file, length: length, collectTags: true)
        case .aac, .alac:
            guard let moov = try atoms(file, in: 0..<length).first(where: { $0.type == "moov" }) else { return [:] }
            let children = try atoms(file, in: (moov.offset + moov.header)..<(moov.offset + moov.size))
            guard let udta = children.first(where: { $0.type == "udta" }) else { return [:] }
            let original = try bytes(file, at: udta.offset, length: udta.size)
            return try MPEG4UserData.userTags(original).map { ["udta": $0] } ?? [:]
        default:
            return [:]
        }
    }

    /// Check the selected file itself. Another recording can already occupy a Save As or Export destination.
    static func flacCueSheetInDestination(_ url: URL) throws -> Bool {
        guard url.pathExtension.lowercased() == "flac" else { return false }
        let file: FileHandle
        do { file = try FileHandle(forReadingFrom: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return false }
        defer { try? file.close() }
        return try readFLAC(file, length: file.seekToEnd(), collectTags: false)[flacCueSheetPresent] != nil
    }

    struct DiscSheets: Equatable, Sendable {
        var native: [Data] = []
        var text: [Data] = []
    }

    /// A FLAC may contain both a native sheet and one or more textual CUESHEET comments.
    static func rawDiscSheets(at url: URL) throws -> DiscSheets {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try rawDiscSheets(in: file)
    }

    static func rawDiscSheets(in file: FileHandle) throws -> DiscSheets {
        var result = DiscSheets(), total: UInt64 = 0
        _ = try readFLAC(file, length: file.seekToEnd(), collectTags: false) { type, bytes, _ in
            total += UInt64(bytes.count + 1)
            try checkMetadataSize(total)
            if type == 5 { result.native.append(bytes) } else { result.text.append(bytes) }
        }
        result.native.sort { $0.lexicographicallyPrecedes($1) }
        result.text.sort { $0.lexicographicallyPrecedes($1) }
        return result
    }

    /// TagLib can uppercase a Vorbis field name while updating an unrelated tag. Restore its original
    /// spelling when the entire cue-sheet value matches. The caller verifies all sheets after this.
    static func restoreDiscFieldNames(at url: URL, from sheets: DiscSheets) throws {
        let prefixLength = "CUESHEET=".utf8.count
        var originals = Dictionary(grouping: sheets.text, by: { $0.dropFirst(prefixLength) })
        guard !originals.isEmpty else { return }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        _ = try readFLAC(file, length: file.seekToEnd(), collectTags: false) { type, bytes, offset in
            guard type == 4, let original = originals[bytes.dropFirst(prefixLength)]?.popLast() else { return }
            let name = original.prefix(prefixLength)
            if !name.elementsEqual(bytes.prefix(prefixLength)) {
                try file.seek(toOffset: offset)
                try file.write(contentsOf: name)
            }
        }
    }

    private static func readFLAC(_ file: FileHandle, length: UInt64, collectTags: Bool,
                                 sheet: ((UInt8, Data, UInt64) throws -> Void)? = nil) throws -> [String: Data] {
        guard length >= 4, try bytes(file, at: 0, length: 4) == Data("fLaC".utf8) else { return [:] }
        var offset: UInt64 = 4
        var tags = Data()
        var result: [String: Data] = [:]
        var containsCueSheet = false
        while offset + 4 <= length {
            let header = try bytes(file, at: offset, length: 4)
            let type = header[0] & 0x7f
            let count = header[1..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard count <= length - offset - 4 else { throw AudioEditError.unreadableAudio }
            if type == 5 {
                if !collectTags && sheet == nil { return [flacCueSheetPresent: Data()] }
                containsCueSheet = true
                let raw = try bytes(file, at: offset + 4, length: count)
                try sheet?(type, raw, offset + 4)
                // Keep a native CUESHEET separate from ordinary tags. Its offsets refer to decoded
                // frames and may need to be rebuilt when the audio timeline changes.
                if collectTags { result[FLACDiscLayout.nativeKey] = raw }
            }
            if type == 4 || (collectTags && (type == 2 || type == 6)) {
                try checkMetadataSize(UInt64(tags.count) + count + 4)
                var payload = try bytes(file, at: offset + 4, length: count)
                if type == 4, let filtered = try separatingTechnicalFields(from: payload, offset: offset + 4, sheet: sheet) {
                    if !filtered.field.isEmpty {
                        if !collectTags && sheet == nil { return [flacCueSheetPresent: Data()] }
                        containsCueSheet = true
                        result[FLACDiscLayout.textKey] = filtered.field
                    }
                    if let mask = filtered.mask { result["FLAC channel mask"] = mask }
                    payload = filtered.retained
                }
                if type == 2, payload.starts(with: FLACDiscLayout.markerID),
                   let _ = try? JSONDecoder().decode([FLACDiscLayout.Marker].self, from: Data(payload.dropFirst(4))) {
                    result[FLACDiscLayout.markerKey] = Data(payload.dropFirst(4))
                } else if collectTags {
                    tags.append(type)
                    tags.append(UInt8(truncatingIfNeeded: payload.count >> 16))
                    tags.append(UInt8(truncatingIfNeeded: payload.count >> 8))
                    tags.append(UInt8(truncatingIfNeeded: payload.count))
                    tags.append(payload)
                }
            }
            offset += 4 + count
            if header[0] & 0x80 != 0 { break }
        }
        if !tags.isEmpty { result["FLAC tags"] = tags }
        if containsCueSheet { result[flacCueSheetPresent] = Data() }
        return result
    }

    /// Some FLAC recorders store a textual CUESHEET field inside Vorbis comments.
    /// Its track offsets are tied to the original audio in the same way as native block 5.
    private static func separatingTechnicalFields(from payload: Data, offset: UInt64, sheet: ((UInt8, Data, UInt64) throws -> Void)?) throws -> (field: Data, retained: Data, mask: Data?)? {
        var cursor = 0
        func readLength() throws -> Int {
            guard payload.count - cursor >= 4 else { throw AudioEditError.unreadableAudio }
            defer { cursor += 4 }
            return (0..<4).reduce(0) { $0 | (Int(payload[cursor + $1]) << (8 * $1)) }
        }
        let vendorSize = try readLength()
        guard vendorSize <= payload.count - cursor else { throw AudioEditError.unreadableAudio }
        cursor += vendorSize
        let countOffset = cursor
        let count = try readLength()
        guard count <= (payload.count - cursor) / 4 else { throw AudioEditError.unreadableAudio }
        var retained = Data()
        var retainedCount = 0
        // The speaker mask describes the original channel order. Keep it out
        // of the text copied after a downmix or a selection of fewer channels.
        let maskField = "WAVEFORMATEXTENSIBLE_CHANNEL_MASK="
        var mask: Data?
        var cueField = Data()
        for _ in 0..<count {
            let fieldStart = cursor
            let size = try readLength()
            guard size <= payload.count - cursor else { throw AudioEditError.unreadableAudio }
            let end = cursor + size
            let isCueSheet = size >= 9 && payload[cursor + 8] == 0x3d &&
                String(bytes: payload[cursor..<(cursor + 8)], encoding: .ascii)?.lowercased() == "cuesheet"
            if size >= maskField.count,
               String(bytes: payload[cursor..<(cursor + maskField.count)], encoding: .ascii)?.uppercased() == maskField {
                let value = String(decoding: payload[(cursor + maskField.count)..<end], as: UTF8.self)
                mask = Data(value.utf8)
            } else if isCueSheet {
                cueField = Data(payload[cursor..<end])
                try sheet?(4, cueField, offset + UInt64(cursor))
            } else {
                retained.append(payload[fieldStart..<end])
                retainedCount += 1
            }
            cursor = end
        }
        guard retainedCount < count else { return nil }
        var result = Data(payload.prefix(countOffset))
        var countLE = UInt32(retainedCount).littleEndian
        withUnsafeBytes(of: &countLE) { result.append(contentsOf: $0) }
        result.append(retained)
        result.append(payload.suffix(from: cursor))
        return (cueField, result, mask)
    }

    static func apply(_ tags: [String: Data], to url: URL, encoding: AudioEncoding) throws {
        if tags.isEmpty { return }
        switch encoding {
        case .mp3:
            guard tags["ID3v1"] != nil || tags["ID3v2"] != nil else { return }
            try rewrite(url) { input, output, size in
                if let leading = tags["ID3v2"] { try output.write(contentsOf: leading) }
                try copy(input, length: size, to: output)
                if let trailing = tags["ID3v1"] { try output.write(contentsOf: trailing) }
            }
        case .flac:
            var metadata = tags["FLAC tags"] ?? Data()
            if let mask = tags["FLAC channel mask"] {
                metadata = try addingVorbisField(Data("WAVEFORMATEXTENSIBLE_CHANNEL_MASK=".utf8) + mask, to: metadata)
            }
            if let field = tags[FLACDiscLayout.textKey] {
                metadata = try addingVorbisField(field, to: metadata)
            }
            if let sheet = tags[FLACDiscLayout.nativeKey] {
                try appendFLACBlock(type: 5, payload: sheet, to: &metadata)
            }
            if let markers = tags[FLACDiscLayout.markerKey] {
                try appendFLACBlock(type: 2, payload: FLACDiscLayout.markerID + markers, to: &metadata)
            }
            guard !metadata.isEmpty else { return }
            try rewrite(url) { input, output, length in
                guard try bytes(input, at: 0, length: 4) == Data("fLaC".utf8) else { throw AudioEditError.unreadableAudio }
                try output.write(contentsOf: Data("fLaC".utf8))
                var offset: UInt64 = 4
                var blocks = [Data]()
                repeat {
                    let header = try bytes(input, at: offset, length: 4)
                    let length = header[1..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                    let type = header[0] & 0x7f
                    if ![1, 2, 4, 5, 6].contains(type) {
                        var block = try bytes(input, at: offset, length: 4 + length)
                        block[0] = type
                        blocks.append(block)
                    }
                    offset += 4 + length
                    if header[0] & 0x80 != 0 { break }
                } while offset < length
                guard offset <= length, blocks.first?.first == 0 else { throw AudioEditError.unreadableAudio }
                var cursor = 0
                while cursor < metadata.count {
                    guard metadata.count - cursor >= 4 else { throw AudioEditError.unreadableAudio }
                    let size = metadata[(cursor + 1)..<(cursor + 4)].reduce(0) { $0 << 8 | Int($1) }
                    guard size <= metadata.count - cursor - 4 else { throw AudioEditError.unreadableAudio }
                    blocks.append(Data(metadata[cursor..<(cursor + size + 4)]))
                    cursor += 4 + size
                }
                // = 0x80 | Mark the new final metadata block before copying the original encoded
                // audio frames. Decoders use this bit to find the beginning of audio.
                blocks[blocks.count - 1][0] |= 0x80
                for block in blocks { try output.write(contentsOf: block) }
                try input.seek(toOffset: offset)
                try copy(input, length: length - offset, to: output)
            }
        case .aac, .alac:
            guard let user = tags["udta"] else { return }
            let file = try FileHandle(forUpdating: url)
            defer { try? file.close() }
            let length = try file.seekToEnd()
            guard let moov = try atoms(file, in: 0..<length).first(where: { $0.type == "moov" }) else {
                throw AudioEditError.unreadableAudio
            }
            let all = try atoms(file, in: (moov.offset + moov.header)..<(moov.offset + moov.size))
            let fresh = try all.first(where: { $0.type == "udta" }).map { try bytes(file, at: $0.offset, length: $0.size) }
            let metadata = try MPEG4UserData.combine(user: user, freshlyEncoded: fresh)
            let children = all.filter { $0.type != "udta" }
            let size = children.reduce(UInt64(8) + UInt64(metadata.count)) { $0 + $1.size }
            guard var size32 = UInt32(exactly: size)?.bigEndian else { throw AudioEditError.invalidFormat }
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            // Leave every media offset intact by replacing the old moov with free
            // and appending the updated moov at the end of the staging file.
            try file.seek(toOffset: moov.offset + 4)
            try file.write(contentsOf: Data("free".utf8))
            try file.seek(toOffset: length)
            try withUnsafeBytes(of: &size32) { try file.write(contentsOf: $0) }
            try file.write(contentsOf: Data("moov".utf8))
            for child in children {
                try input.seek(toOffset: child.offset)
                try copy(input, length: child.size, to: file)
            }
            try file.write(contentsOf: metadata)
            try file.close()
        default: break
        }
    }

    private static func appendFLACBlock(type: UInt8, payload: Data, to result: inout Data) throws {
        guard payload.count <= 0xff_ffff else { throw AudioEditError.unsupportedEncoding("FLAC metadata block exceeds 16 MiB.") }
        result.append(contentsOf: [type, UInt8(truncatingIfNeeded: payload.count >> 16),
                                   UInt8(truncatingIfNeeded: payload.count >> 8), UInt8(truncatingIfNeeded: payload.count)])
        result.append(payload)
    }

    private static func addingVorbisField(_ field: Data, to metadata: Data) throws -> Data {
        var offset = 0, result = Data()
        var added = false
        while offset < metadata.count {
            guard metadata.count - offset >= 4 else { throw AudioEditError.unreadableAudio }
            let length = metadata[(offset + 1)..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
            guard length <= metadata.count - offset - 4 else { throw AudioEditError.unreadableAudio }
            var payload = metadata.subdata(in: (offset + 4)..<(offset + 4 + length))
            let type = metadata[offset]
            if type == 4, !added {
                guard payload.count >= 8 else { throw AudioEditError.unreadableAudio }
                let vendor = (0..<4).reduce(0) { $0 | Int(payload[$1]) << ($1 * 8) }
                guard vendor <= payload.count - 8 else { throw AudioEditError.unreadableAudio }
                let index = vendor + 4
                let count = (0..<4).reduce(UInt32(0)) { $0 | UInt32(payload[index + $1]) << ($1 * 8) }
                guard count < UInt32.max else { throw AudioEditError.unreadableAudio }
                var updated = (count + 1).littleEndian
                withUnsafeBytes(of: &updated) { payload.replaceSubrange(index..<(index + 4), with: $0) }
                var size = UInt32(field.count).littleEndian
                withUnsafeBytes(of: &size) { payload.append(contentsOf: $0) }
                payload.append(field)
                added = true
            }
            try appendFLACBlock(type: type, payload: payload, to: &result)
            offset += length + 4
        }
        if !added {
            // Text cues use a Vorbis comment even when the export excludes the source's other tags.
            let vendor = Data("AUdit".utf8)
            var payload = Data()
            withUnsafeBytes(of: UInt32(vendor.count).littleEndian) { payload.append(contentsOf: $0) }
            payload.append(vendor)
            withUnsafeBytes(of: UInt32(1).littleEndian) { payload.append(contentsOf: $0) }
            withUnsafeBytes(of: UInt32(field.count).littleEndian) { payload.append(contentsOf: $0) }
            payload.append(field)
            try appendFLACBlock(type: 4, payload: payload, to: &result)
        }
        return result
    }

    private static func atoms(_ file: FileHandle, in range: Range<UInt64>) throws -> [Atom] {
        var cursor = range.lowerBound
        var result = [Atom]()
        while range.upperBound - cursor >= 8 {
            let data = try bytes(file, at: cursor, length: 8)
            let narrow = data.prefix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let extended = narrow == 1
            let header: UInt64 = extended ? 16 : 8
            let size = extended ? try bytes(file, at: cursor + 8, length: 8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                                : narrow == 0 ? range.upperBound - cursor : narrow
            guard size >= header, size <= range.upperBound - cursor else { throw AudioEditError.unreadableAudio }
            result.append(Atom(type: String(decoding: data.suffix(4), as: UTF8.self), offset: cursor, header: header, size: size))
            cursor += size
        }
        return result
    }

    private static func bytes(_ file: FileHandle, at offset: UInt64, length: UInt64) throws -> Data {
        try checkMetadataSize(length)
        if length == 0 { return Data() }
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: Int(length)), data.count == length else { throw AudioEditError.unreadableAudio }
        return data
    }

    private static func checkMetadataSize(_ size: UInt64) throws {
        guard size <= 64 * 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
    }

    private static func copy(_ input: FileHandle, length: UInt64, to output: FileHandle) throws {
        var remaining = length
        while remaining > 0 {
            try Task.checkCancellation()
            guard let block = try input.read(upToCount: Int(min(1_048_576, remaining))), !block.isEmpty else {
                throw AudioEditError.unreadableAudio
            }
            try output.write(contentsOf: block)
            remaining -= UInt64(block.count)
        }
    }

    private static func rewrite(_ url: URL, body: (FileHandle, FileHandle, UInt64) throws -> Void) throws {
        let rewritten = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        guard manager.createFile(atPath: rewritten.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? manager.removeItem(at: rewritten) }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: rewritten)
        defer { try? output.close() }
        let length = try input.seekToEnd()
        try input.seek(toOffset: 0)
        try body(input, output, length)
        try output.close()
        try input.close()
        _ = try manager.replaceItemAt(url, withItemAt: rewritten)
    }
}

extension EncodedFileMetadata {
    /// Write chapters after generic tag and artwork updates. Those writers
    /// may replace the container's tag area. Reopen and compare before the
    /// normal atomic publication step can touch the destination.
    static func writeChapters(_ clip: AudioClip, to file: URL, encoding: AudioEncoding) throws -> [AudioClip.Cue] {
        guard encoding.chapterScale != nil else { return clip.cuePoints }
        return try writeChapters(clip.cuePoints, frames: clip.frameCount, rate: clip.sampleRate, to: file, encoding: encoding)
    }

    /// Packet copies have no decoded AudioClip. Use the same chapter
    /// quantisation and validation for both export paths.
    static func writeChapters(_ cues: [AudioClip.Cue], frames: Int, rate: Double,
                              to file: URL, encoding: AudioEncoding) throws -> [AudioClip.Cue] {
        let chapters = try AudioChapters.timeline(cues, frames: frames, rate: rate, encoding: encoding)
        let tags = try read(file, encoding: encoding)
        let prior = try AudioChapters.read(tags, encoding: encoding)
        if chapters != prior {
            switch encoding {
            case .mp3:
                let old = tags["ID3v2"]
                let replacement = try ID3Chapters(old).replacing(with: chapters, frames: frames, rate: rate)
                try rewrite(file) { input, output, size in
                    try output.write(contentsOf: replacement)
                    let start = UInt64(old?.count ?? 0)
                    guard start <= size else { throw AudioEditError.invalidFormat }
                    try input.seek(toOffset: start)
                    try copy(input, length: size - start, to: output)
                }
            case .aac, .alac:
                let data = try MPEG4UserData.replacingChapters(tags["udta"], with: chapters)
                try apply(["udta": data], to: file, encoding: encoding)
            default: break
            }
            guard try AudioChapters.read(read(file, encoding: encoding), encoding: encoding) == chapters else {
                throw AudioEditError.unsupportedEncoding("The encoder did not preserve chapter names and times.")
            }
        }
        return AudioChapters.cues(chapters, encoding: encoding, rate: rate, frames: frames)
    }
}

extension EncodedFileMetadata {
    /// A newly encoded, single-track M4A can describe its audible interval
    /// twice. Apple readers use iTunSMPB. Readers using the ISO movie clock
    /// need an edit list and the presentation duration in mvhd and tkhd.
    /// Leave the media clock and the original packet durations untouched.
    static func setAACPresentation(_ url: URL, frames: Int, rate: Double) throws {
        guard frames > 0, let duration = UInt32(exactly: frames), let scale = UInt32(exactly: rate) else { return }
        let stream = try PacketStream(url)
        guard stream.valid == frames, let delay = Int32(exactly: stream.delay) else {
            throw ToolFailure.problem("AAC padding did not preserve the selected length. Choose WAV or Apple Lossless.")
        }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard let movie = try atoms(file, in: 0..<length).first(where: { $0.type == "moov" }) else {
            throw AudioEditError.unreadableAudio
        }
        func children(of atom: Atom) throws -> [Atom] {
            try atoms(file, in: (atom.offset + atom.header)..<(atom.offset + atom.size))
        }
        let top = try children(of: movie)
        guard top.filter({ $0.type == "trak" }).count == 1, let track = top.first(where: { $0.type == "trak" }),
              let header = top.first(where: { $0.type == "mvhd" }) else { return }
        let inner = try children(of: track)
        guard !inner.contains(where: { $0.type == "edts" }), let tkhd = inner.first(where: { $0.type == "tkhd" }),
              let media = inner.first(where: { $0.type == "mdia" }),
              let mdhd = try children(of: media).first(where: { $0.type == "mdhd" }) else { return }

        func field(_ atom: Atom, _ index: UInt64) throws -> UInt32 {
            guard atom.size >= atom.header + index + 4 else { throw AudioEditError.invalidFormat }
            return try bytes(file, at: atom.offset + atom.header + index, length: 4)
                .reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
        // Only emit the v0 form for which both timescales are the audio
        // rate. Other clocks and very long media retain Apple timing.
        guard movie.header == 8, track.header == 8, try field(header, 0) >> 24 == 0,
              try field(tkhd, 0) >> 24 == 0, try field(mdhd, 0) >> 24 == 0,
              try field(header, 12) == scale, try field(mdhd, 12) == scale,
              let movieSize = UInt32(exactly: movie.size + 36),
              let trackSize = UInt32(exactly: track.size + 36) else { return }
        func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        var edit = number(36) + Data("edts".utf8) + number(28) + Data("elst".utf8)
        edit += number(0) + number(1) + number(duration) + number(UInt32(delay)) + number(65536)

        // Append instead of shifting mdat. Even a large seek table can be
        // copied in bounded chunks. Only this temporary file is modified.
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try file.seek(toOffset: length)
        func append(_ atom: Atom, durationIndex: UInt64? = nil) throws {
            try input.seek(toOffset: atom.offset)
            guard let durationIndex else { return try copy(input, length: atom.size, to: file) }
            let position = atom.header + durationIndex
            guard atom.size >= position + 4 else { throw AudioEditError.invalidFormat }
            try copy(input, length: position, to: file)
            try file.write(contentsOf: number(duration))
            try input.seek(toOffset: atom.offset + position + 4)
            try copy(input, length: atom.size - position - 4, to: file)
        }
        try file.write(contentsOf: number(movieSize) + Data("moov".utf8))
        for child in top {
            if child.type == "trak" {
                try file.write(contentsOf: number(trackSize) + Data("trak".utf8))
                for member in inner {
                    if member.type == "tkhd" {
                        try append(member, durationIndex: 20)
                        try file.write(contentsOf: edit)
                    } else { try append(member) }
                }
            } else { try append(child, durationIndex: child.type == "mvhd" ? 16 : nil) }
        }
        try file.seek(toOffset: movie.offset + 4)
        try file.write(contentsOf: Data("free".utf8))
        try file.close()
    }
}
