import Foundation

/// A single resolved edit supplies the outline, spoken result and final project.
/// Plans never touch live selection, transport, media or the undo stack.
struct TimelineMovePlan {
    let project: TimelineProject
    let changed: [UUID: [TimelineRegion]]
    let overlaps: [Range<Int>]
    let gaps: [Range<Int>]
    let delta: Int
    var count: Int { changed.values.reduce(0) { $0 + $1.count } }
    var summary: String {
        var parts = ["\(delta >= 0 ? "+" : "")\(delta) frames"]
        if count > 1 { parts.append("\(count) clips") }
        if !overlaps.isEmpty { parts.append("Overlap \(overlaps.map(\.count).max() ?? 0)") }
        if !gaps.isEmpty { parts.append("Gap \(gaps.map(\.count).min() ?? 0)") }
        return parts.joined(separator: " · ")
    }

    init(_ source: TimelineProject, moving clip: TimelineRegion, to frame: Int, from origin: UUID, into destination: UUID) throws {
        guard let first = source.tracks.firstIndex(where: { $0.id == origin }),
              let last = source.tracks.firstIndex(where: { $0.id == destination }),
              source.tracks[first].regions.contains(clip), frame >= 0, frame <= Int.max - clip.source.count,
              !source.tracks[first].locked, !source.tracks[last].locked else {
            throw TimelineFailure.invalid("Select an unlocked source and destination.")
        }
        let movement = frame - clip.start
        delta = movement
        let group = source.tracks[first].editGroup
        let policy = clip.overlapBehaviour.flatMap(ClipOverlap.init(rawValue:)) ?? .mix
        var result = source
        var placements = [UUID: [TimelineRegion]]()
        for (i, track) in source.tracks.enumerated() {
            let linked = group != nil && group == track.editGroup
            guard i == first || linked else { continue }
            // A group links passages at the same project time. Distant clips
            // only follow if the moving clip was created with ripple enabled.
            for (j, region) in track.regions.enumerated() {
                let primary = region.id == clip.id
                let simultaneous = linked && i != first && (region.start..<region.end).overlaps(clip.start..<clip.end)
                let follows = policy == .ripple && region.start >= clip.end
                guard primary || (movement != 0 && (simultaneous || follows)) else { continue }
                guard !track.locked else { throw TimelineFailure.invalid("Locked track \(i + 1), \(track.name), prevents this move.") }
                guard movement >= -region.start, movement <= Int.max - region.end else {
                    throw TimelineFailure.invalid("The move would put part of \(track.name) outside the project.")
                }
                var placed = region
                placed.start += movement
                result.tracks[i].regions[j] = placed
                placements[primary ? destination : track.id, default: []].append(placed)
            }
        }
        if first != last {
            result.tracks[first].regions.removeAll { $0.id == clip.id }
            var placed = clip
            placed.start = frame
            result.tracks[last].regions.append(placed)
        }
        let stationary = result.tracks[last].regions.filter { other in
            other.id != clip.id && !placements[destination, default: []].contains(where: { $0.id == other.id })
        }
        let proposed = frame..<(frame + clip.source.count)
        overlaps = stationary.compactMap {
            let intersection = ($0.start..<$0.end).clamped(to: proposed)
            return intersection.isEmpty ? nil : intersection
        }
        if policy == .prevent {
            for (id, moved) in placements {
                guard let lane = source.tracks.first(where: { $0.id == id }) else { continue }
                let movingIDs = Set(moved.map(\.id))
                for item in moved {
                    let original = (item.start - movement)..<(item.end - movement)
                    for other in lane.regions where !movingIDs.contains(other.id) {
                        let extent = other.start..<other.end
                        let prior = id == destination && first != last && item.id == clip.id ? 0 : extent.clamped(to: original).count
                        if extent.clamped(to: item.start..<item.end).count > prior {
                            throw TimelineFailure.invalid("This move would overlap \(other.name).")
                        }
                    }
                }
            }
        }
        var spaces: [Range<Int>] = []
        let left = stationary.filter { $0.start < frame }.map(\.end).max()
        if let left, left < frame { spaces.append(left..<frame) }
        let right = stationary.filter { $0.end > proposed.upperBound }.map(\.start).min()
        if let right, right > proposed.upperBound { spaces.append(proposed.upperBound..<right) }
        gaps = spaces
        let landmarks = max(result.projectCues.map(\.frame).max() ?? 0, result.namedRanges.map(\.frames.upperBound).max() ?? 0)
        if landmarks > result.duration { result.tracks[last].retainedEnd = landmarks }
        project = result
        changed = placements
    }
}
