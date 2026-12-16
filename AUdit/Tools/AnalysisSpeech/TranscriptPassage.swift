import Foundation

/// AppKit selections are UTF-16 offsets. Keep that space separate from
/// sample-frame positions, and keep source IDs for overlapping microphones.
struct TranscriptPassage: Sendable {
    struct Span: Sendable, Equatable {
        let text: NSRange
        let frames: Range<Int>
        let track: UUID?
        let caption: UUID
        let word: Int?
    }

    private(set) var text = ""
    private(set) var spans = [Span]()

    init(_ captions: [AudioLandmark]) {
        var offset = 0
        for row in captions.filter({ $0.kind == .transcript }).sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard !row.range.isEmpty, !row.text.isEmpty else { continue }
            if offset > 0 {
                text.append("\n")
                offset += 1
            }
            if let label = row.sourceLabel, !label.isEmpty {
                let prefix = label + " — "
                text += prefix
                offset += prefix.utf16.count
            }
            let string = row.text as NSString
            var words = [Span]()
            var position = 0
            for (index, word) in row.words.enumerated() {
                // Advance the search cursor to distinguish repeated words. If an
                // edited caption lacks reliable alignment, use the full caption.
                let match = string.range(of: word.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                         options: [.caseInsensitive, .diacriticInsensitive],
                                         range: NSRange(location: position, length: string.length - position))
                guard match.location != NSNotFound, match.length > 0, !word.range.isEmpty,
                      word.range.clamped(to: row.range) == word.range else { words = []; break }
                words.append(.init(text: NSRange(location: offset + match.location, length: match.length),
                                   frames: word.range, track: row.sourceTrack, caption: row.id, word: index))
                position = NSMaxRange(match)
            }
            if words.isEmpty {
                words = [.init(text: NSRange(location: offset, length: string.length),
                               frames: row.range, track: row.sourceTrack, caption: row.id, word: nil)]
            }
            text += row.text
            offset += string.length
            spans += words
        }
    }

    func selected(_ range: NSRange) -> [Span] {
        guard range.location != NSNotFound, range.length > 0, range.location >= 0,
              range.location <= Int.max - range.length else { return [] }
        let lower = spans.partitioningIndex { NSMaxRange($0.text) > range.location }
        return Array(spans[lower...].prefix { $0.text.location < NSMaxRange(range) })
    }

    func textRange(for frames: Range<Int>, tracks: Set<UUID>) -> NSRange? {
        guard !frames.isEmpty else { return nil }
        let words = spans.filter { word in
            word.frames.overlaps(frames) && (tracks.isEmpty || word.track.map(tracks.contains) != false)
        }
        guard let first = words.first, let last = words.last else { return nil }
        return NSUnionRange(first.text, last.text)
    }

    static func bounds(_ words: [Span]) -> Range<Int>? {
        guard let lo = words.map(\.frames.lowerBound).min(), let hi = words.map(\.frames.upperBound).max() else { return nil }
        return lo..<hi
    }

    /// Spelling corrections change only the transcript. Preserve word timing
    /// while clearing translations and confidence based on the old spelling.
    func corrected(_ span: Span, with value: String, in captions: [AudioLandmark]) throws -> [AudioLandmark] {
        let spelling = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spelling.isEmpty, let row = captions.firstIndex(where: { $0.id == span.caption }),
              spans.contains(span) else { throw AudioEditError.invalidRange }
        var result = captions
        if let index = span.word {
            var words = result[row].words
            guard words.indices.contains(index), words[index].range == span.frames else { throw AudioEditError.invalidRange }
            let line = result[row].text as NSString
            let alignment = TranscriptPassage([result[row]])
            guard let current = alignment.spans.first(where: { $0.word == index }) else { throw AudioEditError.invalidRange }
            let prefix = (alignment.text as NSString).length - line.length
            let local = NSRange(location: current.text.location - prefix, length: current.text.length)
            let corrected = line.replacingCharacters(in: local, with: spelling)
            result[row].correct(corrected)
            words[index].text = spelling
            words[index].confidence = nil
            result[row].words = words
        } else {
            result[row].correct(spelling)
        }
        return result
    }

    /// The comparison gain applies to previews only. Use the same reference
    /// for each take and leave room for the loudest peak.
    @concurrent static func matched(_ takes: [AudioClip]) async throws -> AudioClip {
        guard let first = takes.first else { throw AudioEditError.invalidRange }
        let levels = try takes.map { try LevelAnalysis.measure($0, loudness: false) }
        let safe = levels.compactMap { read -> Double? in
            guard let rms = read.level, read.peak > 0 else { return nil }
            return rms - 20 * log10(read.peak) - 1
        }.min() ?? -24
        let level = min(-24, safe)
        let clips = try zip(takes, levels).map { clip, read in
            try AudioEffects.gain(clip, decibels: read.level.map { level - $0 } ?? 0)
        }
        return try AudioClip.joining(clips, sampleRate: first.sampleRate, channels: first.channelCount)
    }
}
