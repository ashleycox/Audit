import Foundation

/// A clock is a presentation of an exact sample boundary. Multiple audio
/// samples can share one video label and a long recording can pass midnight.
/// Preserve the original frame until a person actually edits the text.
struct FramePosition {
    enum Unit: String, CaseIterable {
        case frames = "Sample frames", seconds = "Seconds", time = "Time", picture = "Timecode"
    }

    let origin: Int
    private(set) var unit: Unit
    private(set) var exact: Int?
    private(set) var text: String
    let rate: Double
    let clock: ProgrammeTimecode?

    init(_ frame: Int, rate: Double, clock: ProgrammeTimecode? = nil, unit: Unit = .frames) {
        origin = frame
        self.rate = rate
        self.clock = clock
        self.unit = unit
        exact = frame
        text = ""
        text = display(frame, in: unit)
    }

    func display(_ frame: Int, in unit: Unit) -> String {
        guard frame >= 0, rate.isFinite, rate > 0 else { return "" }
        switch unit {
        case .frames: return String(frame)
        case .picture: return (try? clock?.string(sample: frame, clock: rate)) ?? ""
        case .seconds:
            return (Double(frame) / rate).formatted(.number.grouping(.never).precision(.fractionLength(0...9)))
        case .time:
            guard let whole = Int(exactly: (Double(frame) / rate).rounded(.down)) else { return "" }
            let seconds = Double(frame) / rate - Double(whole / 60) * 60
            let value = seconds.formatted(.number.grouping(.never).precision(.fractionLength(3...9)))
            return String(whole / 3600) + String(format: ":%02d:", whole / 60 % 60) + (seconds < 10 ? "0" : "") + value
        }
    }

    mutating func edit(_ draft: String) {
        guard draft != text else { return }
        text = draft
        exact = parse(draft)
    }

    /// A partial number is never reinterpreted in a new unit.
    mutating func convert(to requested: Unit) {
        guard let exact, unit != requested else { return }
        let value = display(exact, in: requested)
        guard !value.isEmpty else { return }
        unit = requested
        text = value
    }

    /// A leading sign offsets the original value of this field, independent
    /// of previous keystrokes or the other selection edge. A colon explicitly
    /// selects a clock format even when the surrounding field shows frames.
    func parse(_ input: String) -> Int? {
        guard rate.isFinite, rate > 0 else { return nil }
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let sign = text.first
        let relative = sign == "+" || sign == "-" || sign == "−"
        if relative { text.removeFirst() }
        guard !text.isEmpty, !text.hasPrefix("-"), !text.hasPrefix("+") else { return nil }
        // Unit suffixes also work in compact frame fields such as clip
        // trims and caption bounds, without adding another picker per row.
        var inputUnit = unit
        if text.hasSuffix("s") || text.hasSuffix("f") {
            inputUnit = text.removeLast() == "s" ? .seconds : .frames
            text = text.trimmingCharacters(in: .whitespaces)
        }
        let components = text.split(omittingEmptySubsequences: false) { $0 == ":" || $0 == ";" }
        let amount: Int?
        if components.count == 4 {
            guard var clock else { return nil }
            if relative { clock.origin = 0 }
            amount = try? clock.sample(text, clock: rate)
        } else if components.count > 1 || inputUnit == .time {
            guard (2...3).contains(components.count), !text.contains(";"),
                  let minutes = Int(components[components.count - 2]), minutes >= 0,
                  let seconds = Self.number(String(components.last ?? "")), seconds < 60 else { return nil }
            var total = Double(minutes) * 60 + seconds
            if components.count == 3 {
                guard let hours = Int(components[0]), hours >= 0, minutes < 60 else { return nil }
                total += Double(hours) * 3600
            }
            amount = Int(exactly: (total * rate).rounded())
        } else if inputUnit == .frames {
            amount = Int(text)
        } else if inputUnit == .seconds {
            amount = Self.number(text).flatMap { Int(exactly: ($0 * rate).rounded()) }
        } else { return nil }
        guard let amount, amount >= 0 else { return nil }
        guard relative else { return amount }
        let result = sign == "+" ? origin.addingReportingOverflow(amount) : origin.subtractingReportingOverflow(amount)
        return result.overflow || result.partialValue < 0 ? nil : result.partialValue
    }

    private static func number(_ text: String) -> Double? {
        // A format parser can accept a prefix. Reject incomplete or mixed
        // entries rather than moving a boundary to the wrong second.
        let separator = Locale.current.decimalSeparator ?? "."
        guard !text.isEmpty, text.allSatisfy({ $0.isWholeNumber || String($0) == separator }),
              text.components(separatedBy: separator).count <= 2,
              let number = try? Double(text, format: .number.grouping(.never), lenient: false),
              number.isFinite, number >= 0 else { return nil }
        return number
    }
}
