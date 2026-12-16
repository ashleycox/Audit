import Foundation

/// These limits describe a deliverable, independently of the Mac's caption
/// font and colour preferences. Validation never rewrites text or timestamps.
struct CaptionDelivery: Sendable, Equatable {
    enum Clock: String, Sendable, CaseIterable {
        case milliseconds = "Milliseconds", film = "23.976 fps", cinema = "24 fps", pal = "25 fps"
        case ntsc = "29.97 fps", thirty = "30 fps", fifty = "50 fps", hd = "59.94 fps", sixty = "60 fps"

        var frequency: Double? {
            switch self {
            case .milliseconds: nil
            case .film: 24_000 / 1_001
            case .cinema: 24
            case .pal: 25
            case .ntsc: 30_000 / 1_001
            case .thirty: 30
            case .fifty: 50
            case .hd: 60_000 / 1_001
            case .sixty: 60
            }
        }
    }

    enum Rule: String, Sendable, CaseIterable {
        case lines = "Too many lines", length = "Long line", speed = "Reading speed"
        case brief = "Too short", long = "Too long", overlap = "Overlap", gap = "Short gap"
        case grid = "Off frame boundary", bounds = "Invalid timing", empty = "Missing text"
    }

    struct Issue: Identifiable, Sendable {
        let row: UUID
        let frame: Int
        let rule: Rule
        let detail: String
        var id: String { row.uuidString + rule.rawValue }
    }

    var lines = 2
    var characters = 42
    var speed = 20.0
    var minimum = 1.0
    var maximum = 7.0
    var gap = 0.08
    var clock = Clock.milliseconds
    var speakers = true
    var format = CaptionFile.Format.srt

    init() {}

    init(defaults: UserDefaults) {
        self.init()
        func number(_ key: String, _ fallback: Double, _ limits: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: "caption." + key) as? NSNumber,
                  limits.contains(value.doubleValue) else { return fallback }
            return value.doubleValue
        }
        lines = Int(number("lines", 2, 1...12))
        characters = Int(number("characters", 42, 1...240))
        speed = number("speed", 20, 1...100)
        minimum = number("minimum", 1, 0...60)
        maximum = max(minimum, number("maximum", 7, 0.1...600))
        gap = number("gap", 0.08, 0...10)
        clock = Clock(rawValue: defaults.string(forKey: "caption.clock") ?? "") ?? .milliseconds
        speakers = defaults.object(forKey: "caption.speakers") as? Bool ?? true
        format = CaptionFile.Format(rawValue: defaults.string(forKey: "caption.format") ?? "") ?? .srt
    }

    /// Use the same material as the exporter, including bilingual lines and
    /// speaker prefixes. Compare neighbours on the exported timeline. Where
    /// several speakers overlap, the latest ending caption controls the gap.
    @concurrent func check(_ rows: [AudioLandmark], rate: Double, language: CaptionFile.Language,
                           ends: [UUID: Int] = [:]) async throws -> [Issue] {
        guard rate.isFinite, rate > 0 else { throw AudioEditError.invalidFormat }
        var issues: [Issue] = []
        var previousEnd: Int?
        for row in rows.filter(\.isTimedCaption).sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            try Task.checkCancellation()
            let start = row.range.lowerBound, end = row.range.upperBound
            func flag(_ rule: Rule, _ detail: String) {
                issues.append(.init(row: row.id, frame: max(0, start), rule: rule, detail: detail))
            }
            guard start >= 0, end > start, end <= (ends[row.id] ?? Int.max) else {
                flag(.bounds, "Keep the start and finish inside the recording.")
                continue
            }
            let duration = Double(end - start) / rate
            if duration < minimum { flag(.brief, "\(duration.captionNumber) s · minimum \(minimum.captionNumber) s") }
            if duration > maximum { flag(.long, "\(duration.captionNumber) s · maximum \(maximum.captionNumber) s") }
            let msStart = (Double(start) * 1000 / rate).rounded(), msEnd = (Double(end) * 1000 / rate).rounded()
            if msStart == msEnd { flag(.bounds, "Both boundaries round to the same millisecond.") }
            if let previousEnd {
                let distance = Double(start - previousEnd) / rate
                if distance < 0 { flag(.overlap, "\((-distance).captionNumber) s with an earlier caption") }
                else if distance < gap { flag(.gap, "\(distance.captionNumber) s · minimum \(gap.captionNumber) s") }
            }
            previousEnd = max(previousEnd ?? 0, end)
            if let frequency = clock.frequency, [start, end].contains(where: { frame in
                let nearest = (Double(frame) / rate * frequency).rounded() * rate / frequency
                return abs(nearest - Double(frame)) > 0.500_001
            }) { flag(.grid, "Start or finish falls between frames at \(clock.rawValue).") }
            guard let content = try? CaptionFile.render(row, language: language, speakers: speakers), !content.isEmpty else {
                flag(.empty, "Check the wording and export language.")
                continue
            }
            let lengths = content.split(separator: "\n").map(\.count)
            if lengths.count > lines { flag(.lines, "\(lengths.count) lines · maximum \(lines)") }
            if let widest = lengths.max(), widest > characters { flag(.length, "\(widest) characters · maximum \(characters)") }
            let cps = Double(lengths.reduce(0, +)) / duration
            if cps > speed { flag(.speed, "\(cps.captionNumber) characters/s · maximum \(speed.captionNumber)") }
        }
        return issues
    }
}

private extension Double {
    var captionNumber: String { formatted(.number.precision(.fractionLength(0...3))) }
}
