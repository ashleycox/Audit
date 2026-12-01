import Foundation

extension RecordingQualityReport {
    /// Correlate measurements with previously recorded evidence for this source, preserving each measured boundary.
    func correlatingSpeech(with rows: [AnalysisFinding]) -> Self {
        let activity = SpeechIntervals(rows.filter { $0.kind == .speech || $0.kind == .word }.map(\.range))
        let captions = SpeechIntervals(rows.filter { $0.kind == .transcript }.map(\.range))
        guard !activity.ranges.isEmpty || !captions.ranges.isEmpty else { return self }
        let updated = findings.map { row in
            // | row.kind == .dropout|Speech evidence narrows the interpretation of quiet passages.
            // Leave unrelated quality findings unchanged.
            guard row.kind == .pause || row.kind == .dropout else { return row }
            var result = row
            if activity.overlaps(row.range) {
                result.title = row.kind == .dropout ? "Possible microphone dropout during speech" : "Quiet passage overlapping detected speech"
            } else if captions.overlaps(row.range) {
                result.title = row.kind == .dropout ? "Possible dropout within a caption" : "Quiet passage within a caption"
            } else {
                result.title = row.kind == .dropout ? "Digital gap outside marked speech" : "Quiet passage outside marked speech"
            }
            return result
        }
        return Self(summary: summary, findings: updated, envelope: envelope, sampleRate: sampleRate)
    }
}

private struct SpeechIntervals {
    let ranges: [Range<Int>]

    init(_ input: [Range<Int>]) {
        var merged: [Range<Int>] = []
        for range in input.sorted(by: { $0.lowerBound < $1.lowerBound }) where !range.isEmpty {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges = merged
    }

    func overlaps(_ target: Range<Int>) -> Bool {
        var lower = 0, upper = ranges.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if ranges[middle].upperBound <= target.lowerBound { lower = middle + 1 } else { upper = middle }
        }
        return lower < ranges.count && ranges[lower].lowerBound < target.upperBound
    }
}
