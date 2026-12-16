import Foundation

/// The ordinal disambiguates distinct passages whose leading padding
/// reaches the same frame. Only an identical query may resume a search.
struct PassageLocation: Sendable {
    let revision: UInt64
    let query: PassageQuery
    let frame: Int
    let index: Int
}

struct PassageQuery: Equatable, Sendable {
    let range: Range<Int>
    let channels: [Int]
    let options: DetectionOptions
    let quiet: Bool

    private func detector(_ bounds: Range<Int>, in clip: AudioClip) throws -> PassageDetector {
        guard options.isValid(for: .find), range.lowerBound >= 0, range.upperBound <= clip.frameCount,
              bounds.lowerBound >= range.lowerBound, bounds.upperBound <= range.upperBound else {
            throw AudioEditError.invalidParameter
        }
        return PassageDetector(options, rate: clip.sampleRate, bounds: bounds, quiet: quiet)
    }

    /// Store one unpadded interval per page and keep the current page in
    /// memory. A one-hour tone can cross a low threshold millions of times.
    /// Browsing it should never require a Range for every crossing.
    @concurrent func search(_ clip: AudioClip, from origin: Int, after ordinal: Int? = nil) async throws -> PassageIndex {
        var detector = try detector(range, in: clip)
        let padding = detector
        let cues = clip.cuePoints
        var cue = 0, previousStart: Int?
        var result = PassageIndex(query: self)
        try detector.scan(clip, channels: options.indices(in: channels)) { raw in
            let match = padding.padded(raw)
            let candidate = ordinal.map { result.count > $0 } ?? (match.upperBound > origin)
            result.append(raw: raw, match: match, candidate: candidate)

            // Both inputs are ordered. Count new markers without sorting
            // all onsets, retaining every frame or double-counting padding.
            let start = match.lowerBound
            guard start != previousStart else { return }
            previousStart = start
            while cue < cues.count && cues[cue].frame < start { cue += 1 }
            if cue == cues.count || cues[cue].frame != start { result.newMarkers += 1 }
        }
        return result
    }

    fileprivate func scan(_ clip: AudioClip, within bounds: Range<Int>, visit: (Range<Int>) -> Void) throws {
        var detector = try detector(bounds, in: clip)
        let padding = try self.detector(range, in: clip)
        try detector.scan(clip, channels: options.indices(in: channels)) { visit(padding.padded($0)) }
    }
}

struct PassageIndex: Sendable {
    static let pageSize = 1_024
    let query: PassageQuery
    private(set) var count = 0
    fileprivate(set) var newMarkers = 0
    private(set) var page = [Range<Int>]()
    private var spans = [Range<Int>]()
    private var firstMatch: Int?
    private var offset = 0

    fileprivate init(query: PassageQuery) { self.query = query }

    var initialIndex: Int { firstMatch ?? count }

    fileprivate mutating func append(raw: Range<Int>, match: Range<Int>, candidate: Bool) {
        if count.isMultiple(of: Self.pageSize) {
            // Retain the page containing the first eligible match. If no
            // match follows the head, Previous starts on the last page.
            if firstMatch == nil {
                offset = count
                page.removeAll(keepingCapacity: true)
            }
            spans.append(raw)
        } else {
            let last = spans.count - 1
            spans[last] = spans[last].lowerBound..<raw.upperBound
        }
        if firstMatch == nil && candidate { firstMatch = count }
        if count - offset < Self.pageSize { page.append(match) }
        count += 1
    }

    func match(at index: Int) -> Range<Int>? {
        guard index >= offset, page.indices.contains(index - offset) else { return nil }
        return page[index - offset]
    }

    /// Each span starts at a genuine run onset, where hysteresis resets.
    /// Apply padding against the complete query bounds, not the page.
    @concurrent func loading(_ index: Int, in clip: AudioClip) async throws -> Self {
        guard (0..<count).contains(index) else { throw AudioEditError.invalidRange }
        if match(at: index) != nil { return self }
        let number = index / Self.pageSize
        var result = self
        result.offset = number * Self.pageSize
        result.page = []
        try query.scan(clip, within: spans[number]) { result.page.append($0) }
        guard result.page.count == min(Self.pageSize, count - result.offset) else { throw AudioEditError.invalidRange }
        return result
    }

    /// Allocate actual marker records only after Add Markers. Merge with
    /// the original records in order so names and identities survive.
    @concurrent func addingMarkers(to clip: AudioClip) async throws -> [AudioClip.Cue] {
        let existing = clip.cuePoints
        var marker = 0
        var merged = [AudioClip.Cue]()
        func add(_ match: Range<Int>) {
            let start = match.lowerBound
            while marker < existing.count && existing[marker].frame <= start {
                merged.append(existing[marker])
                marker += 1
            }
            if merged.last?.frame != start { merged.append(.init(frame: start, name: "")) }
        }
        if page.count == count { page.forEach(add) }
        else { try query.scan(clip, within: query.range, visit: add) }
        try Task.checkCancellation()
        merged.append(contentsOf: existing.dropFirst(marker))
        return merged
    }
}
