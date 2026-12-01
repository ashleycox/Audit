import CryptoKit
import Foundation

enum TranscriptSearch {
    /// Word/phrase focus follows the same caption through a search refresh or move.
    static func wordID(in caption: UUID, at offset: Int, count: Int = 1) -> UUID {
        var source = caption.uuid, index = Int64(offset).bigEndian, length = Int64(count).bigEndian
        var hash = SHA256()
        withUnsafeBytes(of: &source) { hash.update(bufferPointer: $0) }
        withUnsafeBytes(of: &index) { hash.update(bufferPointer: $0) }
        withUnsafeBytes(of: &length) { hash.update(bufferPointer: $0) }
        // Derive a stable result ID from the caption and its word span so repeating a search can
        // recover the same finding.
        return hash.finalize().withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private struct Token {
        let caption: UUID
        let offset: Int
        let key: String
        let text: String
        let range: Range<Int>
    }

    private static func keys(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func phrases(_ query: String, in landmarks: [AudioLandmark]) -> [AnalysisFinding] {
        // Search each source track on its own. A phrase may cross caption boundaries within a track, while
        // simultaneous speakers keep independent token streams.
        let groups = Dictionary(grouping: landmarks.filter { $0.kind == .transcript }, by: \.sourceTrack)
        return groups.values.flatMap { group in
            matches(query, in: group).map { match in
                var row = match; row.trackID = group.first?.sourceTrack; row.detail = group.first?.sourceLabel ?? ""
                return row
            }
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func matches(_ query: String, in landmarks: [AudioLandmark]) -> [AnalysisFinding] {
        let needle = keys(query)
        guard !needle.isEmpty else { return [] }
        let tokens = landmarks.filter { $0.kind == .transcript }.sorted { $0.range.lowerBound < $1.range.lowerBound }
            .flatMap { landmark -> [Token] in
                // Older captions may lack timed words. Tokenize the caption's text and use its full range for any hit
                // when finer bounds are unavailable.
                let words = landmark.words.isEmpty ? [TranscriptWord(text: landmark.text, range: landmark.range, confidence: nil)] : landmark.words
                var offset = 0
                return words.flatMap { word in
                    keys(word.text).map { key in
                        defer { offset += 1 }
                        return Token(caption: landmark.id, offset: offset, key: key, text: word.text, range: word.range)
                    }
                }
            }
        guard tokens.count >= needle.count else { return [] }
        return (0...(tokens.count - needle.count)).compactMap { start in
            guard needle.indices.allSatisfy({ needle[$0] == tokens[start + $0].key }) else { return nil }
            let first = tokens[start], last = tokens[start + needle.count - 1]
            guard first.range.lowerBound < last.range.upperBound else { return nil }
            return AnalysisFinding(id: wordID(in: first.caption, at: first.offset, count: needle.count), kind: .word, range: first.range.lowerBound..<last.range.upperBound, title: query)
        }
    }
}

struct AnalysisSpanMap {
    struct Span {
        let store: UUID
        let location: Range<Int>
        let offset: Int
    }
    private let old: [Span]
    private let indexed: [UUID: [Span]]

    init(from original: AudioClip, to current: AudioClip) {
        func spans(_ clip: AudioClip) -> [Span] {
            var spans: [Span] = []
            clip.forEachStoredSpan(in: 0..<clip.frameCount) { spans.append(Span(store: $1, location: $0, offset: $2)) }
            return spans
        }
        old = spans(original)
        indexed = Dictionary(grouping: spans(current), by: \.store)
    }

    /// Keep only unambiguous, contiguous surviving audio. New material must be analysed again.
    func relocated(_ range: Range<Int>) -> Range<Int>? {
        guard !range.isEmpty else { return nil }
        var cursor = range.lowerBound
        var destination: Int?
        let first = old.partitioningIndex { $0.location.upperBound > cursor }
        for span in old[first...] {
            guard cursor < range.upperBound else { break }
            guard span.location.contains(cursor) else { return nil }
            // Use the sample store's coordinates to match the old and new clip pieces. A cut shifts their
            // locations in the document while preserving the saved source offset.
            let offset = span.offset + (cursor - span.location.lowerBound)
            let length = min(span.location.upperBound, range.upperBound) - cursor
            var candidates: [Int] = []
            for next in indexed[span.store] ?? [] where next.offset <= offset && offset - next.offset < next.location.count {
                let start = next.location.lowerBound + (offset - next.offset)
                if length <= next.location.upperBound - start { candidates.append(start) }
            }
            // Require one destination for every segment and one shared translation across the entire finding.
            // This excludes duplicated audio and ranges interrupted by an edit.
            guard candidates.count == 1, let found = candidates.first else { return nil }
            if let destination, found - destination != cursor - range.lowerBound { return nil }
            if destination == nil { destination = found }
            cursor += length
        }
        guard cursor == range.upperBound, let destination else { return nil }
        return destination..<(destination + range.count)
    }
}

extension Array {
    func partitioningIndex(_ predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            if predicate(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
