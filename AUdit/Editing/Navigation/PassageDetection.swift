import Foundation

/// Each tool retains a separate set of inputs. Existing search and pause
/// preferences continue to work, even in projects made before these controls.
enum DetectionTool: String, CaseIterable, Sendable {
    case find, markers, pauses, split

    var title: String {
        switch self {
        case .find: "Find Audio"
        case .markers: "Automatic markers"
        case .pauses: "Analysis pauses"
        case .split: "Batch split"
        }
    }
    var factory: DetectionOptions {
        switch self {
        case .find: .init()
        case .markers: .init(gap: 0.5)
        case .pauses: .init(threshold: -50, minimum: 2, channels: .combined)
        case .split: .init(minimum: 0.05, channels: .all)
        }
    }
    var thresholdRange: ClosedRange<Double> { self == .pauses ? -90 ... -12 : -150...0 }
    var minimumRange: ClosedRange<Double> { self == .pauses ? 0.1...60 : 0...3_600 }

    func key(_ field: String) -> String {
        switch (self, field) {
        case (.find, "threshold"): "searchThresholdDB"
        case (.markers, "gap"): "automaticCueGap"
        case (.pauses, "threshold"): "analysis.quietLevelDB"
        case (.pauses, "minimum"): "analysis.pauseSeconds"
        default: "detection." + rawValue + "." + field
        }
    }

    func options(_ defaults: UserDefaults) -> DetectionOptions {
        var value = factory
        for field in DetectionOptions.numbers {
            guard let number = defaults.object(forKey: key(field.name)) as? Double, number.isFinite else { continue }
            value[keyPath: field.path] = number
        }
        if let choice = defaults.string(forKey: key("channels")), let channels = DetectionOptions.Channels(rawValue: choice) {
            value.channels = channels
        }
        value.channel = max(1, min(32, defaults.integer(forKey: key("channel"))))
        value.constrain(for: self)
        return value
    }

    func store(_ options: DetectionOptions, in defaults: UserDefaults, replacing old: DetectionOptions? = nil) {
        var value = options
        value.constrain(for: self)
        for field in DetectionOptions.numbers where old?[keyPath: field.path] != value[keyPath: field.path] {
            defaults.set(value[keyPath: field.path], forKey: key(field.name))
        }
        if old?.channels != value.channels { defaults.set(value.channels.rawValue, forKey: key("channels")) }
        if old?.channel != value.channel { defaults.set(value.channel, forKey: key("channel")) }
    }
}

struct DetectionOptions: Codable, Equatable, Sendable {
    enum Channels: String, CaseIterable, Codable, Sendable {
        case any = "Any selected channel"
        case all = "All selected channels"
        case combined = "Combined RMS"
        case one = "One channel"
    }

    var threshold = -40.0
    var minimum = 0.0
    var gap = 0.0
    var leading = 0.0
    var trailing = 0.0
    var hysteresis = 0.0
    var channels: Channels = .any
    var channel = 1

    typealias Field = (name: String, label: String, path: WritableKeyPath<Self, Double>)
    static var numbers: [Field] {
        [
            ("threshold", "Threshold (dBFS)", \.threshold),
            ("minimum", "Minimum duration (s)", \.minimum),
            ("gap", "Merge gaps shorter than (s)", \.gap),
            ("leading", "Leading padding (s)", \.leading),
            ("trailing", "Trailing padding (s)", \.trailing),
            ("hysteresis", "Hysteresis (dB)", \.hysteresis)
        ]
    }

    mutating func constrain(for tool: DetectionTool) {
        func bound(_ value: Double, within limits: ClosedRange<Double>) -> Double {
            min(limits.upperBound, max(limits.lowerBound, value))
        }
        threshold = bound(threshold, within: tool.thresholdRange)
        minimum = bound(minimum, within: tool.minimumRange)
        gap = bound(gap, within: 0...3600)
        leading = bound(leading, within: 0...3600)
        trailing = bound(trailing, within: 0...3600)
        hysteresis = bound(hysteresis, within: 0...60)
        channel = max(1, min(32, channel))
    }

    func indices(in selected: [Int]) -> [Int] {
        channels == .one ? selected.filter { $0 == channel - 1 } : selected
    }

    func isValid(for tool: DetectionTool) -> Bool {
        var copy = self
        copy.constrain(for: tool)
        return copy == self
    }
}

/// Streaming detector shared by sample searches, split previews and RMS
/// analysis. Merge brief interruptions before testing the minimum run.
/// Padding belongs to a returned match and never changes the threshold.
struct PassageDetector {
    let settings: DetectionOptions
    let bounds: Range<Int>
    let quiet: Bool
    let minimum, gap, leading, trailing: Int
    let startLevel, endLevel: Double
    private var start: Int?
    private var lastEnd = 0
    private var active = false

    init(_ settings: DetectionOptions, rate: Double, bounds: Range<Int>, quiet: Bool) {
        self.settings = settings
        self.bounds = bounds
        self.quiet = quiet
        minimum = max(1, Int((settings.minimum * rate).rounded(.up)))
        gap = max(1, Int((settings.gap * rate).rounded()))
        leading = Int((settings.leading * rate).rounded())
        trailing = Int((settings.trailing * rate).rounded())
        startLevel = pow(10, settings.threshold / 20)
        endLevel = pow(10, (settings.threshold + (quiet ? settings.hysteresis : -settings.hysteresis)) / 20)
    }

    mutating func consume(_ magnitude: Double, range: Range<Int>) -> Range<Int>? {
        let threshold = active ? endLevel : startLevel
        active = magnitude.isFinite && (quiet ? magnitude <= threshold : magnitude >= threshold)
        if active {
            if start == nil { start = range.lowerBound }
            lastEnd = range.upperBound
        } else if start != nil, range.upperBound - lastEnd >= gap || !magnitude.isFinite {
            return finish()
        }
        return nil
    }

    mutating func finish() -> Range<Int>? {
        defer { start = nil; active = false }
        guard let start, lastEnd - start >= minimum else { return nil }
        return (start..<lastEnd)
    }

    func padded(_ range: Range<Int>) -> Range<Int> {
        max(bounds.lowerBound, range.lowerBound - leading)..<(range.upperBound + min(trailing, bounds.upperBound - range.upperBound))
    }

    /// 'Any' and 'All' describe the requested condition. Thus the quietest
    /// channel is decisive for 'Any silence' or 'All audio'.
    func magnitude<S: Collection>(_ levels: S) -> Double where S.Element == Double {
        guard !levels.isEmpty else { return .nan }
        var result = 0.0
        let lowest = (settings.channels == .any) == quiet
        if lowest && settings.channels != .combined { result = .infinity }
        for sample in levels {
            guard sample.isFinite else { return .nan }
            if settings.channels == .combined { result += sample * sample }
            else { result = lowest ? min(abs(sample), result) : max(abs(sample), result) }
        }
        return settings.channels == .combined ? sqrt(result / Double(levels.count)) : result
    }

    mutating func scan(_ clip: AudioClip, channels: [Int], match: (Range<Int>) -> Void) throws {
        let source = try clip.selectingChannels(channels)
        let step = max(1, 32_768 / source.channelCount)
        for first in stride(from: bounds.lowerBound, to: bounds.upperBound, by: step) {
            try Task.checkCancellation()
            let range = first..<(first + min(step, bounds.upperBound - first))
            let samples = source.interleaved(range)
            for frame in range {
                let first = (frame - range.lowerBound) * source.channelCount
                let level = magnitude(samples[first..<(first + source.channelCount)])
                if let run = consume(level, range: frame..<(frame + 1)) { match(run) }
            }
        }
        if let run = finish() { match(run) }
    }
}

extension SoundSearch {
    @concurrent static func matches(in clip: AudioClip, range: Range<Int>, channels: [Int],
                                    options: DetectionOptions, quiet: Bool) async throws -> [Range<Int>] {
        guard options.isValid(for: .find), range.lowerBound >= 0, range.upperBound <= clip.frameCount else {
            throw AudioEditError.invalidParameter
        }
        let selected = options.indices(in: channels)
        try clip.validateChannels(selected)
        var detector = PassageDetector(options, rate: clip.sampleRate, bounds: range, quiet: quiet)
        var runs: [Range<Int>] = []
        try detector.scan(clip, channels: selected) { runs.append($0) }
        for index in runs.indices {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            runs[index] = detector.padded(runs[index])
        }
        return runs
    }
}
