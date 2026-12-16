import Foundation

/// SMPTE labels count *video* frames. Fractional rates use the exact /1001
/// ratio. Drop-frame skips labels, never samples or actual picture frames.
struct ProgrammeTimecode: Codable, Equatable, Sendable {
    enum Rate: String, CaseIterable, Codable, Sendable {
        case film = "24", filmPull = "23.976", pal = "25"
        case ntsc = "29.97", ntscDrop = "29.97 DF", thirty = "30"
        case fifty = "50", sixtyPull = "59.94", sixtyDrop = "59.94 DF", sixty = "60"

        var count: Int {
            switch self {
            case .film, .filmPull: 24
            case .pal: 25
            case .ntsc, .ntscDrop, .thirty: 30
            case .fifty: 50
            case .sixtyPull, .sixtyDrop, .sixty: 60
            }
        }
        var dropped: Int {
            switch self { case .ntscDrop: 2; case .sixtyDrop: 4; default: 0 }
        }
        var numerator: Int { denominator == 1001 ? count * 1000 : count }
        var denominator: Int {
            switch self {
            case .filmPull, .ntsc, .ntscDrop, .sixtyPull, .sixtyDrop: 1001
            default: 1
            }
        }
        var day: Int { (count * 600 - 9 * dropped) * 144 }

        func string(_ index: Int) -> String {
            let frame = ((index % day) + day) % day
            let block = count * 600 - 9 * dropped
            let perMinute = count * 60 - dropped
            let partial = max(0, frame % block - dropped) / perMinute
            let label = frame + dropped * (9 * (frame / block) + partial)
            let seconds = label / count
            return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                + (dropped == 0 ? ":" : ";") + String(format: "%02d", label % count)
        }

        func parse(_ text: String) throws -> Int {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = value.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == ";" })
            let error = ToolFailure.problem("Use " + string(0) + " at " + rawValue + " frames per second. Check for skipped drop-frame labels.")
            guard digits.count == 4, digits.allSatisfy({ $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let h = Int(digits[0]), let m = Int(digits[1]), let s = Int(digits[2]), let f = Int(digits[3]),
                  h < 24, m < 60, s < 60, f < count else { throw error }
            let minutes = 60 * h + m
            let frame = (minutes * 60 + s) * count + f - dropped * (minutes - minutes / 10)
            guard value == string(frame) else { throw error }
            return frame
        }

        /// Use integer division on ordinary PCM rates. At 29.97 DF, a
        /// repeated decimal approximation can choose a neighbouring sample.
        func index(sample: Int, rate: Double) throws -> Int {
            guard sample >= 0, (1...768000).contains(rate) else { throw AudioEditError.invalidRange }
            if let clock = Int(exactly: rate) {
                let product = sample.multipliedFullWidth(by: numerator)
                let divisor = clock * denominator
                guard product.high < divisor / 2 else { throw AudioEditError.invalidRange }
                return divisor.dividingFullWidth(product).quotient
            }
            guard let result = Int(exactly: (Double(sample) * Double(numerator) / (rate * Double(denominator))).rounded(.down)) else {
                throw AudioEditError.invalidRange
            }
            return result
        }

        func firstSample(_ index: Int, rate: Double) throws -> Int {
            guard index >= 0, (1...768000).contains(rate) else { throw AudioEditError.invalidRange }
            if let clock = Int(exactly: rate) {
                let product = index.multipliedFullWidth(by: clock * denominator)
                guard product.high < numerator / 2 else { throw AudioEditError.invalidRange }
                let division = numerator.dividingFullWidth(product)
                guard division.quotient < Int.max else { throw AudioEditError.invalidRange }
                return division.quotient + (division.remainder == 0 ? 0 : 1)
            }
            guard let result = Int(exactly: (Double(index) * rate * Double(denominator) / Double(numerator)).rounded(.up)) else {
                throw AudioEditError.invalidRange
            }
            return result
        }
    }

    var rate = Rate.pal
    var origin = 0
    var videoOrigin = 0

    func string(sample: Int, clock: Double) throws -> String {
        let relative = try rate.index(sample: sample, rate: clock) % rate.day
        return rate.string(relative + origin % rate.day)
    }

    func sample(_ text: String, clock: Double) throws -> Int {
        let offset = try rate.parse(text) - origin % rate.day
        return try rate.firstSample((offset + rate.day) % rate.day, rate: clock)
    }

    func movieTime(sample: Int, clock: Double) -> Double {
        let delta = (origin % rate.day) - (videoOrigin % rate.day)
        return Double(sample) / clock + Double(delta) * Double(rate.denominator) / Double(rate.numerator)
    }
}
