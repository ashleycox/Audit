import Accelerate
import Foundation

/// A playback snapshots both profiles at start. Queued audio and spoken
/// levels then use the same ballistics until a new transport begins.
struct TimelineMeterProfiles: Sendable, Equatable {
    var track = MeterProfile()
    var master = MeterProfile()

    init() {}

    init(_ defaults: UserDefaults) {
        track = MeterProfile(.track, defaults)
        master = MeterProfile(.master, defaults)
    }

    func context(for block: Range<Int>, rate: Double, count: Int) -> Range<Int> {
        var before = 0, after = 0
        for profile in [track, master] {
            switch profile.style {
            case .peak: break
            case .truePeak: before = max(before, 5); after = 6
            case .rms: before = max(before, profile.window(for: rate) - block.count)
            case .momentary: before = max(before, profile.window(for: rate) - block.count + Int(rate / 10))
            }
        }
        return max(0, block.lowerBound - before)..<(block.upperBound + min(count - block.upperBound, after))
    }
}

struct TimelineMeterLevels: Sendable {
    var tracks: [UUID: Float] = [:]
    var master: [Float] = [0, 0]
    var trackOverloads: Set<UUID> = []
    var masterOverloads: Set<Int> = []

    mutating func set(_ value: Float, overloaded: Bool, track: UUID?, side: Int) {
        if let track {
            tracks[track] = max(value, tracks[track] ?? 0)
            if overloaded { trackOverloads.insert(track) }
        } else {
            master[side] = value
            if overloaded { masterOverloads.insert(side) }
        }
    }

    /// For a seekable project, measure the same trailing window at any
    /// position, including reverse playback. The returned sound excludes all
    /// context. No meter values feed the mix.
    mutating func measure(_ samples: [Float], track: UUID?, side: Int, block: Range<Int>,
                          rate: Double, profile: MeterProfile) {
        let end = min(block.upperBound, samples.count)
        var value: Float = 0
        var overloaded = false
        if end > block.lowerBound {
            let slice = block.lowerBound..<end
            if profile.style == .peak || profile.style == .truePeak {
                value = profile.measure(samples, rate: rate, within: slice)
                overloaded = value >= 1
            } else {
                value = profile.measure(samples, rate: rate, within: max(0, end - profile.window(for: rate))..<end)
                overloaded = vDSP.maximumMagnitude(samples[slice]) >= 1
            }
        }
        set(value, overloaded: overloaded, track: track, side: side)
    }
}

/// Single-consumer history for a non-seekable producer (input or stateful
/// effect). Never called inside a device callback. The longest window is 1 s.
struct MeterStream: Sendable {
    private var recent: [Float] = []
    private var expected: Int?

    mutating func append(_ samples: ArraySlice<Float>, at frame: Int, rate: Double, profile: MeterProfile) -> Float {
        guard !samples.isEmpty else { return 0 }
        if profile.style == .peak { return vDSP.maximumMagnitude(samples) }
        if expected != frame { recent.removeAll(keepingCapacity: true) }
        expected = frame + samples.count
        recent.append(contentsOf: samples)
        if profile.style == .truePeak {
            // Recheck the preceding six sample intervals with their now-known
            // neighbours. A partial kernel at a callback edge can invent overs.
            let start = max(0, recent.count - samples.count - 6)
            let stop = max(start, recent.count - 6)
            let value = max(vDSP.maximumMagnitude(samples), profile.measure(recent, rate: rate, within: start..<stop))
            if recent.count > 11 { recent.removeFirst(recent.count - 11) }
            return value
        }
        let window = profile.window(for: rate)
        let capacity = window + (profile.style == .momentary ? Int(rate / 10) : 0)
        if recent.count > capacity { recent.removeFirst(recent.count - capacity) }
        return profile.measure(recent, rate: rate, within: max(0, recent.count - window)..<recent.count)
    }
}
