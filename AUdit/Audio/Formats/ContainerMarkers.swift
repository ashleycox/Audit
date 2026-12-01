import Foundation

/// RIFF cue points and AIFF markers have distinct layouts. Parse the container in
/// bounded reads, skipping audio by seeking; never load the audio chunk for metadata.
enum ContainerMarkers {
    fileprivate static let metadataLimit = 64 * 1024 * 1024

    struct Metadata {
        var cues: [AudioClip.Cue] = []
        var tags: [String: Data] = [:]
    }

    static func read(_ url: URL) throws -> Metadata {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard length >= 12, let header = try file.read(upToCount: 12) else { return Metadata() }
        let rf64 = header.ascii(at: 0) == "RF64" && header.ascii(at: 8) == "WAVE"
        let riff = rf64 || (header.ascii(at: 0) == "RIFF" && header.ascii(at: 8) == "WAVE")
        let aiff = header.ascii(at: 0) == "FORM" && ["AIFF","AIFC"].contains(header.ascii(at: 8))
        guard riff || aiff else { return Metadata() }
        var positions: [(UInt32, Int)] = []
        var names: [UInt32: String] = [:]
        var wideMarkers: [RF64Marker]?
        var sizes = rf64 ? try RF64Sizes(file: file, length: length) : nil
        let end = sizes?.end ?? length
        var metadata = Metadata()
        var cursor: UInt64 = 12
        while cursor + 8 <= end {
            try file.seek(toOffset: cursor)
            guard let chunk = try file.read(upToCount: 8), chunk.count == 8 else { break }
            let name = chunk.ascii(at: 0)
            let sizeField = chunk.number(at: 4, bytes: 4, little: riff)
            let chunkSize = try sizes?.resolve(name, field: sizeField) ?? UInt64(sizeField)
            let start = cursor + 8
            guard chunkSize <= end - start else { throw AudioEditError.unreadableAudio }
            cursor = start + chunkSize + chunkSize % 2
            guard chunkSize > 0 || name == "r64m",
                  ["cue ", "r64m", "LIST", "MARK", "bext", "cart", "iXML", "axml", "ID3 ", "id3 ", "NAME", "AUTH", "(c) ", "ANNO"].contains(name) else { continue }
            // Refuse oversized metadata rather than exhausting memory or discarding it silently.
            guard chunkSize <= Self.metadataLimit else { throw CocoaError(.fileReadTooLarge) }
            let size = Int(chunkSize)
            let payload = size == 0 ? Data() : try file.read(upToCount: size)
            guard let payload, payload.count == size else { throw AudioEditError.unreadableAudio }
            if riff && name == "r64m" {
                wideMarkers = try RF64Marker.read(payload)
            } else if riff && name == "cue ", size >= 4 {
                let count = Int(payload.number(at: 0, bytes: 4, little: true))
                guard count <= (size - 4) / 24 else { throw AudioEditError.unreadableAudio }
                for i in 0..<count {
                    let offset = 4 + i * 24
                    guard payload.ascii(at: offset + 8) == "data" else { continue }
                    positions.append((payload.number(at: offset, bytes: 4, little: true),
                                      Int(payload.number(at: offset + 20, bytes: 4, little: true))))
                }
            } else if riff && name == "LIST" && payload.ascii(at: 0) == "adtl" {
                var offset = 4
                while offset + 8 <= size {
                    let bytes = Int(payload.number(at: offset + 4, bytes: 4, little: true))
                    let begin = offset + 8
                    guard bytes <= size - begin else { throw AudioEditError.unreadableAudio }
                    if payload.ascii(at: offset) == "labl", bytes >= 4 {
                        let id = payload.number(at: begin, bytes: 4, little: true)
                        let text = payload[(begin + 4)..<(begin + bytes)].prefix { $0 != 0 }
                        names[id] = String(decoding: text, as: UTF8.self)
                    }
                    offset = begin + bytes + bytes % 2
                }
            } else if aiff && name == "MARK", size >= 2 {
                let count = Int(payload.number(at: 0, bytes: 2, little: false))
                var offset = 2
                for _ in 0..<count {
                    guard offset + 7 <= size else { throw AudioEditError.unreadableAudio }
                    let frame = Int(payload.number(at: offset + 2, bytes: 4, little: false))
                    let bytes = Int(payload[offset + 6])
                    guard bytes <= size - offset - 7 else { throw AudioEditError.unreadableAudio }
                    let text = payload[(offset + 7)..<(offset + 7 + bytes)]
                    metadata.cues.append(.init(frame: frame, name: String(data: text, encoding: .macOSRoman) ?? ""))
                    offset += 7 + bytes + (1 + bytes) % 2
                }
            } else if name != "LIST" || payload.ascii(at: 0) == "INFO" {
                metadata.tags[name] = payload
            }
        }
        if let wideMarkers {
            // EBU Tech 3306 requires r64m to take precedence over legacy cue entries.
            metadata.cues = wideMarkers.map { marker in
                .init(frame: marker.frame, name: marker.labelID.flatMap { names[$0] } ?? marker.name)
            }
        } else if riff {
            metadata.cues = positions.map { .init(frame: $0.1, name: names[$0.0] ?? "") }
        }
        return metadata
    }

    static func append(to url: URL, wave: Bool, frameCount: Int, cues: [AudioClip.Cue], tags: [String: Data]) throws {
        guard !cues.isEmpty || !tags.isEmpty else { return }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let originalSize = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard let header = try file.read(upToCount: 12), header.count == 12 else { throw AudioEditError.invalidFormat }
        let rf64 = wave && header.ascii(at: 0) == "RF64" && header.ascii(at: 8) == "WAVE"
        if rf64 { _ = try RF64Sizes(file: file, length: originalSize) }
        var chunks = Data()
        for key in tags.keys.sorted() { try chunks.appendChunk(key, payload: tags[key]!, little: wave) }
        if rf64 && !cues.isEmpty {
            try RF64Marker.append(cues, to: &chunks)
        } else if !cues.isEmpty {
            guard let count = UInt32(exactly: cues.count), wave || count <= UInt16.max else { throw AudioEditError.invalidFormat }
            // The legacy marker chunk has different record widths and byte order in WAVE and AIFF.
            // Build markers with the container's own layout before appending them.
            var markers = Data()
            markers.appendNumber(count, bytes: wave ? 4 : 2, little: wave)
            var labels = Data("adtl".utf8)
            for (index, cue) in cues.enumerated() {
                guard let frame = UInt32(exactly: cue.frame) else { throw AudioEditError.invalidRange }
                let id = UInt32(index + 1)
                if wave {
                    markers.appendNumber(id, bytes: 4, little: true)
                    markers.appendNumber(frame, bytes: 4, little: true)
                    markers.append(Data("data".utf8))
                    markers.append(Data(repeating: 0, count: 8))
                    markers.appendNumber(frame, bytes: 4, little: true)
                    if !cue.name.isEmpty {
                        var label = Data()
                        label.appendNumber(id, bytes: 4, little: true)
                        label.append(Data(cue.name.utf8))
                        label.append(0)
                        try labels.appendChunk("labl", payload: label, little: true)
                    }
                } else {
                    markers.appendNumber(id, bytes: 2, little: false)
                    markers.appendNumber(frame, bytes: 4, little: false)
                    let name = (cue.name.data(using: .macOSRoman, allowLossyConversion: true) ?? Data()).prefix(255)
                    markers.append(UInt8(name.count))
                    markers.append(name)
                    if name.count.isMultiple(of: 2) { markers.append(0) }
                }
            }
            try chunks.appendChunk(wave ? "cue " : "MARK", payload: markers, little: wave)
            if wave && labels.count > 4 { try chunks.appendChunk("LIST", payload: labels, little: true) }
        }
        // Chunk headers start at even byte offsets. Pad any odd file length before adding the new
        // chunks and include that byte in the container size.
        let alignment = originalSize % 2
        let size = originalSize + alignment + UInt64(chunks.count) - 8
        var field = Data()
        let extended = rf64 || (wave && size > UInt32.max)
        if extended {
            if !rf64 { try RF64Sizes.promote(file, length: originalSize, frames: frameCount) }
            field.appendUInt64LE(size)
        } else {
            guard let size = UInt32(exactly: size) else { throw AudioEditError.invalidFormat }
            field.appendNumber(size, bytes: 4, little: wave)
        }
        try file.seek(toOffset: originalSize)
        if alignment > 0 { try file.write(contentsOf: [0]) }
        try file.write(contentsOf: chunks)
        // RF64 retains its 0xffffffff RIFF size and records the actual size in ds64.
        try file.seek(toOffset: extended ? 20 : 4)
        try file.write(contentsOf: field)
        try file.close()
    }
}

/// The required first RF64 chunk carries the 64-bit sizes for sentinel-sized chunks.
/// Repeated four-character IDs consume their size-table entries in file order.
private struct RF64Sizes {
    let end: UInt64
    private var dataSize: UInt64?
    private var table: [String: [UInt64]] = [:]

    init(file: FileHandle, length: UInt64) throws {
        try file.seek(toOffset: 12)
        guard let header = try file.read(upToCount: 36), header.count == 36,
              header.ascii(at: 0) == "ds64" else { throw AudioEditError.unreadableAudio }
        let declaredSize = header.uint64LE(at: 8)
        let chunkSize = UInt64(header.number(at: 4, bytes: 4, little: true))
        let entries = Int(header.number(at: 32, bytes: 4, little: true))
        guard declaredSize <= length - 8, declaredSize >= 12 + chunkSize,
              chunkSize >= 28 + UInt64(entries) * 12 else { throw AudioEditError.unreadableAudio }
        end = declaredSize + 8
        dataSize = header.uint64LE(at: 16)
        guard entries <= ContainerMarkers.metadataLimit / 12 else { throw CocoaError(.fileReadTooLarge) }
        if entries > 0 {
            guard let bytes = try file.read(upToCount: entries * 12), bytes.count == entries * 12 else {
                throw AudioEditError.unreadableAudio
            }
            for entry in (0..<entries).reversed() {
                let offset = entry * 12
                table[bytes.ascii(at: offset), default: []].append(bytes.uint64LE(at: offset + 4))
            }
        }
    }

    /// Promote the RIFF staged by Core Audio when appending metadata crosses 4 GiB.
    /// Its reserved first chunk allows the PCM and all following chunks to stay in place.
    static func promote(_ file: FileHandle, length: UInt64, frames: Int) throws {
        try file.seek(toOffset: 12)
        guard let first = try file.read(upToCount: 8), first.count == 8,
              first.ascii(at: 0) == "JUNK", first.number(at: 4, bytes: 4, little: true) == 28,
              let sampleCount = UInt64(exactly: frames) else { throw AudioEditError.invalidFormat }
        var cursor: UInt64 = 48
        while cursor + 8 <= length {
            try file.seek(toOffset: cursor)
            guard let chunk = try file.read(upToCount: 8), chunk.count == 8 else { break }
            let size = UInt64(chunk.number(at: 4, bytes: 4, little: true))
            guard size <= length - cursor - 8 else { throw AudioEditError.unreadableAudio }
            if chunk.ascii(at: 0) == "data" {
                let sentinel = Data(repeating: 255, count: 4)
                var header = Data("RF64".utf8) + sentinel + Data("WAVEds64".utf8)
                header.appendNumber(28, bytes: 4, little: true)
                header.appendUInt64LE(length - 8)
                header.appendUInt64LE(size)
                header.appendUInt64LE(sampleCount)
                header.appendNumber(0, bytes: 4, little: true)
                try file.seek(toOffset: cursor + 4)
                try file.write(contentsOf: sentinel)
                try file.seek(toOffset: 0)
                try file.write(contentsOf: header)
                return
            }
            cursor += 8 + size + size % 2
        }
        throw AudioEditError.unreadableAudio
    }

    mutating func resolve(_ name: String, field: UInt32) throws -> UInt64 {
        if name == "data", let dataSize {
            self.dataSize = nil
            return field == .max ? dataSize : UInt64(field)
        }
        guard field == .max else { return UInt64(field) }
        guard let size = table[name]?.popLast() else { throw AudioEditError.unreadableAudio }
        return size
    }
}

private struct RF64Marker {
    let frame: Int
    let name: String
    let labelID: UInt32?
    private static let entrySize = 320

    static func read(_ payload: Data) throws -> [Self] {
        guard payload.count.isMultiple(of: entrySize) else { throw AudioEditError.unreadableAudio }
        var result: [Self] = []
        for offset in stride(from: 0, to: payload.count, by: entrySize) {
            let flags = payload.number(at: offset, bytes: 4, little: true)
            guard flags & 1 != 0 else { continue }
            guard let frame = Int(exactly: payload.uint64LE(at: offset + 4)) else { throw AudioEditError.unreadableAudio }
            let external = flags & 8 != 0
            let id = external ? payload.number(at: offset + 284, bytes: 4, little: true) : nil
            let text = payload[(offset + 28)..<(offset + 284)].prefix { $0 != 0 }
            let encoding: String.Encoding = flags & 16 != 0 ? .utf8 : .windowsCP1252
            result.append(Self(frame: frame, name: external ? "" : String(data: text, encoding: encoding) ?? "", labelID: id))
        }
        return result
    }

    static func append(_ cues: [AudioClip.Cue], to chunks: inout Data) throws {
        guard cues.count <= ContainerMarkers.metadataLimit / entrySize else { throw AudioEditError.unsupportedEncoding("A metadata chunk cannot exceed 64 MiB.") }
        var entries = Data()
        var labels = Data("adtl".utf8)
        for (index, cue) in cues.enumerated() {
            guard let frame = UInt64(exactly: cue.frame) else { throw AudioEditError.invalidRange }
            let name = Data(cue.name.utf8)
            let external = name.count >= 256
            let id = UInt32(index + 1)
            var entry = Data()
            entry.appendNumber(external ? 25 : 17, bytes: 4, little: true) // Valid, UTF-8, optional external label.
            entry.appendUInt64LE(frame)
            entry.append(Data(repeating: 0, count: 16)) // Optional offsets in compressed audio.
            if !external { entry.append(name) }
            entry.append(Data(repeating: 0, count: 284 - entry.count))
            entry.appendNumber(external ? id : 0, bytes: 4, little: true)
            entry.append(Data(repeating: 0, count: entrySize - entry.count))
            entries.append(entry)
            if external {
                var label = Data()
                label.appendNumber(id, bytes: 4, little: true)
                label.append(name)
                label.append(0)
                try labels.appendChunk("labl", payload: label, little: true)
            }
        }
        try chunks.appendChunk("r64m", payload: entries, little: true)
        if labels.count > 4 { try chunks.appendChunk("LIST", payload: labels, little: true) }
    }
}

private extension Data {
    func ascii(at offset: Int) -> String {
        guard offset >= 0, offset + 4 <= count else { return "" }
        return String(decoding: self[offset..<(offset + 4)], as: UTF8.self)
    }

    func uint64LE(at offset: Int) -> UInt64 {
        withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    }

    mutating func appendUInt64LE(_ value: UInt64) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func number(at offset: Int, bytes: Int, little: Bool) -> UInt32 {
        var value: UInt32 = 0
        for i in 0..<bytes {
            value |= UInt32(self[offset + i]) << (8 * (little ? i : bytes - i - 1))
        }
        return value
    }

    mutating func appendNumber(_ value: UInt32, bytes: Int, little: Bool) {
        for i in 0..<bytes {
            append(UInt8(truncatingIfNeeded: value >> (8 * (little ? i : bytes - i - 1))))
        }
    }

    mutating func appendChunk(_ name: String, payload: Data, little: Bool) throws {
        guard payload.count <= ContainerMarkers.metadataLimit else { throw AudioEditError.unsupportedEncoding("A metadata chunk cannot exceed 64 MiB.") }
        append(Data(name.utf8))
        appendNumber(UInt32(payload.count), bytes: 4, little: little)
        append(payload)
        if !payload.count.isMultiple(of: 2) { append(0) }
    }
}
