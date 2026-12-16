import Foundation

enum FollowPlayhead: String, CaseIterable {
    case editorDefault, page, centre, fixed

    var title: String {
        switch self {
        case .editorDefault: "Editor default"
        case .page: "Turn pages"
        case .centre: "Centre when playhead leaves view"
        case .fixed: "Keep view still"
        }
    }

    func viewport(_ range: Range<Int>, position: Int, duration: Int, reversing: Bool, timeline: Bool) -> Range<Int> {
        // A fixed or fully zoomed-out view needs no automatic pan. Wider follow logic
        // applies only while a zoomed viewport excludes the playhead.
        guard !range.isEmpty, range.count < duration, self != .fixed else { return range }
        let outside = !range.contains(position) && position != range.upperBound
        guard outside else { return range }
        let offset = self == .centre || (self == .editorDefault && timeline) ? range.count / 2 : (reversing ? range.count - 1 : 0)
        let start = min(duration - range.count, max(0, position - offset))
        return start..<(start + range.count)
    }

    static func configured(_ defaults: UserDefaults) -> Self {
        defaults.string(forKey: "followPlayhead").flatMap(Self.init) ?? .editorDefault
    }

    static func openingRange(duration: Int, rate: Double, defaults: UserDefaults) -> Range<Int> {
        guard defaults.bool(forKey: "openingZoomCustom") else { return 0..<duration }
        let seconds = TransportPreferences.seconds("openingZoomSeconds", fallback: 10, defaults: defaults)
        return 0..<min(duration, max(1, Int(seconds * rate)))
    }
}

struct MeterHold {
    private(set) var peak: Float = 0
    private var peakTime: TimeInterval = 0
    private(set) var clipped = false
    private var clipTime: TimeInterval = 0

    /// An RMS or loudness value below zero can still contain a full-scale
    /// sample. Preserve the overload latch independently from the held value.
    mutating func update(_ value: Float, overloaded: Bool, at time: TimeInterval, profile: MeterProfile) {
        update(value, at: time, seconds: profile.holdSeconds)
        if overloaded {
            clipped = true
            clipTime = time
        } else if profile.clipReset == .hold, profile.holdSeconds > 0, time - clipTime >= Double(profile.holdSeconds) {
            clipped = false
        }
    }

    mutating func stop(_ profile: MeterProfile) {
        if profile.resetWhenStopped { peak = 0; peakTime = 0 }
        if profile.clipReset == .stop || (profile.resetWhenStopped && profile.clipReset == .hold) { clipped = false }
    }

    // Refresh a held peak when a higher measurement arrives or the hold expires. The display
    // converts linear amplitude to dBFS separately.
    mutating func update(_ value: Float, at time: TimeInterval, seconds: Int) {
        if value >= peak || (seconds > 0 && time - peakTime >= Double(seconds)) {
            peak = value
            peakTime = time
        }
    }

    static func fraction(_ amplitude: Float, floor: Int) -> Double {
        let span = -Double(max(-144, min(-1, floor)))
        guard amplitude > 0 else { return 0 }
        return max(0, min(1, (20 * log10(Double(amplitude)) + span) / span))
    }
}
