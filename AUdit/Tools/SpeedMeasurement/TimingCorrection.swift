import Accelerate
import Foundation

/// Coordinates in the unprocessed recording and the intended output. Fractions
/// must survive the measurement, manual adjustment and interpolation stages.
struct TimingAnchor: Identifiable, Sendable, Equatable {
    var id = UUID()
    var source: Double
    var target: Double
    var confidence = 1.0
    var inverted = false
    var enabled = true
    var delay: Double { source - target }
}

struct TimingMap: Sendable {
    let points: [TimingAnchor]
    private let minimumCutoff: Double
    private let maximumCutoff: Double

    init(_ anchors: [TimingAnchor]) throws {
        // Tone analysis already produces ordered points. Avoid making another
        // full copy of a long curve for either filtering or sorting.
        let active = anchors.allSatisfy(\.enabled) ? anchors : anchors.filter(\.enabled)
        points = zip(active, active.dropFirst()).contains(where: { $0.source > $1.source })
            ? active.sorted { $0.source < $1.source } : active
        guard !points.isEmpty, points.allSatisfy({ $0.source.isFinite && $0.target.isFinite &&
            abs($0.source) < 1e14 && abs($0.target) < 1e14 }) else {
            throw TimelineFailure.invalid("Measure the audio or enter a correction point.")
        }
        var minimum = 1.0, maximum = points.count == 1 ? 1.0 : 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let slope = (b.target - a.target) / (b.source - a.source)
            guard b.source > a.source, (0.25...4).contains(slope) else {
                throw TimelineFailure.invalid("Check the anchors. Time must move forward at between 25% and 400% of the original rate.")
            }
            minimum = min(minimum, slope)
            maximum = max(maximum, min(1, slope))
        }
        minimumCutoff = minimum
        maximumCutoff = maximum
    }

    /// Use the adjacent measured slope to extrapolate to both file boundaries.
    private func map(_ frame: Double, inverse: Bool, cursor: inout Int) -> Double {
        if points.count == 1 { return frame + (inverse ? points[0].delay : -points[0].delay) }
        while cursor < points.count - 2 && frame >= (inverse ? points[cursor + 1].target : points[cursor + 1].source) { cursor += 1 }
        let a = points[cursor], b = points[cursor + 1]
        if inverse { return a.source + (frame - a.target) * (b.source - a.source) / (b.target - a.target) }
        return a.target + (frame - a.source) * (b.target - a.target) / (b.source - a.source)
    }

    func target(_ frame: Int) -> Double {
        // Markers can be visited out of order. Locate their segment without
        // rescanning the entire speed trace for every cue in a long recording.
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let mid = low + (high - low) / 2
            if points[mid].source <= Double(frame) { low = mid } else { high = mid }
        }
        return map(Double(frame), inverse: false, cursor: &low)
    }

    /// Source position at a proposed edit boundary. Avoid using the output
    /// offset as a count of lost input frames when the speed is changing.
    func source(at output: Int) -> Double {
        var index = 0
        return map(Double(output), inverse: true, cursor: &index)
    }

    func outputCount(_ frames: Int, rate: Double, origin: Int) throws -> Int {
        let (count, overflow) = Int(target(frames).rounded()).subtractingReportingOverflow(origin)
        guard !overflow, count > 0, count <= 4 * frames + Int(rate * 3600) else {
            throw TimelineFailure.invalid("The correction would place the recording outside the available time range.")
        }
        return count
    }

    /// One phase calculation and one kernel per output frame for all channels.
    /// Keep the filter local to the current rate. Using the steepest correction
    /// everywhere would lose high frequencies in unrelated parts of the file.
    /// Blend neighbouring filters as the rate changes, avoiding abrupt switches.
    /// Read only the input pages touched by this block, with a halo on each side.
    @concurrent func render(_ clip: AudioClip, inverted: Bool = false, origin: Int = 0) async throws -> AudioClip {
        let count = try outputCount(clip.frameCount, rate: clip.sampleRate, origin: origin)
        let channels = clip.channelCount
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: channels)
        let radius = 32, phases = 2048, width = radius * 2
        // Use one table for constant rates and at most 25 for a 4:1 sweep.
        // Include the final phase so rounding can reach the next whole frame.
        let spread = maximumCutoff - minimumCutoff
        let bands = Int(ceil(spread * 32))
        let bandSize = (phases + 1) * width
        var table = [Double](repeating: 0, count: (bands + 1) * bandSize)
        for band in 0...bands {
            try Task.checkCancellation()
            let cutoff = minimumCutoff + spread * Double(band) / Double(max(1, bands))
            for phase in 0...phases {
                let offset = band * bandSize + phase * width
                let fraction = Double(phase) / Double(phases)
                var total = 0.0
                for tap in 0..<width {
                    let x = Double(tap - radius + 1) - fraction
                    let w = Double.pi * x / Double(radius)
                    let sinc = x == 0 ? cutoff : sin(.pi * x * cutoff) / (.pi * x)
                    let weight = sinc * (0.42 + 0.5 * cos(w) + 0.08 * cos(2 * w))
                    table[offset + tap] = weight
                    total += weight
                }
                for tap in 0..<width { table[offset + tap] /= total }
            }
        }
        var cursor = 0
        for base in stride(from: 0, to: count, by: 4096) {
            try Task.checkCancellation()
            let n = min(4096, count - base)
            let times = (0..<n).map { index -> (time: Double, band: Double) in
                let time = map(Double(origin + base + index), inverse: true, cursor: &cursor)
                guard bands > 0 else { return (time, 0) }
                let a = points[cursor], b = points[cursor + 1]
                let slope = (b.target - a.target) / (b.source - a.source)
                let band = (slope - minimumCutoff) * Double(bands) / spread
                return (time, min(Double(bands), max(0, band)))
            }
            let start = min(clip.frameCount, max(0, Int(times[0].time.rounded(.down)) - radius))
            let end = max(start, min(clip.frameCount, Int(times[n - 1].time.rounded(.up)) + radius + 1))
            let input = clip.interleaved(start..<end)
            var out = [Double](repeating: 0, count: n * channels)
            let sign = inverted ? -1.0 : 1.0
            for (i, point) in times.enumerated() where point.time >= 0 && point.time < Double(clip.frameCount) {
                let centre = Int(point.time), fraction = point.time - Double(centre)
                let band = Int(point.band), mix = point.band - Double(band)
                let offset = band * bandSize + Int((fraction * Double(phases)).rounded()) * width
                let upper = mix == 0 ? offset : offset + bandSize
                // Whole-frame moves with no downsampling must preserve the
                // original samples bit for bit (or simply invert their sign).
                if fraction == 0 && maximumCutoff == 1 && band == bands {
                    for c in 0..<channels { out[i * channels + c] = input[(centre - start) * channels + c] * sign }
                    continue
                }
                for tap in 0..<width {
                    let frame = centre - radius + 1 + tap
                    guard frame >= start && frame < end else { continue }
                    let lowerWeight = table[offset + tap]
                    let weight = (lowerWeight + mix * (table[upper + tap] - lowerWeight)) * sign
                    for c in 0..<channels {
                        out[i * channels + c] += input[(frame - start) * channels + c] * weight
                    }
                }
            }
            try spool.append(out)
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        func mapped(_ frame: Int) -> Int { Int(target(frame).rounded()) - origin }
        result.cuePoints = clip.cuePoints.map { $0.moved(to: mapped($0.frame)) }
        result.namedRanges = clip.namedRanges.compactMap {
            let a = max(0, mapped($0.frames.lowerBound)), b = min(count, mapped($0.frames.upperBound))
            return a < b ? $0.withFrames(a..<b) : nil
        }
        return result
    }
}

struct SpeedPoint: Identifiable, Sendable, Equatable {
    var id = UUID()
    var frame: Int
    /// Measured speed relative to the intended speed. A fast transfer
    /// needs more output frames to reproduce the original pitch.
    var percent: Double

    static func curve(_ points: [Self], frames: Int) throws -> TimingMap {
        let controls = zip(points, points.dropFirst()).contains(where: { $0.frame > $1.frame })
            ? points.sorted { $0.frame < $1.frame } : points
        guard let first = controls.first, let last = controls.last, first.frame >= 0, last.frame <= frames,
              controls.allSatisfy({ (25...400).contains($0.percent) }) else {
            throw TimelineFailure.invalid("Enter a speed between 25% and 400% within this recording.")
        }
        var result = [TimingAnchor(source: 0, target: 0)]
        result.reserveCapacity(controls.count + 2)
        var position = Double(first.frame) * first.percent / 100
        if first.frame > 0 { result.append(.init(source: Double(first.frame), target: position)) }
        for (index, pair) in zip(controls, controls.dropFirst()).enumerated() {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            let (a, b) = pair
            let length = b.frame - a.frame
            guard length > 0 else { throw TimelineFailure.invalid("Choose a different frame for each speed point.") }
            // Integrate a linear ramp analytically. Subdivide long manual ramps
            // to bound the error of the piecewise inverse to a fraction of a frame.
            let steps = max(1, Int(ceil(sqrt(Double(length) * abs(a.percent - b.percent) / 8))))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                let x = Double(length) * t
                let y = x * (a.percent + (b.percent - a.percent) * t * 0.5) / 100
                result.append(.init(source: Double(a.frame) + x, target: position + y))
            }
            position += Double(length) * (a.percent + b.percent) / 200
        }
        if last.frame < frames {
            position += Double(frames - last.frame) * last.percent / 100
            result.append(.init(source: Double(frames), target: position))
        }
        return try TimingMap(result)
    }

    @concurrent static func measure(_ audio: AudioClip, channel: Int, reference: Double) async throws -> [Self] {
        let rate = audio.sampleRate
        guard SpeedMeasurement.referenceRange.contains(reference), reference <= rate * 0.45,
              SpeedMeasurement.sampleRateRange.contains(rate), (0..<audio.channelCount).contains(channel) else {
            throw SpeedMeasurement.Failure.invalidReference
        }
        guard audio.frameCount >= Int(rate / 4) else { throw SpeedMeasurement.Failure.invalidDuration }
        var points = [Self]()
        // Overlap adjacent analyses so filter warm-up never leaves a hole at
        // a block boundary, including on long sides of an LP.
        for base in stride(from: 0, to: audio.frameCount, by: Int(rate * 10)) {
            try Task.checkCancellation()
            let finish = min(base + Int(rate * 10), audio.frameCount)
            let start = max(0, base - Int(rate * 0.25))
            let end = min(audio.frameCount, finish + Int(rate * 0.25))
            let samples = audio.samples(channel: channel, in: start..<end)
            let trace = try SpeedMeasurement.track(samples[...], sampleRate: rate, reference: reference)
            let step = max(1, Int(trace.rate / 1000))
            for i in stride(from: 0, to: trace.frequencies.count, by: step) {
                let j = min(trace.frequencies.count, i + step)
                let time = trace.firstTime + Double(i + j - 1) / (2 * trace.rate)
                let frame = start + Int((time * rate).rounded())
                guard frame >= base, frame < finish else { continue }
                let frequency = trace.frequencies[i..<j].reduce(0, +) / Double(j - i)
                points.append(Self(frame: frame, percent: 100 * frequency / reference))
            }
        }
        guard !points.isEmpty else { throw SpeedMeasurement.Failure.noTone }
        return points
    }
}

/// Shared by the review and renderer. Output frames are half-open, so use
/// precisely the same endpoint rounding for both. A negative output origin
/// can preserve pre-roll even when there is no space before the selection.
struct TimingBoundary: Equatable {
    enum Policy: String, CaseIterable {
        case undecided = "Choose how to handle the start"
        case preserve = "Keep lead-in and shift later"
        case trim = "Discard lead-in to align"
    }
    let original: Range<Int>
    let result: Range<Int>
    let origin: Int
    let discarded: Int
    let atRisk: Int
    let shift: Int
    let offset: Double
    let allowed: Bool

    init(map: TimingMap, frames: Int, rate: Double, location: Int, reference: Int?, clip: Bool, policy: Policy) throws {
        let first = map.target(0)
        let base = reference ?? location
        let requested = Int(first.rounded(.down))
        let safe = clip ? max(-base, requested) : 0
        let lost = first < Double(safe) ? min(frames, max(0, Int(map.source(at: safe).rounded(.up)))) : 0
        let keep = lost > 0 && policy == .preserve
        origin = keep ? requested : safe
        let count = try map.outputCount(frames, rate: rate, origin: origin)
        let start = clip ? base + safe : location
        guard start >= 0, count <= Int.max - start else { throw AudioEditError.invalidRange }
        original = location..<(location + frames)
        result = start..<(start + count)
        shift = safe - origin
        offset = Double(start - location) + first - Double(origin)
        atRisk = lost
        discarded = keep ? 0 : lost
        allowed = lost == 0 || policy != .undecided
    }

    func describe(rate: Double) -> String {
        func time(_ frame: Int) -> String {
            "\(frame) f (\(String(format: "%.6f", Double(frame) / rate)) s)"
        }
        return "Start \(time(original.lowerBound)) → \(time(result.lowerBound))    End \(time(original.upperBound)) → \(time(result.upperBound))\n"
            + "Length \(time(original.count)) → \(time(result.count))    Offset \(String(format: "%+.3f f (%+.6f s)", offset, offset / rate))"
    }
}
