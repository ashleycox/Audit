import Foundation

/// One gesture owns its sampling clock. Use event timestamps rather than
/// a timer so a one-frame reversal at high zoom still changes direction.
struct ScrubGesture {
    enum Mode: String, CaseIterable {
        case standard = "Standard"
        case silent = "Silent"
        case snippets = "Snippets"
        case continuous = "Continuous varispeed"
    }

    struct Plan {
        let start, finish: Int
        let speed: Double
        let gain: Float
        let continuous: Bool
    }

    let mode: Mode
    let seconds, limit: Double
    let gain: Float
    private var last: (frame: Int, time: Double)?
    private var direction = 0

    init(_ defaults: UserDefaults, temporary: Bool = false) {
        let saved = Mode(rawValue: defaults.string(forKey: "scrub.mode") ?? "") ?? .standard
        mode = temporary ? (saved == .silent || saved == .standard ? .snippets : .silent) : saved
        func finite(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, value))
        }
        seconds = finite("scrub.duration", 0.105, 0.01...2)
        limit = finite("scrub.limit", 4, 0.25...4)
        gain = Float(pow(10, finite("scrub.gain", 0, -60...0) / 20))
    }

    mutating func plan(at frame: Int, time: TimeInterval, rate: Double, duration: Int) -> Plan? {
        guard mode != .silent, rate.isFinite, rate > 0, time.isFinite, duration > 0, (0...duration).contains(frame) else { return nil }
        let previous = last
        let delta = frame - (previous?.frame ?? frame)
        let elapsed = time - (previous?.time ?? time)
        let sign = delta < 0 ? -1 : delta > 0 ? 1 : direction
        let minimum = mode == .continuous ? 0.016 : min(0.12, seconds)
        guard previous == nil || sign != direction || elapsed >= minimum else { return nil }
        last = (frame, time)
        direction = sign
        if mode == .continuous {
            guard delta != 0, elapsed > 0 else { return nil }
            let velocity = max(0.25, min(limit, Double(abs(delta)) / (elapsed * rate)))
            let start = delta < 0 ? max(1, frame) : min(duration - 1, frame)
            return Plan(start: start, finish: delta < 0 ? 0 : duration, speed: velocity * Double(sign), gain: gain, continuous: true)
        }
        let count = max(1, Int((rate * seconds).rounded()))
        let before = mode == .standard ? max(1, Int(rate * 0.07)) / 2 : count / 2
        let after = mode == .standard ? max(1, Int(rate * 0.07)) : count - before
        let lower = min(duration - 1, frame - min(frame, before))
        let upper = frame + min(duration - frame, after)
        return Plan(start: lower, finish: upper, speed: 1, gain: gain, continuous: false)
    }
}
