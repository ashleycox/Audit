import Foundation

/// A sequence of source intervals sharing the original PCM. Its clock advances continuously across joins.
struct PlaybackSequence: Sendable {
    let ranges: [Range<Int>]
    private let ends: [Int]
    private let starts: [Int]
    private let repeatStart: Int?
    private var startOffset = 0
    var streamLength: Int { (repeatStart == nil ? length : Int.max) - startOffset }
    var length: Int { ends.last ?? 0 }

    init(_ source: [Range<Int>], repeatBeginningAt repeatStart: Int? = nil,
         pauseFrames: Int = 0, pauseAfter: Set<Int> = []) throws {
        guard pauseFrames >= 0 else { throw AudioEditError.invalidRange }
        ranges = source.filter { !$0.isEmpty }
        var offsets: [Int] = [], beginnings: [Int] = []
        var total = 0
        for (index, range) in source.enumerated() where !range.isEmpty {
            guard range.lowerBound >= 0, range.count <= Int.max - total else { throw AudioEditError.invalidRange }
            beginnings.append(total)
            total += range.count
            // Silence is virtual. Its clock stays at the exclusive finish
            // of this pass until playback reaches the next source sample.
            if pauseAfter.contains(index) {
                guard pauseFrames <= Int.max - total else { throw AudioEditError.invalidRange }
                total += pauseFrames
            }
            offsets.append(total)
        }
        starts = beginnings
        if let repeatStart, !(0..<total).contains(repeatStart) { throw AudioEditError.invalidRange }
        self.repeatStart = repeatStart
        ends = offsets
    }

    private func sourceOffset(after elapsed: Int) -> Int {
        let offset = startOffset + min(max(0, elapsed), Int.max - startOffset)
        // Repeat only the suffix that starts at the loop point. Any lead-in spans appear once on
        // the virtual playback timeline.
        if let repeatStart, offset >= length { return repeatStart + (offset - repeatStart) % (length - repeatStart) }
        return offset
    }

    /// Restart at the requested source frame in the current pass, retaining the other passes and loop point.
    func seeking(to frame: Int, after elapsed: Int) -> Self? {
        let offset = sourceOffset(after: elapsed)
        let current = segmentIndex(at: offset)
        if ranges.indices.contains(current), frame == ranges[current].upperBound,
           offset >= starts[current] + ranges[current].count {
            var resumed = self
            resumed.startOffset = offset
            return resumed
        }
        let indices = ranges.indices.filter { ranges[$0].contains(frame) }
        guard let index = indices.min(by: { abs($0 - current) < abs($1 - current) }) else { return nil }
        var resumed = self
        resumed.startOffset = starts[index] + (frame - ranges[index].lowerBound)
        return resumed
    }

    func segment(at elapsed: Int) -> Range<Int> { chunk(at: elapsed).audio }

    func chunk(at elapsed: Int) -> (audio: Range<Int>, silence: Int) {
        let offset = sourceOffset(after: elapsed)
        guard elapsed >= 0, offset < length else {
            let end = ranges.last?.upperBound ?? 0
            return (end..<end, 0)
        }
        let index = segmentIndex(at: offset)
        let range = ranges[index]
        let relative = offset - starts[index]
        if relative >= range.count {
            return (range.upperBound..<range.upperBound, ends[index] - offset)
        }
        return ((range.lowerBound + relative)..<range.upperBound, 0)
    }

    /// Lead-in, joins inside each pass and a final tail remain contiguous.
    /// A finite sequence has no pause after its final pass.
    static func repeating(_ pass: [Range<Int>], count: Int, pauseFrames: Int,
                          intro: Range<Int> = 0..<0, tail: Range<Int> = 0..<0) throws -> Self {
        guard (0...999).contains(count) else { throw AudioEditError.invalidRange }
        let body = pass.filter { !$0.isEmpty }
        guard !body.isEmpty else { return try Self([intro, tail]) }
        var ranges = [intro]
        var pauses: Set<Int> = []
        for index in 0..<max(1, count) {
            ranges += body
            if count == 0 || index + 1 < count { pauses.insert(ranges.count - 1) }
        }
        if count > 0 { ranges.append(tail) }
        return try Self(ranges, repeatBeginningAt: count == 0 ? intro.count : nil,
                        pauseFrames: pauseFrames, pauseAfter: pauses)
    }

    private func segmentIndex(at offset: Int) -> Int {
        var low = 0, high = ends.count
        while low < high {
            let middle = (low + high) / 2
            if ends[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

/// The exclusive stop position depends on the direction of the audition.
struct PlaybackSpan {
    let start: Int
    let finish: Int

    func canResume(at frame: Int) -> Bool {
        start <= finish ? start <= frame && frame < finish : finish < frame && frame <= start
    }

    static func playheadAudition(_ command: EditorCommand, at frame: Int, end: Int, rate: Double) -> Range<Int> {
        let interval = TimeSeek.oneSecond
        let start = command == .playAfterPlayhead ? frame : interval.destination(from: frame, end: end, rate: rate, forward: false)
        let finish = command == .playBeforePlayhead ? frame : interval.destination(from: frame, end: end, rate: rate, forward: true)
        return start..<finish
    }
}

enum TransportPreferences {
    static func cutPreviewFrames(rate: Double, defaults: UserDefaults) -> (before: Int, after: Int) {
        func frames(_ key: String) -> Int {
            max(1, Int(rate * seconds(key, fallback: 3, defaults: defaults)))
        }
        if defaults.object(forKey: "cutPreviewLinked") as? Bool ?? true {
            let count = frames("markerPreviewSeconds")
            return (count, count)
        }
        return (frames("cutPreviewBefore"), frames("cutPreviewAfter"))
    }

    static func seconds(_ key: String, fallback: Double, defaults: UserDefaults = .standard) -> Double {
        let value = defaults.object(forKey: key) as? Double ?? fallback
        return value.isFinite ? min(3600, max(0.001, value)) : fallback
    }

    static func repetitions(_ command: EditorCommand, defaults: UserDefaults = .standard) -> Int {
        min(999, max(0, defaults.object(forKey: command.rawValue + "Repeats") as? Int ?? 1))
    }
}
