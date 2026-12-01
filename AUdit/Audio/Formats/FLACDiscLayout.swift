import Foundation

/// A source-specific identity follows the index through edits and distinguishes cues pasted from another disc.
struct FLACDiscIndex: Codable, Hashable, Sendable {
    let disc: UUID
    let track: Int
    let index: Int
}

enum FLACDiscLayout {
    static let nativeKey = "FLAC native cue sheet"
    static let textKey = "FLAC text cue field"
    static let markerKey = "FLAC document markers"
    static let markerID = Data("AUdt".utf8)

    struct Marker: Codable {
        var frame: Int
        var name: String
    }

    struct Native {
        struct Track {
            let header: Data
            let indices: [(number: Int, offset: Int)]
            var number: Int { Int(header[8]) }
            let start: Int
        }

        let header: Data
        let tracks: [Track]
        let leadOut: Data
        let original: Data
        let originalEnd: Int
        var cd: Bool { header[136] & 0x80 != 0 }

        init?(_ data: Data) {
            guard data.count >= 396, data[395] >= 2 else { return nil }
            original = data
            header = data.subdata(in: 0..<395)
            var cursor = 396
            var list: [Track] = []
            var numbers = Set<Int>()
            for i in 0..<Int(data[395]) {
                guard data.count - cursor >= 36 else { return nil }
                let track = data.subdata(in: cursor..<(cursor + 36))
                guard let start = Self.frame(track, at: 0), numbers.insert(Int(track[8])).inserted else { return nil }
                cursor += 36
                var indices: [(Int, Int)] = []
                for _ in 0..<Int(track[35]) {
                    guard data.count - cursor >= 12, let relative = Self.frame(data, at: cursor), relative <= Int.max - start else { return nil }
                    let index = Int(data[cursor + 8])
                    guard indices.last.map({ $0.0 + 1 == index && $0.1 < relative }) ?? (index == 0 || index == 1) else { return nil }
                    indices.append((index, relative))
                    cursor += 12
                }
                guard i == Int(data[395]) - 1 ? indices.isEmpty : !indices.isEmpty else { return nil }
                list.append(Track(header: track, indices: indices, start: start))
            }
            guard cursor == data.count, let end = list.popLast() else { return nil }
            tracks = list
            leadOut = end.header
            originalEnd = end.start
        }

        private static func frame(_ bytes: Data, at offset: Int) -> Int? {
            Int(exactly: bytes[offset..<(offset + 8)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        }

        func cues(disc: UUID) -> [AudioClip.Cue] {
            tracks.flatMap { track in
                var markers = track.indices.map {
                    FLACDiscLayout.cue(disc: disc, track: track.number, index: $0.number, at: track.start + $0.offset)
                }
                if track.indices.first?.offset != 0 {
                    markers.append(FLACDiscLayout.cue(disc: disc, track: track.number, index: -1, at: track.start))
                }
                return markers
            }
        }

        /// Preserve catalog, lead-in, ISRC, flags and reserved fields from the original disc.
        func encoded(for clip: AudioClip, disc: UUID) -> Data? {
            guard !cd || (clip.sampleRate == 44_100 && clip.channelCount == 2 && clip.frameCount.isMultiple(of: 588)) else { return nil }
            let points = clip.cuePoints.filter { $0.discIndex?.disc == disc }
            if clip.frameCount == originalEnd, points.count == cues(disc: disc).count {
                let lookup = Dictionary(points.map { ($0.frame, $0.discIndex) }, uniquingKeysWith: { first, _ in first })
                if cues(disc: disc).allSatisfy({ lookup[$0.frame] == $0.discIndex }) { return original }
            }
            let positions = Dictionary(grouping: points, by: \.discIndex)
            var records: [Data] = []
            var previous = -1
            for track in tracks {
                var surviving: [(Int, Int)] = []
                for item in track.indices {
                    let key = FLACDiscIndex(disc: disc, track: track.number, index: item.number)
                    guard let points = positions[key] else { continue }
                    guard points.count == 1 else { return nil }
                    surviving.append((item.number, points[0].frame))
                }
                guard let first = surviving.first else { continue }
                let start = positions[FLACDiscIndex(disc: disc, track: track.number, index: -1)]?.first?.frame ?? first.1
                guard start > previous, start <= first.1, !cd || start.isMultiple(of: 588) else { return nil }
                var record = track.header
                Self.setFrame(start, in: &record)
                record[35] = UInt8(surviving.count)
                // Index 00 is a pregap and only makes sense with a following index. After an edit,
                // number the surviving indices in order and encode each offset relative to the
                // track's start.
                let firstNumber = first.0 == 0 && surviving.count > 1 ? 0 : 1
                for (offset, item) in surviving.enumerated() {
                    guard item.1 > previous, item.1 < clip.frameCount, !cd || item.1.isMultiple(of: 588) else { return nil }
                    var entry = Data(repeating: 0, count: 12)
                    Self.setFrame(item.1 - start, in: &entry)
                    guard let number = UInt8(exactly: firstNumber + offset) else { return nil }
                    entry[8] = number
                    record.append(entry)
                    previous = item.1
                }
                records.append(record)
            }
            guard !records.isEmpty else { return nil }
            var result = header
            result.append(UInt8(records.count + 1))
            for record in records { result.append(record) }
            var end = leadOut
            Self.setFrame(clip.frameCount, in: &end)
            result.append(end)
            return result
        }

        private static func setFrame(_ frame: Int, in data: inout Data) {
            var value = UInt64(frame).bigEndian
            withUnsafeBytes(of: &value) { data.replaceSubrange(0..<8, with: $0) }
        }
    }

    static func cue(disc: UUID, track: Int, index: Int, at frame: Int) -> AudioClip.Cue {
        let label = index < 0 ? "start" : "index " + String(index)
        return .init(frame: frame, name: "Track " + String(track) + " " + label,
                     discIndex: .init(disc: disc, track: track, index: index))
    }
}

extension FLACDiscLayout {
    struct TextSheet {
        struct Index {
            let line: Int
            let track: Int
            let number: Int
            let sectors: Int
        }

        let field: String
        let lines: [String]
        let indices: [Index]
        let sections: [(line: Int, track: Int)]

        init?(_ raw: Data) {
            guard let field = String(data: raw, encoding: .utf8), field.uppercased().hasPrefix("CUESHEET=") else { return nil }
            self.field = field
            lines = String(field.dropFirst(9)).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            var sections: [(Int, Int)] = [], indices: [Index] = []
            var files = 0
            var seen = Set<String>()
            for (row, line) in lines.enumerated() {
                let words = line.split(whereSeparator: \.isWhitespace)
                switch words.first?.uppercased() {
                case "FILE":
                    files += 1
                    guard files == 1 else { return nil }
                case "TRACK":
                    guard words.count == 3, let track = Int(words[1]), (1...99).contains(track),
                          !sections.contains(where: { $0.1 == track }) else { return nil }
                    sections.append((row, track))
                case "INDEX":
                    guard words.count == 3, let track = sections.last?.1, let index = Int(words[1]), (0...99).contains(index),
                          seen.insert("\(track)/\(index)").inserted else { return nil }
                    let parts = words[2].split(separator: ":", omittingEmptySubsequences: false)
                    let time = parts.compactMap { Int($0) }
                    guard parts.count == 3, time.count == 3, (0...999_999).contains(time[0]), (0..<60).contains(time[1]), (0..<75).contains(time[2]) else { return nil }
                    let sectors = (time[0] * 60 + time[1]) * 75 + time[2]
                    indices.append(Index(line: row, track: track, number: index, sectors: sectors))
                default: continue
                }
            }
            guard !indices.isEmpty else { return nil }
            self.sections = sections
            self.indices = indices
        }

        func cues(disc: UUID, rate: Double) -> [AudioClip.Cue] {
            indices.compactMap { index in
                guard let frame = Int(exactly: (Double(index.sectors) * rate / 75).rounded()) else { return nil }
                return FLACDiscLayout.cue(disc: disc, track: index.track, index: index.number, at: frame)
            }
        }

        func encoded(for clip: AudioClip, disc: UUID) -> Data? {
            var result = lines.map(Optional.some)
            let cues = Dictionary(grouping: clip.cuePoints.filter { $0.discIndex?.disc == disc }, by: \.discIndex)
            var retained = Set<Int>()
            var nextNumber: [Int: Int] = [:]
            let remaining = Dictionary(grouping: indices.filter {
                cues[FLACDiscIndex(disc: disc, track: $0.track, index: $0.number)] != nil
            }, by: \.track)
            var previous = -1
            for index in indices {
                guard let points = cues[FLACDiscIndex(disc: disc, track: index.track, index: index.number)] else {
                    result[index.line] = nil
                    continue
                }
                guard points.count == 1, let point = points.first,
                      let sector = Int(exactly: (Double(point.frame) * 75 / clip.sampleRate).rounded()),
                      Int(exactly: (Double(sector) * clip.sampleRate / 75).rounded()) == point.frame,
                      sector > previous, point.frame < clip.frameCount else { return nil }
                previous = sector
                retained.insert(index.track)
                let firstNumber = index.number == 0 && (remaining[index.track]?.count ?? 0) > 1 ? 0 : 1
                let number = nextNumber[index.track] ?? firstNumber
                guard number <= 99 else { return nil }
                nextNumber[index.track] = number + 1
                if sector != index.sectors || number != index.number {
                    let prefix = lines[index.line].prefix(while: \.isWhitespace)
                    func two(_ value: Int) -> String { value < 10 ? "0" + String(value) : String(value) }
                    result[index.line] = prefix + "INDEX " + two(number) + " " + two(sector / 4500) + ":" + two(sector / 75 % 60) + ":" + two(sector % 75)
                }
            }
            guard !retained.isEmpty else { return nil }
            for (n, section) in sections.enumerated() where !retained.contains(section.track) {
                let end = n + 1 < sections.count ? sections[n + 1].line : lines.count
                for line in section.line..<end { result[line] = nil }
            }
            if result.compactMap({ $0 }) == lines { return Data(field.utf8) }
            return Data((field.prefix(9) + result.compactMap { $0 }.joined(separator: "\n")).utf8)
        }
    }

    static func loadCues(into clip: inout AudioClip) {
        guard let source = clip.sourceFormat else { return }
        let tags = source.containerTags
        var cues = tags[nativeKey].flatMap(Native.init)?.cues(disc: source.discID) ?? []
        cues += tags[textKey].flatMap(TextSheet.init)?.cues(disc: source.discID, rate: clip.sampleRate) ?? []
        // Names and document-only markers have sample precision even when the disc format only supports sectors.
        if let bytes = tags[markerKey], let saved = try? JSONDecoder().decode([Marker].self, from: bytes) {
            let byFrame = Dictionary(cues.map { ($0.frame, $0) }, uniquingKeysWith: { first, _ in first })
            let namedFrames = Set(saved.map(\.frame))
            clip.cuePoints = saved.map { marker in
                .init(frame: marker.frame, name: marker.name, discIndex: byFrame[marker.frame]?.discIndex)
            } + cues.filter { !namedFrames.contains($0.frame) }
        } else { clip.cuePoints = cues }
    }

    static func metadata(for clip: AudioClip) -> (tags: [String: Data], losesSheet: Bool) {
        guard let source = clip.sourceFormat else { return ([:], false) }
        var result = source.containerTags
        var loses = false
        if let native = result[nativeKey] {
            let updated = Native(native)?.encoded(for: clip, disc: source.discID)
            result[nativeKey] = updated
            loses = updated == nil
        }
        if let text = result[textKey] {
            let updated = TextSheet(text)?.encoded(for: clip, disc: source.discID)
            result[textKey] = updated
            loses = loses || updated == nil
        }
        if result[EncodedFileMetadata.flacCueSheetPresent] != nil && result[nativeKey] == nil && result[textKey] == nil { loses = true }
        return (result, loses)
    }
}
