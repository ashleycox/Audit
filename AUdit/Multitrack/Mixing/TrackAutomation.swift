import Foundation

/// All times are absolute project frames. Gain is a trim in dB. Pan is an
/// absolute position and wet values are percentages of the insert-chain output.
struct MixEnvelope: Codable, Equatable, Sendable {
    enum Ramp: String, Codable, CaseIterable, Sendable {
        case linear = "Linear", hold = "Hold", smooth = "Smooth"
    }
    struct Point: Codable, Equatable, Sendable {
        var frame: Int
        var value: Double
        var ramp = Ramp.linear
    }
    var points: [Point] = []
    var bypass = false
    var active: Bool { !bypass && !points.isEmpty }

    func validate(_ limits: ClosedRange<Double>) throws {
        var previous = -1
        for point in points {
            guard point.frame > previous, limits.contains(point.value) else {
                throw TimelineFailure.invalid("Automation points need increasing frame positions and values in range.")
            }
            previous = point.frame
        }
    }

    /// Binary search also handles arbitrary seeks, backwards play and
    /// offline subranges without relying on the previous buffer's position.
    private func index(_ frame: Int) -> Int {
        var lo = 0, hi = points.count
        while lo < hi {
            let middle = lo + (hi - lo) / 2
            if points[middle].frame < frame { lo = middle + 1 } else { hi = middle }
        }
        return lo
    }

    func value(_ frame: Int, fallback: Double) -> Double {
        guard active else { return fallback }
        let next = index(frame)
        guard next < points.count else { return points[points.count - 1].value }
        let b = points[next]
        guard next > 0, b.frame != frame else { return b.value }
        let a = points[next - 1]
        let t = Double(frame - a.frame) / Double(b.frame - a.frame)
        switch a.ramp {
        case .hold: return a.value
        case .linear: return a.value + t * (b.value - a.value)
        case .smooth: return a.value + (t * t * (3 - 2 * t)) * (b.value - a.value)
        }
    }

    mutating func set(_ point: Point) {
        let i = index(point.frame)
        if i < points.count, points[i].frame == point.frame { points[i] = point }
        else { points.insert(point, at: i) }
    }

    mutating func move(_ frame: Int, to destination: Int) throws {
        let i = index(frame)
        guard destination >= 0, i < points.count, points[i].frame == frame,
              !points.contains(where: { $0.frame == destination }) else {
            throw TimelineFailure.invalid("Choose an existing point and an unoccupied destination.")
        }
        var point = points.remove(at: i)
        point.frame = destination
        set(point)
    }

    mutating func ripple(_ cut: Range<Int>) {
        guard !points.isEmpty, !cut.isEmpty else { return }
        // Bypass only affects listening. Keep the dormant envelope aligned
        // in case it is turned on again after the ripple.
        let bypassed = bypass
        bypass = false
        defer { bypass = bypassed }
        let before = value(cut.lowerBound - 1, fallback: 0)
        let after = value(cut.upperBound, fallback: 0)
        let restore = cut.lowerBound <= (points.last?.frame ?? 0)
        points = points.compactMap { point in
            if cut.contains(point.frame) { return nil }
            var result = point
            if result.frame >= cut.upperBound { result.frame -= cut.count }
            return result
        }
        if restore {
            if cut.lowerBound > 0 { set(.init(frame: cut.lowerBound - 1, value: before, ramp: .hold)) }
            if !points.contains(where: { $0.frame == cut.lowerBound }) {
                set(.init(frame: cut.lowerBound, value: after))
            }
        }
    }

    /// Merge intersecting ramps before writing points, so nearby phrases
    /// produce one continuous duck instead of a rapid rise and fall.
    mutating func duck(_ spans: [Range<Int>], by db: Double, fade: Int, duration: Int) throws {
        guard !spans.isEmpty, (-96..<0).contains(db), fade > 0, duration > 0 else { throw AudioEditError.invalidParameter }
        var groups = [Range<Int>]()
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard !span.isEmpty, span.lowerBound >= 0, span.upperBound <= duration else { throw AudioEditError.invalidRange }
            if let last = groups.last, span.lowerBound - min(span.lowerBound, fade) <= last.upperBound + min(duration - last.upperBound, fade) {
                groups[groups.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else { groups.append(span) }
        }
        for group in groups {
            let lo = max(0, group.lowerBound - fade)
            let hi = group.upperBound + min(duration - group.upperBound, fade)
            let a = value(lo, fallback: 0), b = value(hi, fallback: 0)
            points.removeAll { (lo...hi).contains($0.frame) }
            if lo < group.lowerBound { set(.init(frame: lo, value: a, ramp: .smooth)) }
            set(.init(frame: group.lowerBound, value: db, ramp: .hold))
            set(.init(frame: group.upperBound, value: db, ramp: .smooth))
            if hi > group.upperBound { set(.init(frame: hi, value: b)) }
        }
    }
}

struct TrackAutomation: Codable, Equatable, Sendable {
    enum Parameter: String, CaseIterable, Sendable {
        case gain = "Gain trim (dB)", pan = "Pan", wet = "Track effects (%)", send = "Send trim (dB)"
        var bounds: ClosedRange<Double> {
            switch self {
            case .gain, .send: -96...24
            case .pan: -1...1
            case .wet: 0...100
            }
        }
    }

    var gain = MixEnvelope()
    var pan = MixEnvelope()
    var wet = MixEnvelope()
    var send = MixEnvelope()
    var output: UUID?
    var sends: [UUID: Double] = [:]

    subscript(_ parameter: Parameter) -> MixEnvelope {
        get {
            switch parameter {
            case .gain: gain
            case .pan: pan
            case .wet: wet
            case .send: send
            }
        }
        set {
            switch parameter {
            case .gain: gain = newValue
            case .pan: pan = newValue
            case .wet: wet = newValue
            case .send: send = newValue
            }
        }
    }

    var destinations: Set<UUID> { Set(sends.keys).union([output].compactMap { $0 }) }
    var active: Bool { gain.active || pan.active || wet.active || !destinations.isEmpty }

    func validate() throws {
        for parameter in Parameter.allCases { try self[parameter].validate(parameter.bounds) }
        guard sends.values.allSatisfy({ (-96...24).contains($0) }), output.map({ sends[$0] == nil }) ?? true else {
            throw TimelineFailure.invalid("Use separate destinations for the track output and its sends.")
        }
    }

    /// The wet chain has already been latency-compensated by the effect
    /// renderer. Outside either source, silence pads the shorter tail.
    func blend(dry: AudioClip, processed: AudioClip) throws -> AudioClip {
        guard wet.active else { return processed }
        guard dry.channelCount == 2, processed.channelCount == 2, dry.sampleRate == processed.sampleRate else {
            throw AudioEditError.incompatibleFormat
        }
        return try AudioClip.make(frames: max(dry.frameCount, processed.frameCount), sampleRate: dry.sampleRate, channels: 2) { block in
            var result = [[Float]]()
            for channel in 0..<2 {
                let a = dry.samples(channel: channel, in: block.clamped(to: 0..<dry.frameCount))
                let b = processed.samples(channel: channel, in: block.clamped(to: 0..<processed.frameCount))
                var values = [Float](repeating: 0, count: block.count)
                for i in values.indices {
                    let fraction = Float(wet.value(block.lowerBound + i, fallback: 100) / 100)
                    values[i] = (i < a.count ? a[i] * (1 - fraction) : 0) + (i < b.count ? b[i] * fraction : 0)
                }
                result.append(values)
            }
            return result
        }
    }
}

extension TimelineTrack {
    /// Selected-track analysis and clip auditions explicitly listen to the
    /// input strip in isolation. Never infer missing destinations in a saved mix.
    mutating func isolateOutput(among ids: Set<UUID> = []) {
        if let output = automation?.output, !ids.contains(output) { automation?.output = nil }
        if let sends = automation?.sends { automation?.sends = sends.filter { ids.contains($0.key) } }
    }

    /// Share the post-fader matrix for playback, bus inputs, meters and
    /// file export. Empty envelopes use the original vectorised mixer.
    func postFader(_ input: [[Float]], at frame: Int, send level: Double? = nil) -> [[Float]] {
        let mix = automation ?? TrackAutomation()
        if !mix.gain.active && !mix.pan.active && !mix.send.active {
            let matrix = TrackPan(gainDB: gainDB + (level ?? 0), pan: pan, stereo: usesStereoPan)
            var result = Array(repeating: [Float](repeating: 0, count: input[0].count), count: 2)
            matrix.mix(input, into: &result)
            return result
        }
        var output = input
        for i in input[0].indices {
            let position = frame + i
            let trim = mix.gain.value(position, fallback: 0)
            let extra = level.map { $0 + mix.send.value(position, fallback: 0) } ?? 0
            let balance = mix.pan.value(position, fallback: pan)
            let matrix = TrackPan(gainDB: gainDB + trim + extra, pan: balance, stereo: usesStereoPan)
            (output[0][i], output[1][i]) = matrix.apply(input[0][i], input[1][i])
        }
        return output
    }
}

extension TimelineProject {
    var busIDs: Set<UUID> { Set(tracks.flatMap { $0.automation?.destinations ?? [] }) }
    var automatedMix: Bool { tracks.contains { $0.automation?.active == true } }

    /// A single mixed file cannot reproduce independent feeds crossing its
    /// boundary. Keep each source and receiving bus together for Combine.
    func routesContained(in ids: Set<UUID>) -> Bool {
        tracks.allSatisfy { track in
            guard let mix = track.automation else { return true }
            return ids.contains(track.id) ? mix.destinations.isSubset(of: ids) : mix.destinations.isDisjoint(with: ids)
        }
    }

    func validateRouting() throws {
        let buses = busIDs
        let present = Set(tracks.map(\.id))
        for track in tracks {
            guard let mix = track.automation else { continue }
            try mix.validate()
            guard mix.destinations.isSubset(of: present) else {
                throw TimelineFailure.invalid("A bus for \(track.name) is missing. Restore the destination or change the routing.")
            }
            guard !buses.contains(track.id) || mix.destinations.isEmpty else {
                throw TimelineFailure.invalid("A bus must feed the master directly. Remove its output route and sends first.")
            }
        }
    }
}

extension TimelineProject {
    /// A stem carries its contribution through each destination once. Strip
    /// clips belonging to an unselected return so they are not duplicated in
    /// every stem. Master processing remains the caller's choice.
    func routedTracks(_ ids: Set<UUID>, honourAudibility: Bool) -> [TimelineTrack] {
        let available = honourAudibility ? audibleTracks : tracks
        var selected = available.filter { ids.contains($0.id) }
        let returns = Set(selected.flatMap { $0.automation?.destinations ?? [] }).subtracting(ids)
        for var track in tracks where returns.contains(track.id) {
            track.regions = []
            track.retainedEnd = 0
            track.solo = false
            track.combinedSources = nil
            selected.append(track)
        }
        return selected
    }
}
