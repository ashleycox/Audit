import Foundation

/// Resolve durations only in the source's clock. A copied setting in
/// seconds must describe the same passage at any project sample rate.
struct AuditionContext {
    enum Tool: String, CaseIterable {
        case ends = "Selection Ends"
        case sample = "Sample Editor"
        case timing = "Timing comparisons"
        case takes = "Take joins"
        case finding = "Analysis findings"
        case comparison = "Compare Edit"
        case marker = "Marker auditions"
        case clipboard = "Crossfade Clipboard"

        var standard: Double {
            switch self {
            case .ends, .sample, .timing: 0.25
            case .takes: 0.35
            case .finding: 0.3
            case .clipboard: 2
            case .comparison, .marker: 3
            }
        }
        func key(_ name: String) -> String { "audition." + rawValue + "." + name }
    }
    enum Source: String, CaseIterable {
        case standard = "Tool setting"
        case bracket = "Bracket preview"
        case cut = "Cut preview"
        case custom = "Separate times"
    }
    struct Span {
        let range: Range<Int>
        let shortened: Bool
        var message: String? { shortened ? "Preview shortened to the available audio." : nil }
    }

    let source: Source
    let leadIn, leadOut, pause: Double
    let loop: Bool

    init(_ tool: Tool, _ defaults: UserDefaults) {
        func seconds(_ key: String, _ fallback: Double, limit: Double = 3600) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return min(limit, max(0, value))
        }
        source = Source(rawValue: defaults.string(forKey: tool.key("source")) ?? "") ?? .standard
        loop = defaults.bool(forKey: tool.key("loop"))
        pause = seconds(tool.key("pause"), 0, limit: 60)
        let bracket = TransportPreferences.seconds("markerPreviewSeconds", fallback: 3, defaults: defaults)
        let linked = defaults.object(forKey: "cutPreviewLinked") as? Bool ?? true
        let cutIn = linked ? bracket : TransportPreferences.seconds("cutPreviewBefore", fallback: 3, defaults: defaults)
        let cutOut = linked ? bracket : TransportPreferences.seconds("cutPreviewAfter", fallback: 3, defaults: defaults)
        switch source {
        case .bracket: leadIn = bracket; leadOut = bracket
        case .cut: leadIn = cutIn; leadOut = cutOut
        case .custom:
            leadIn = seconds(tool.key("in"), tool.standard)
            leadOut = seconds(tool.key("out"), tool.standard)
        case .standard:
            switch tool {
            case .sample: leadIn = seconds("sample.context", tool.standard); leadOut = leadIn
            case .finding:
                leadIn = seconds("analysis.leadIn", tool.standard, limit: 10)
                leadOut = seconds("analysis.leadOut", tool.standard, limit: 10)
            case .comparison: leadIn = cutIn; leadOut = cutOut
            case .marker: leadIn = bracket; leadOut = bracket
            default: leadIn = tool.standard; leadOut = tool.standard
            }
        }
    }

    func frames(rate: Double, override: Double? = nil) -> (before: Int, after: Int) {
        func count(_ duration: Double) -> Int { max(0, Int(exactly: (duration * rate).rounded()) ?? 0) }
        return (count(override ?? leadIn), count(override ?? leadOut))
    }

    func span(around target: Range<Int>, in bounds: Range<Int>, rate: Double, override: Double? = nil) -> Span {
        let focus = target.clamped(to: bounds)
        let context = frames(rate: rate, override: override)
        let before = min(context.before, focus.lowerBound - bounds.lowerBound)
        let after = min(context.after, bounds.upperBound - focus.upperBound)
        return Span(range: (focus.lowerBound - before)..<(focus.upperBound + after),
                    shortened: before < context.before || after < context.after)
    }

    func sequence(for range: Range<Int>, rate: Double, looping: Bool? = nil) throws -> PlaybackSequence? {
        guard looping ?? loop, !range.isEmpty else { return nil }
        return try .repeating([range], count: 0, pauseFrames: Int((pause * rate).rounded()))
    }
}
