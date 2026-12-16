import Foundation

extension AudioEncoding {
    var chapterScale: Int? {
        switch self {
        case .mp3: 1000
        case .aac, .alac: 10_000_000
        default: nil
        }
    }
}

/// Use the public chapter time base of each format. IDs are re-created in
/// chronological order after edits. Never carry stale offsets into new audio.
struct AudioChapters {
    struct Chapter: Equatable {
        var time: UInt64
        var title: String
    }

    static func timeline(_ cues: [AudioClip.Cue], frames: Int, rate: Double, encoding: AudioEncoding) throws -> [Chapter] {
        guard let scale = encoding.chapterScale else { return [] }
        let markers = cues.sorted { $0.frame < $1.frame }
        guard markers.count <= 255 else {
            throw AudioEditError.unsupportedEncoding("Use at most 255 chapters per file or turn off Include markers.")
        }
        var result = [Chapter]()
        for cue in markers {
            guard (0...frames).contains(cue.frame), !cue.name.contains("\0"),
                  let time = UInt64(exactly: (Double(cue.frame) / rate * Double(scale)).rounded()),
                  encoding == .mp3 ? time < UInt32.max : cue.name.utf8.count <= 255 else {
                throw AudioEditError.unsupportedEncoding("Check the chapter positions and titles. M4A chapter titles can contain up to 255 UTF-8 bytes.")
            }
            guard result.last.map({ $0.time < time }) != false else {
                throw AudioEditError.unsupportedEncoding("Two chapter starts coincide at the output time resolution. Move one or omit markers.")
            }
            result.append(.init(time: time, title: cue.name))
        }
        return result
    }

    static func read(_ tags: [String: Data], encoding: AudioEncoding) throws -> [Chapter] {
        switch encoding {
        case .mp3:
            guard let tag = tags["ID3v2"], tag.range(of: Data("CHAP".utf8)) != nil else { return [] }
            return try ID3Chapters(tag).chapters()
        case .aac, .alac:
            guard let tag = tags["udta"] else { return [] }
            return try MPEG4UserData.chapters(in: tag)
        default: return []
        }
    }

    static func cues(_ chapters: [Chapter], encoding: AudioEncoding, rate: Double, frames: Int) -> [AudioClip.Cue] {
        guard let scale = encoding.chapterScale else { return [] }
        return chapters.compactMap { chapter in
            guard let frame = Int(exactly: (Double(chapter.time) / Double(scale) * rate).rounded()),
                  Double(frame) <= Double(frames) + ceil(rate / Double(scale)) else { return nil }
            return AudioClip.Cue(frame: min(frames, frame), name: chapter.title)
        }
    }
}

/// Preserve unrelated frames byte-for-byte. v2.3 frame lengths are plain
/// big-endian, whereas v2.4 and the outer tag use synchsafe sizes.
struct ID3Chapters {
    private let version: UInt8
    private let frames: [(String, Data, Data)]
    private static let invalid = AudioEditError.unsupportedEncoding("The existing ID3 chapter tag cannot be safely updated. Export a copy with text tags disabled.")

    init(_ tag: Data?) throws {
        guard let tag else { version = 4; frames = []; return }
        guard tag.count >= 10, tag.prefix(3) == Data("ID3".utf8), (3...4).contains(tag[3]), tag[5] == 0 else {
            throw Self.invalid
        }
        version = tag[3]
        frames = try Self.parse(Data(tag.dropFirst(10)), version: version)
    }

    private static func parse(_ input: Data, version: UInt8) throws -> [(String, Data, Data)] {
        var values = [(String, Data, Data)]()
        var position = 0
        while position < input.count, input[position] != 0 {
            guard input.count - position >= 10, values.count < 65_536 else { throw invalid }
            let id = String(decoding: input[position..<(position + 4)], as: UTF8.self)
            let sizes = input[(position + 4)..<(position + 8)]
            guard version == 3 || sizes.allSatisfy({ $0 < 128 }) else { throw invalid }
            let count = sizes.reduce(0) { ($0 << (version == 3 ? 8 : 7)) + Int($1) }
            let start = position + 10
            guard count <= input.count - start else { throw invalid }
            let end = start + count
            values.append((id, input.subdata(in: start..<end), input.subdata(in: position..<end)))
            position = end
        }
        guard input[position...].allSatisfy({ $0 == 0 }) else { throw invalid }
        return values
    }

    func chapters() throws -> [AudioChapters.Chapter] {
        var chapters = [AudioChapters.Chapter]()
        for (kind, payload, _) in frames where kind == "CHAP" {
            guard let separator = payload.firstIndex(of: 0), payload.count - separator >= 17 else { throw Self.invalid }
            let time = payload[(separator + 1)..<(separator + 5)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            let nested = try Self.parse(Data(payload.dropFirst(separator + 17)), version: version)
            var title = ""
            if let data = nested.first(where: { $0.0 == "TIT2" })?.1, let code = data.first {
                let encoding: String.Encoding = switch code {
                case 1: .utf16
                case 2: .utf16BigEndian
                case 3: .utf8
                default: .isoLatin1
                }
                title = String(data: data.dropFirst(), encoding: encoding)?.trimmingCharacters(in: .init(charactersIn: "\0")) ?? ""
            }
            chapters.append(.init(time: time, title: title))
        }
        return chapters.sorted { $0.time < $1.time }
    }

    private func length(_ count: Int, safe: Bool) throws -> Data {
        guard (0..<0x1000_0000).contains(count) else { throw Self.invalid }
        let bits = safe ? 7 : 8
        return Data((0..<4).reversed().map { UInt8((count >> ($0 * bits)) & ((1 << bits) - 1)) })
    }

    private func frame(_ name: String, _ payload: Data) throws -> Data {
        var data = Data(name.utf8)
        data += try length(payload.count, safe: version == 4)
        data += Data([0, 0])
        data += payload
        return data
    }

    func replacing(with chapters: [AudioChapters.Chapter], frames total: Int, rate: Double) throws -> Data {
        var contents = Data()
        for (name, _, data) in frames where name != "CHAP" && name != "CTOC" { contents += data }
        if !chapters.isEmpty {
            guard let count = UInt8(exactly: chapters.count),
                  let finish = UInt32(exactly: (Double(total) / rate * 1000).rounded()) else { throw Self.invalid }
            var toc = Data("contents\0".utf8) + Data([3, count])
            for (index, item) in chapters.enumerated() {
                let id = Data(("ch" + String(index + 1) + "\0").utf8)
                toc += id
                var chapter = id
                let stop = index + 1 < chapters.count ? chapters[index + 1].time : UInt64(finish)
                guard let start = UInt32(exactly: item.time), let end = UInt32(exactly: stop), start <= end else { throw Self.invalid }
                for number in [start, end, UInt32.max, UInt32.max] {
                    chapter += withUnsafeBytes(of: number.bigEndian) { Data($0) }
                }
                let text = version == 4 ? Data([3]) + Data(item.title.utf8) : Data([1]) + (item.title.data(using: .utf16) ?? Data())
                chapter += try frame("TIT2", text)
                contents += try frame("CHAP", chapter)
            }
            contents += try frame("CTOC", toc)
        }
        guard !contents.isEmpty else { return Data() }
        var tag = Data("ID3".utf8) + Data([version, 0, 0])
        tag += try length(contents.count, safe: true)
        tag += contents
        return tag
    }
}
