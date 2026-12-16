import Foundation
import Synchronization

struct RecordingWarningOptions: Sendable {
    static let enabledKey = "recordInputWarnings"
    static let showLiveKey = "showLiveInputWarnings"
    static let thresholdKey = "recordQuietThreshold"
    static let delayKey = "recordQuietDelay"
    static let dropoutKey = "recordDropoutMinimumMS"

    enum Use: String, CaseIterable, Sendable {
        case waveform = "Waveform", dictation = "Dictation", tracks = "Tracks", quick = "Quick Recording"

        func key(_ name: String) -> String {
            self == .waveform ? name : "warning.\(rawValue).\(name)"
        }
    }

    let enabled: Bool
    let threshold: Float
    let quietSeconds: Double
    let dropoutMinimumSeconds: Double

    init(defaults: UserDefaults = .standard, use: Use = .waveform) {
        let group = defaults.bool(forKey: use.key("separate")) ? use : .waveform
        enabled = defaults.object(forKey: group.key(Self.enabledKey)) as? Bool ?? true
        let level = defaults.object(forKey: group.key(Self.thresholdKey)) as? Double ?? -60
        let delay = defaults.object(forKey: group.key(Self.delayKey)) as? Double ?? 2
        let dropout = defaults.object(forKey: group.key(Self.dropoutKey)) as? Double ?? 5
        threshold = pow(10, Float(level.isFinite ? min(-20, max(-100, level)) : -60) / 20)
        quietSeconds = delay.isFinite ? min(30, max(0.25, delay)) : 2
        dropoutMinimumSeconds = (dropout.isFinite ? min(500, max(1, dropout)) : 5) / 1000
    }
}

/// The ordinary input callback or the armed writer owns run state for the
/// entire take. Each atomic mailbox holds the first matching frame since the
/// control actor last collected it.
final class RecordingSignalWarnings: @unchecked Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case fullScale = "Input reached full scale"
        case quiet = "Input remained below the quiet threshold"
        case dropout = "Possible digital dropout"
    }

    let channel: Int
    private let threshold: Float
    private let quietLimit: Int
    private let dropoutFrames: ClosedRange<Int>
    private let fullScale = Atomic(-1)
    private let quiet = Atomic(-1)
    private let dropout = Atomic(-1)
    private var fullScaleRun = false
    private var quietRun = 0
    private var zeroStart: Int?
    private var previous: Float = 0

    init(channel: Int, threshold: Float, quietFrames: Int, dropoutFrames: ClosedRange<Int>) {
        self.channel = channel
        self.threshold = threshold
        quietLimit = max(1, quietFrames)
        self.dropoutFrames = dropoutFrames
    }

    func measure(_ input: UnsafePointer<Float>, frames: Int, stride: Int, at start: Int) {
        guard channel >= 0, channel < stride else { return }
        for frame in 0..<frames {
            let value = abs(input[frame * stride + channel])
            if value >= 1 {
                if !fullScaleRun { _ = fullScale.compareExchange(expected: -1, desired: start + frame, ordering: .releasing) }
                fullScaleRun = true
            } else { fullScaleRun = false }
            if value < threshold {
                if quietRun < quietLimit {
                    quietRun += 1
                    if quietRun == quietLimit {
                        _ = quiet.compareExchange(expected: -1, desired: start + frame - (quietLimit - 1), ordering: .releasing)
                    }
                }
            } else { quietRun = 0 }
            if value == 0 {
                if previous > 0.001 { zeroStart = start + frame }
            } else if let first = zeroStart {
                if value.isFinite, value > 0.001, dropoutFrames.contains(start + frame - first) {
                    _ = dropout.compareExchange(expected: -1, desired: first, ordering: .releasing)
                }
                zeroStart = nil
            }
            previous = value
        }
    }

    func resetRun() {
        quietRun = 0
        fullScaleRun = false
        zeroStart = nil
        previous = 0
    }

    func drain() -> [(Kind, Int)] {
        // Exchange restores the empty marker in one step. A subsequent callback can record the next
        // event without losing an event to a separate read and clear.
        let clippedAt = fullScale.exchange(-1, ordering: .acquiring)
        let quietAt = quiet.exchange(-1, ordering: .acquiring)
        let dropoutAt = dropout.exchange(-1, ordering: .acquiring)
        return [(Kind.fullScale, clippedAt), (.quiet, quietAt), (.dropout, dropoutAt)].filter { $0.1 >= 0 }
    }
}
