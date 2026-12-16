import Foundation

/// Single-file CUE uses 75 positions per second. The tab-separated label
/// format keeps precise time bounds for workflows that need sample accuracy.
enum AlbumExchange {
    private static let locale = Locale(identifier: "en_US_POSIX")

    static func labels(_ side: AlbumSequence.Side) -> String {
        func time(_ frame: Int) -> String {
            String(format: "%.10f", locale: locale, Double(frame) / side.audio.sampleRate)
        }
        return side.titles.map { name in
            time(name.frames.lowerBound) + "\t" + time(name.frames.upperBound) + "\t" + name.name + "\n"
        }.joined()
    }

    static func cue(_ side: AlbumSequence.Side, album: String = "", artist: String = "") -> String? {
        guard side.titles.count <= 99 else { return nil }
        func quoted(_ name: String) -> String { "\"" + name.replacingOccurrences(of: "\"", with: "’") + "\"\n" }
        var output = album.isEmpty ? "" : "TITLE " + quoted(album)
        if !artist.isEmpty { output += "PERFORMER " + quoted(artist) }
        output += "FILE \"Master.wav\" WAVE\n"
        var previous = -1
        func tick(_ frame: Int) -> Int? { Int(exactly: (Double(frame) * 75 / side.audio.sampleRate).rounded()) }
        func time(_ tick: Int) -> String {
            String(format: "%02d:%02d:%02d", tick / 4500, (tick / 75) % 60, tick % 75)
        }
        for (i, item) in side.titles.enumerated() {
            guard let start = tick(item.frames.lowerBound), start > previous, start < 450000 else { return nil }
            output += String(format: "  TRACK %02d AUDIO\n", i + 1)
            output += "    TITLE " + quoted(item.name)
            if side.codes.indices.contains(i), !side.codes[i].isEmpty {
                output += "    ISRC " + side.codes[i] + "\n"
            }
            if i > 0, let gap = tick(side.titles[i - 1].frames.upperBound), gap > previous, gap < start {
                output += "    INDEX 00 " + time(gap) + "\n"
            }
            output += "    INDEX 01 " + time(start) + "\n"
            previous = start
        }
        return output
    }

    @concurrent static func load(_ url: URL, source: AudioClip) async throws -> [AlbumSequence.Track] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        return try parse(String(contentsOf: url, encoding: .utf8), cue: url.pathExtension.lowercased() == "cue",
                         frames: source.frameCount, rate: source.sampleRate)
    }

    static func parse(_ text: String, cue: Bool, frames: Int, rate: Double) throws -> [AlbumSequence.Track] {
        let invalid = ToolFailure.problem("Check track titles, chronological positions and source length. Use a single-file CUE or tab-separated label file.")
        guard rate.isFinite, rate > 0, frames > 0 else { throw invalid }
        var marks: [(name: String, start: Int, end: Int?, pregap: Int?)] = []
        var title: String?, pregap: Int?, files = 0, awaitingIndex = false
        var codes = [Int: String]()
        var numbers = Set<Int>()
        func frame(_ seconds: Double) throws -> Int {
            guard seconds >= 0, let value = Int(exactly: (seconds * rate).rounded()), value <= frames else { throw invalid }
            return value
        }
        for row in text.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            if !cue {
                let fields = row.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard fields.count == 3, let a = Double(fields[0]), let b = Double(fields[1]), b >= a else { throw invalid }
                marks.append((String(fields[2]), try frame(a), b == a ? nil : try frame(b), nil))
                continue
            }
            let tokens = row.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard let head = tokens.first else { continue }
            switch head.uppercased() {
            case "FILE":
                files += 1
                guard files == 1 else { throw invalid }
            case "TRACK":
                guard !awaitingIndex, tokens.count == 3, tokens[2].uppercased() == "AUDIO",
                      let number = Int(tokens[1]), (1...99).contains(number), numbers.insert(number).inserted else { throw invalid }
                awaitingIndex = true
                title = nil
                pregap = nil
            case "ISRC" where awaitingIndex:
                guard tokens.count == 2, codes[marks.count] == nil else { throw invalid }
                codes[marks.count] = String(tokens[1])
            case "TITLE" where awaitingIndex:
                let value = row.drop(while: \.isWhitespace).dropFirst(head.count).trimmingCharacters(in: .whitespaces)
                title = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "INDEX":
                guard tokens.count == 3 else { throw invalid }
                if tokens[1] != "00" && tokens[1] != "01" { continue }
                let stamp = tokens[2].split(separator: ":", omittingEmptySubsequences: false)
                guard awaitingIndex, stamp.count == 3, let m = Int(stamp[0]), let s = Int(stamp[1]), let f = Int(stamp[2]),
                      (0...9999).contains(m), (0..<60).contains(s), (0..<75).contains(f) else { throw invalid }
                let point = try frame(Double(m * 60 + s) + Double(f) / 75)
                if tokens[1] == "00" { pregap = point; continue }
                marks.append((title ?? "Track \(marks.count + 1)", point, nil, pregap))
                awaitingIndex = false
            default: continue
            }
        }
        guard !marks.isEmpty, !awaitingIndex else { throw invalid }
        return try marks.indices.map { i in
            let mark = marks[i]
            let next = i + 1 == marks.count ? frames : marks[i + 1].start
            let stop = mark.end ?? (i + 1 == marks.count ? frames : marks[i + 1].pregap ?? next)
            guard mark.start < stop, stop <= next, !mark.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw invalid }
            return AlbumSequence.Track(title: mark.name, range: mark.start..<stop, gap: next - stop, isrc: codes[i] ?? "")
        }
    }
}
