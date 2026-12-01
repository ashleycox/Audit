import Foundation

enum NavigationUnit: String, CaseIterable {
    case percent, seconds, milliseconds, frames, interval

    var title: String {
        switch self {
        case .percent: "Percent of view"
        case .seconds: "Seconds"
        case .milliseconds: "Milliseconds"
        case .frames: "Sample frames"
        case .interval: "Time interval"
        }
    }

    var limits: ClosedRange<Double> {
        switch self {
        case .percent: 0.001...100
        case .seconds: 0.001...3_600
        case .milliseconds: 0.001...3_600_000
        case .frames: 1...1_000_000_000
        case .interval: 100...60_000_000
        }
    }
}

enum NudgeInterval: Int, CaseIterable {
    case tenThousandthSecond = 100
    case hundredthSecond = 10_000
    case tenthSecond = 100_000
    case second = 1_000_000
    case tenSeconds = 10_000_000
    case minute = 60_000_000

    static let initial = Self.hundredthSecond
    var seconds: Double { Double(rawValue) / 1_000_000 }

    var title: String {
        switch self {
        case .second: "1 second"
        case .minute: "1 minute"
        default: seconds.formatted(.number.precision(.fractionLength(0...4))) + " seconds"
        }
    }
}

enum NavigationDistance: String {
    case seek, skip, fineEdge, coarseEdge
    var initialUnit: NavigationUnit {
        switch self {
        case .fineEdge: .interval
        case .skip: .seconds
        case .seek, .coarseEdge: .percent
        }
    }
    var units: [NavigationUnit] {
        self == .fineEdge ? [.interval, .percent, .seconds, .milliseconds, .frames] : [.percent, .seconds, .milliseconds, .frames]
    }
    var unitKey: String { "navigation." + rawValue + ".unit" }
    func key(_ unit: NavigationUnit) -> String {
        // Preserve the original preference key for the seconds-based skip distance so existing
        // values still load.
        if self == .skip && unit == .seconds { return "skipSeconds" }
        return "navigation." + rawValue + "." + unit.rawValue
    }

    func initial(_ unit: NavigationUnit) -> Double {
        switch unit {
        case .frames: self == .skip || self == .coarseEdge ? 100 : 1
        case .milliseconds: initial(.seconds) * 1_000
        case .seconds: self == .skip ? 5 : self == .coarseEdge ? 1 : 0.01
        case .percent: self == .fineEdge ? 1 : self == .skip ? 100 : 10
        case .interval: Double(NudgeInterval.initial.rawValue)
        }
    }

    func configuredUnit(_ stored: String?, hasSavedPercent: Bool) -> NavigationUnit {
        if let unit = stored.flatMap(NavigationUnit.init), units.contains(unit) { return unit }
        // Percent was the implicit unit when earlier versions saved just the fine amount.
        return self == .fineEdge && hasSavedPercent ? .percent : initialUnit
    }

    func configuredUnit(in defaults: UserDefaults) -> NavigationUnit {
        configuredUnit(defaults.string(forKey: unitKey), hasSavedPercent: defaults.object(forKey: key(.percent)) != nil)
    }

    func frames(visible: Int, rate: Double, defaults: UserDefaults) -> Int {
        let unit = configuredUnit(in: defaults)
        let saved = defaults.object(forKey: key(unit)) as? Double ?? initial(unit)
        let value = saved.isFinite ? min(unit.limits.upperBound, max(unit.limits.lowerBound, saved)) : initial(unit)
        let frames: Double
        switch unit {
        case .percent: frames = Double(visible) * (value / 100)
        case .seconds: frames = rate * value
        case .milliseconds: frames = rate * value / 1_000
        case .frames: frames = value
        case .interval:
            let interval = saved.isFinite ? NudgeInterval(rawValue: Int(exactly: saved) ?? 0) : nil
            frames = (rate * (interval ?? .initial).seconds).rounded()
        }
        // Saturate an oversized time-to-frames conversion before converting the floating-point
        // result to an integer.
        guard frames.isFinite, frames < Double(Int.max) else { return Int.max }
        return max(1, Int(frames))
    }
}

extension EditorCommand {
    var edgeDistance: NavigationDistance? {
        switch self {
        case .nudgeStartEarlier, .nudgeStartLater, .nudgeFinishEarlier, .nudgeFinishLater: .fineEdge
        case .coarseStartEarlier, .coarseStartLater, .coarseFinishEarlier, .coarseFinishLater: .coarseEdge
        default: nil
        }
    }

    static let fineNudges: [Self] = [.nudgeStartEarlier, .nudgeStartLater, .nudgeFinishEarlier, .nudgeFinishLater]
    static let snapBrackets: [Self] = [.snapStartToZeroCrossing, .snapFinishToZeroCrossing, .snapBothBracketsToZeroCrossings]

    func nudged(_ range: Range<Int>, by distance: Int, limit: Int) -> Range<Int> {
        switch self {
        case .nudgeStartEarlier, .coarseStartEarlier: (range.lowerBound - min(range.lowerBound, distance))..<range.upperBound
        case .nudgeStartLater, .coarseStartLater: (range.lowerBound + min(range.count, distance))..<range.upperBound
        case .nudgeFinishEarlier, .coarseFinishEarlier: range.lowerBound..<(range.upperBound - min(range.count, distance))
        case .nudgeFinishLater, .coarseFinishLater: range.lowerBound..<(range.upperBound + min(limit - range.upperBound, distance))
        default: range
        }
    }
}

struct SelectionNudge {
    let selection: Range<Int>
    let start: Bool
    let boundary: Int
    let audition: Range<Int>

    init?(command: EditorCommand, selection: Range<Int>, distance: Int, duration: Int, rate: Double) {
        let updated = command.nudged(selection, by: distance, limit: duration)
        guard updated != selection else { return nil }
        let start = updated.lowerBound != selection.lowerBound
        let boundary = start ? updated.lowerBound : updated.upperBound
        let previous = start ? selection.lowerBound : selection.upperBound
        // Brief nudges get enough context to be heard. Long moves audition the end of the movement.
        let minimum = max(1, Int((rate * 0.1).rounded()))
        let maximum = max(minimum, Int(rate.rounded()))
        let length = min(duration, max(minimum, min(maximum, abs(boundary - previous))))
        let earliest = boundary < previous ? boundary : boundary - length
        let lower = max(0, min(earliest, duration - length))
        self.selection = updated
        self.start = start
        self.boundary = boundary
        audition = lower..<(lower + length)
    }
}
