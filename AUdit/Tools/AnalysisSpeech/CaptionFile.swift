import Foundation

enum CaptionFile {
    enum Format: String, CaseIterable { case srt, vtt }
    enum Language: String, CaseIterable { case original, translated, bilingual }

    static func render(_ row: AudioLandmark, language: Language, speakers: Bool) throws -> String {
        let source = row.kind == .sound ? "[\(row.text)]" : row.text
        let lines: [String]
        switch language {
        case .original: lines = [source]
        case .translated, .bilingual:
            if row.kind == .sound { lines = [source] }
            else {
                guard let translation = row.translation, !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ToolFailure.problem("Translate or correct all spoken captions before exporting a translated file.")
                }
                lines = language == .bilingual ? [source, translation] : [translation]
            }
        }
        // A source label on its own is not a caption. Keep missing wording
        // visible to delivery checks even when the row has a speaker name.
        if language != .translated || row.kind == .sound {
            guard !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        }
        let attributed = speakers ? lines.map(row.attributedToSource) : lines
        return attributed.flatMap { $0.split(whereSeparator: \.isNewline) }.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func contents(_ rows: [AudioLandmark], rate: Double, format: Format,
                         language: Language = .original, speakers: Bool = true) throws -> String {
        guard rate.isFinite, rate > 0 else { throw AudioEditError.invalidFormat }
        var entries: [String] = []
        for row in rows.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where row.kind == .transcript || row.kind == .sound {
            try Task.checkCancellation()
            guard row.range.lowerBound >= 0, !row.range.isEmpty else { throw AudioEditError.invalidRange }
            let content = try render(row, language: language, speakers: speakers)
            guard !content.isEmpty else { continue }
            // Caption formats use millisecond timestamps. Convert the frame boundaries only after
            // checking the source rate and interval.
            guard let start = Int(exactly: (Double(row.range.lowerBound) / rate * 1000).rounded()),
                  let end = Int(exactly: (Double(row.range.upperBound) / rate * 1000).rounded()), start < Int.max else {
                throw AudioEditError.invalidRange
            }
            let startText = timestamp(start, format: format), endText = timestamp(max(start + 1, end), format: format)
            let escaped = content.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            let sequence = format == .srt ? "\(entries.count + 1)\n" : ""
            entries.append(sequence + "\(startText) --> \(endText)\n" + escaped)
        }
        guard !entries.isEmpty else { throw ToolFailure.problem("There are no captions to export.") }
        return (format == .vtt ? "WEBVTT\n\n" : "") + entries.joined(separator: "\n\n") + "\n"
    }

    private static func timestamp(_ total: Int, format: Format) -> String {
        func digits(_ value: Int, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return digits(total / 3_600_000, 2) + ":" + digits(total / 60_000 % 60, 2) + ":" + digits(total / 1000 % 60, 2)
            + (format == .srt ? "," : ".") + digits(total % 1000, 3)
    }

    @concurrent static func write(_ rows: [AudioLandmark], rate: Double, format: Format,
                                  language: Language, speakers: Bool = true, to url: URL) async throws {
        let content = try contents(rows, rate: rate, format: format, language: language, speakers: speakers)
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}
