import Foundation

enum CueNavigation {
    case interval(forward: Bool)
    case bracket(start: Bool, forward: Bool)

    init?(_ command: EditorCommand) {
        switch command {
        case .previousCueRange: self = .interval(forward: false)
        case .nextCueRange: self = .interval(forward: true)
        case .startToPreviousCue: self = .bracket(start: true, forward: false)
        case .startToNextCue: self = .bracket(start: true, forward: true)
        case .finishToPreviousCue: self = .bracket(start: false, forward: false)
        case .finishToNextCue: self = .bracket(start: false, forward: true)
        default: return nil
        }
    }

    /// The endpoints bound intervals. Moving an individual bracket requires an actual cue.
    func selection(from range: Range<Int>, duration: Int, sortedCues: [Int]) -> Range<Int>? {
        // Markers divide a nonempty sound into passages. The file start and end act as fallback
        // boundaries when a neighboring marker is absent.
        guard duration > 0 else { return nil }
        switch self {
        case .interval(true):
            let lower = range.upperBound == 0 ? 0 : sortedCues.first { $0 >= range.upperBound }
            guard let lower, lower < duration else { return nil }
            return lower..<(sortedCues.first { $0 > lower } ?? duration)
        case .interval(false):
            let upper = range.lowerBound == duration ? duration : sortedCues.last { $0 <= range.lowerBound }
            guard let upper, upper > 0 else { return nil }
            return (sortedCues.last { $0 < upper } ?? 0)..<upper
        case let .bracket(start, forward):
            let edge = start ? range.lowerBound : range.upperBound
            let cue = forward ? sortedCues.first { $0 > edge } : sortedCues.last { $0 < edge }
            guard let cue else { return nil }
            return start ? cue..<(cue > range.upperBound ? duration : range.upperBound)
                         : (cue < range.lowerBound ? 0 : range.lowerBound)..<cue
        }
    }
}
