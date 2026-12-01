import Foundation

enum RepeatedTakes {
    private struct Word {
        let key: String
        let display: String
        let range: Range<Int>
    }

    /// Prefer the longest repeated phrase in an utterance, so a single retake doesn't produce dozens of fragments.
    @concurrent static func find(in rows: [AudioLandmark], range: Range<Int>, minimumWords: Int = 3) async throws -> [AnalysisFinding] {
        guard (2...8).contains(minimumWords) else { throw AudioEditError.invalidParameter }
        var takes: [[Word]] = []
        var sources: [AudioLandmark] = []
        for row in rows where row.kind == .transcript && row.range.overlaps(range) {
            let units = row.words.isEmpty ? [TranscriptWord(text: row.text, range: row.range, confidence: nil)] : row.words
            let words = units.flatMap { unit -> [Word] in
                guard unit.range.overlaps(range) else { return [] }
                return unit.text.split { !$0.isLetter && !$0.isNumber }.map { part in
                    let display = String(part)
                    return Word(key: display.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current),
                                display: display, range: unit.range.clamped(to: range))
                }
            }
            if words.count >= minimumWords { takes.append(words); sources.append(row) }
        }
        var covered = takes.map { _ in IndexSet() }
        var findings: [AnalysisFinding] = []
        for size in (minimumWords...8).reversed() {
            var groups = [String: [(Int, Int)]]()
            for (index, take) in takes.enumerated() where take.count >= size {
                try Task.checkCancellation()
                for start in 0...(take.count - size) where !covered[index].intersects(integersIn: start..<(start + size)) {
                    let key = take[start..<(start + size)].map(\.key).joined(separator: " ")
                    groups[key, default: []].append((index, start))
                }
            }
            for (_, positions) in groups.sorted(by: { $0.key < $1.key }) where positions.count >= 2 {
                var matches: [(Int, Int)] = []
                for (take, start) in positions where !covered[take].intersects(integersIn: start..<(start + size)) {
                    // Ignore repeated word windows that overlap within one take so a single
                    // utterance is not counted as multiple takes.
                    if let last = matches.last, last.0 == take && last.1 + size > start { continue }
                    matches.append((take, start))
                }
                guard matches.count > 1 else { continue }
                // An eight-word index locates candidates. Extend both ends of the common phrase,
                // including long takes, without joining overlapping repetitions in one utterance.
                var left = 0, right = size
                let spacing = zip(matches, matches.dropFirst()).compactMap { a, b in a.0 == b.0 ? b.1 - a.1 : nil }.min() ?? Int.max
                func commonWord(at offset: Int) -> Bool {
                    var key: String?
                    for (take, start) in matches {
                        let i = start + offset
                        guard takes[take].indices.contains(i), !covered[take].contains(i) else { return false }
                        let word = takes[take][i].key
                        if let key, key != word { return false }
                        key = word
                    }
                    return true
                }
                while right - left < spacing, commonWord(at: left - 1) { try Task.checkCancellation(); left -= 1 }
                while right - left < spacing, commonWord(at: right) { try Task.checkCancellation(); right += 1 }
                for (index, position) in matches.enumerated() {
                    let (take, start) = position
                    let interval = (start + left)..<(start + right)
                    let words = takes[take][interval]
                    guard let first = words.first, let last = words.last else { continue }
                    covered[take].insert(integersIn: interval)
                    findings.append(.init(kind: .retake, range: first.range.lowerBound..<last.range.upperBound,
                                          title: words.map(\.display).joined(separator: " "), detail: [sources[take].sourceLabel, "Occurrence \(index + 1) of \(matches.count)"].compactMap { $0 }.joined(separator: " · "), trackID: sources[take].sourceTrack))
                }
            }
        }
        return findings.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}
