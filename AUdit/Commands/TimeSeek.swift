import Foundation

struct TimeSeek: Sendable {
    let seconds: Double
    let durationTitle: String
    let backward: EditorCommand
    let forward: EditorCommand

    static let oneSecond = Self(seconds: 1, durationTitle: "1 Second", backward: .seekBackwardOneSecond, forward: .seekForwardOneSecond)

    static let intervals = [
        Self(seconds: 0.1, durationTitle: "0.1 Seconds", backward: .seekBackwardTenthSecond, forward: .seekForwardTenthSecond),
        oneSecond,
        Self(seconds: 10, durationTitle: "10 Seconds", backward: .seekBackwardTenSeconds, forward: .seekForwardTenSeconds),
        Self(seconds: 60, durationTitle: "1 Minute", backward: .seekBackwardOneMinute, forward: .seekForwardOneMinute),
        Self(seconds: 600, durationTitle: "10 Minutes", backward: .seekBackwardTenMinutes, forward: .seekForwardTenMinutes),
        Self(seconds: 3600, durationTitle: "1 Hour", backward: .seekBackwardOneHour, forward: .seekForwardOneHour)
    ]

    func destination(from position: Int, end: Int, rate: Double, forward: Bool) -> Int {
        let available = forward ? end - position : position
        // Clamp to available frames before converting to Int. A short interval still moves
        // at least one frame while space remains.
        let requested = (seconds * rate).rounded()
        let step = requested >= Double(available) ? available : max(1, Int(requested))
        return forward ? position + step : position - step
    }
}

extension EditorCommand {
    var timeSeek: TimeSeek? { TimeSeek.intervals.first { $0.backward == self || $0.forward == self } }
}
