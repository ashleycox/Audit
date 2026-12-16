import Foundation

/// Boundaries are half open and gaps belong to the preceding track. The
/// same positions drive the list, the listening excerpt and the writer.
struct SequenceReview: Sendable {
    enum Destination: Sendable {
        case album(separate: Bool, listening: AudioEncoding?)
        case sections(base: String, encoding: AudioEncoding)
        case continuous(name: String, encoding: AudioEncoding, markers: Bool)

        var chapters: AudioEncoding? {
            switch self {
            case .album(_, let format): format
            case .sections: nil
            case .continuous(_, let format, let markers): markers ? format : nil
            }
        }

        func filename(_ track: AlbumSequence.Track, index: Int) -> String {
            let number = String(format: "%03d", index + 1)
            let custom = track.filename.trimmingCharacters(in: .whitespacesAndNewlines)
            switch self {
            case .album(let separate, _):
                guard separate else { return "Master.wav" }
                return (custom.isEmpty ? number + " " + ExportPlan.clean(track.title) : custom) + ".wav"
            case .sections(let base, let encoding):
                return (custom.isEmpty ? ExportPlan.clean(base) + " " + number : custom) + "." + encoding.fileExtension
            case .continuous(let name, let encoding, _):
                return name + "." + encoding.fileExtension
            }
        }

        var individual: Bool {
            switch self {
            case .album(let separate, _): separate
            case .sections: true
            case .continuous: false
            }
        }
    }

    struct Entry: Identifiable, Sendable {
        let id: UUID
        let number: Int
        let title: String
        let frames: Range<Int>
        let gap: Int
        let output: String
        let last: Bool
        var errors = [String]()
        var notes = [String]()

        var timing: String {
            let join = gap > 0 ? "Gap \(gap) frames" : last ? "End" : "Direct join"
            return "Start \(frames.lowerBound) · \(frames.count) frames · " + join
        }
    }

    let entries: [Entry]
    let frames: Int
    let rate: Double
    var errors: [String] { entries.flatMap(\.errors) }
    var valid: Bool { !entries.isEmpty && errors.isEmpty }
    var total: String {
        let duration = EditorTime.string(frame: frames, rate: rate)
        let notes = entries.filter { !$0.notes.isEmpty }.count
        let count = entries.filter { !$0.errors.isEmpty }.count
        let summary = "\(duration) · \(frames) frames"
        if count > 0 { return summary + " · Check \(count) items" }
        return notes > 0 ? summary + " · \(notes) with notes" : summary
    }

    init(tracks: [AlbumSequence.Track], rate: Double, destination: Destination,
         ratio: Double = 1, actual: [TimelineNamedRange]? = nil) {
        let actual = actual?.count == tracks.count ? actual : nil
        var rows = [Entry]()
        var cursor = 0
        var filenames = [String: Int]()
        var codes = [String: Int]()
        var previousCD = -1
        var previousChapter: UInt64?
        if case .album = destination {
            for name in ["master.wav", "original transfer.wav", "listening copy.wav"] { filenames[name] = -1 }
        }
        for (index, track) in tracks.enumerated() {
            let name = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let output = destination.filename(track, index: index)
            let start = actual?[index].frames.lowerBound ?? cursor
            let end: Int
            if let actual {
                end = actual[index].frames.upperBound
            } else {
                let a = (Double(track.range.lowerBound) * ratio).rounded()
                let b = (Double(track.range.upperBound) * ratio).rounded()
                let length = Int(exactly: b - a) ?? 0
                end = length > 0 && length <= Int.max - start ? start + length : start
            }
            var row = Entry(id: track.id, number: index + 1, title: name, frames: start..<end,
                            gap: track.gap, output: output, last: index == tracks.count - 1)
            if name.isEmpty || name.rangeOfCharacter(from: .controlCharacters) != nil {
                row.errors.append("Enter a title without line breaks.")
            }
            if row.frames.isEmpty { row.errors.append("Choose a longer source range.") }
            if track.gap < 0 || Double(track.gap) > rate * 600 || track.gap > Int.max - end {
                row.errors.append("Enter a gap from zero to ten minutes.")
                cursor = end
            } else { cursor = end + track.gap }
            if destination.individual {
                if output != ExportPlan.clean(output) || output.utf8.count > 255 {
                    row.errors.append("Use a short output name without slashes or a leading dot.")
                }
                let key = output.precomposedStringWithCanonicalMapping.lowercased()
                if let other = filenames[key] {
                    row.errors.append("Output name already in use.")
                    if other >= 0 { rows[other].errors.append("Output name already in use.") }
                } else { filenames[key] = index }
            }
            if case .album = destination {
                let code = track.normalizedISRC
                if !code.isEmpty {
                    if !track.validISRC { row.errors.append("Check the 12-character ISRC.") }
                    if let other = codes[code] {
                        row.errors.append("Duplicate ISRC.")
                        rows[other].errors.append("Duplicate ISRC.")
                    } else { codes[code] = index }
                }
                let cd = Double(start) * 75 / rate
                if let tick = Int(exactly: cd.rounded()), tick < 450_000, tick > previousCD, tracks.count <= 99 {
                    if abs(cd - Double(tick)) > 0.000001 { row.notes.append("CUE start rounds to CD frame \(tick).") }
                    previousCD = tick
                } else { row.notes.append("CUE omitted. Check the CD start or track count.") }
                if Double(row.frames.count) < 4 * rate { row.notes.append("Less than four seconds for CD.") }
            }
            if let format = destination.chapters, let scale = format.chapterScale {
                let exact = Double(start) * Double(scale) / rate
                if let tick = UInt64(exactly: exact.rounded()), tick != previousChapter,
                   index < 255, format == .mp3 ? tick < UInt32.max : name.utf8.count <= 255 {
                    if abs(exact - Double(tick)) > 0.000001 {
                        row.notes.append(format.exportName + " chapter start rounds to " + String(tick) + "/\(scale) s.")
                    }
                    previousChapter = tick
                } else { row.errors.append("Check the chapter count, title length and distance from the previous start.") }
            }
            rows.append(row)
        }
        entries = rows
        frames = cursor
        self.rate = rate
    }

    /// Audition the selected join only. Include the gap exactly once and
    /// never extend past the neighbouring programme intervals.
    func transition(after index: Int, seconds: Double) throws -> Range<Int> {
        guard entries.indices.contains(index), index < entries.count - 1, (0.1...30).contains(seconds),
              let context = Int(exactly: (seconds * rate).rounded()) else { throw AudioEditError.invalidRange }
        let a = entries[index].frames, b = entries[index + 1].frames
        return (a.upperBound - min(a.count, context))..<(b.lowerBound + min(b.count, context))
    }
}

extension AlbumSequence.Track {
    var normalizedISRC: String {
        isrc.uppercased().filter { $0 != "-" && !$0.isWhitespace }
    }

    var validISRC: Bool {
        let code = normalizedISRC
        return code.count == 12 && code.allSatisfy(\.isASCII) &&
            code.prefix(2).allSatisfy(\.isLetter) && code.dropFirst(2).prefix(3).allSatisfy { $0.isLetter || $0.isNumber }
            && code.suffix(7).allSatisfy(\.isNumber)
    }
}
