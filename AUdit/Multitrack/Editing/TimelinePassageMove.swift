import Foundation

/// Move a span before the chosen frame on the *original* ruler. The
/// permutation is shared by every selected microphone, including silence
/// between regions and any overlapping material on the same track.
struct TimelinePassageMove {
    let input: Range<Int>
    let output: Range<Int>
    let sections: [(source: Range<Int>, shift: Int)]
    let targets: Set<UUID>
    let global: Bool

    init(project: TimelineProject, range: Range<Int>, before: Int, tracks: Set<UUID>) throws {
        let end = project.duration
        guard !tracks.isEmpty, tracks.isSubset(of: Set(project.tracks.map(\.id))),
              !range.isEmpty, range.lowerBound >= 0, range.upperBound <= end,
              (0...end).contains(before), before < range.lowerBound || before > range.upperBound else {
            throw TimelineFailure.invalid("Choose a destination before or after the marked passage.")
        }
        if let locked = project.tracks.first(where: { tracks.contains($0.id) && $0.locked }) {
            throw TimelineFailure.invalid("Unlock " + locked.name + " before moving this passage.")
        }
        targets = tracks
        global = tracks.count == project.tracks.count
        input = range
        if before < range.lowerBound {
            output = before..<(before + range.count)
            sections = [(0..<before, 0), (range, before - range.lowerBound),
                        (before..<range.lowerBound, range.count), (range.upperBound..<end, 0)]
        } else {
            output = (before - range.count)..<before
            sections = [(0..<range.lowerBound, 0), (range.upperBound..<before, -range.count),
                        (range, before - range.upperBound), (before..<end, 0)]
        }
    }

    func relocated(_ range: Range<Int>, on track: UUID?) -> Range<Int>? {
        if let track, !targets.contains(track) { return range }
        if track == nil && !global { return range }
        guard let piece = sections.first(where: { $0.source.contains(range.lowerBound) && range.upperBound <= $0.source.upperBound })
        else { return nil }
        return (range.lowerBound + piece.shift)..<(range.upperBound + piece.shift)
    }

    func applying(to original: TimelineProject) throws -> TimelineProject {
        let originalDuration = original.duration
        var project = original
        for i in project.tracks.indices where targets.contains(project.tracks[i].id) {
            let track = original.tracks[i]
            var ids = Set<UUID>(), regions = [TimelineRegion]()
            for section in sections where !section.source.isEmpty {
                for region in track.regions {
                    guard var piece = region.intersecting(section.source, offset: section.shift) else { continue }
                    if !ids.insert(piece.id).inserted { piece.id = UUID() }
                    regions.append(piece)
                }
            }
            project.tracks[i].regions = regions
            project.tracks[i].retainedEnd = max(track.duration, output.upperBound)
            if var lanes = track.automation {
                for key in TrackAutomation.Parameter.allCases {
                    var original = lanes[key]
                    guard !original.points.isEmpty else { continue }
                    let bypassed = original.bypass
                    original.bypass = false
                    var result = MixEnvelope()
                    result.bypass = bypassed
                    for section in sections where !section.source.isEmpty {
                        // Anchor both sides of a split so a ramp cannot bridge
                        // a newly unrelated passage. Keep the original points.
                        for edge in [section.source.lowerBound, section.source.upperBound - 1] {
                            let ramp = original.points.last(where: { $0.frame <= edge })?.ramp ?? .hold
                            result.set(.init(frame: edge + section.shift, value: original.value(edge, fallback: 0), ramp: ramp))
                        }
                        for var point in original.points where section.source.contains(point.frame) {
                            point.frame += section.shift
                            result.set(point)
                        }
                    }
                    for point in original.points where point.frame >= originalDuration { result.set(point) }
                    lanes[key] = result
                }
                project.tracks[i].automation = lanes
            }
        }
        if global {
            project.projectCues = original.projectCues.map { cue in
                guard let piece = sections.first(where: { $0.source.contains(cue.frame) }) else { return cue }
                return cue.moved(to: cue.frame + piece.shift)
            }.sorted { $0.frame < $1.frame }
            project.namedRanges = original.namedRanges.flatMap { named -> [TimelineNamedRange] in
                var parts = [Range<Int>]()
                for section in sections {
                    let r = named.frames.clamped(to: section.source)
                    guard !r.isEmpty else { continue }
                    let moved = (r.lowerBound + section.shift)..<(r.upperBound + section.shift)
                    if let last = parts.last, last.upperBound == moved.lowerBound {
                        parts[parts.count - 1] = last.lowerBound..<moved.upperBound
                    } else { parts.append(moved) }
                }
                return parts.enumerated().compactMap { i, range in
                    TimelineNamedRange(id: i == 0 ? named.id : UUID(), name: named.name, frames: range)
                }
            }
        }
        try project.validate()
        try project.validateNamedRanges()
        return project
    }
}
