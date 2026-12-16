import Foundation

struct TimelineCutJoin: Hashable, Sendable {
    let trackID: UUID
    let outgoingID: UUID
    let incomingID: UUID
    let frame: Int
    let before: ClosedRange<Int>
    let after: ClosedRange<Int>

    var minimumFrames: Int { max(2, before.lowerBound + after.lowerBound) }
    var maximumFrames: Int { before.upperBound + after.upperBound }

    func overlap(frames: Int) -> Range<Int>? {
        guard frames >= minimumFrames, frames <= maximumFrames else { return nil }
        let minimumBefore = max(before.lowerBound, frames - after.upperBound)
        let maximumBefore = min(before.upperBound, frames - after.lowerBound)
        let leading = min(maximumBefore, max(minimumBefore, frames / 2))
        return (frame - leading)..<(frame + (frames - leading))
    }
}

extension TimelineProject {
    func cutJoin(at frame: Int, on trackID: UUID) -> TimelineCutJoin? {
        guard frame > 0, let track = tracks.first(where: { $0.id == trackID && !$0.locked }) else { return nil }
        var outgoing: TimelineRegion?, incoming: TimelineRegion?
        var previousEnd = 0, nextStart = Int.max
        for region in track.regions {
            // A cut join requires one outgoing and one incoming region. An ambiguous edge cannot
            // identify a pair to blend.
            if region.end == frame {
                guard outgoing == nil else { return nil }
                outgoing = region
            } else if region.start == frame {
                guard incoming == nil else { return nil }
                incoming = region
            } else if region.end < frame {
                previousEnd = max(previousEnd, region.end)
            } else if region.start > frame {
                nextStart = min(nextStart, region.start)
            } else { return nil }
        }
        guard let outgoing, let incoming,
              let leftMedia = assets[outgoing.asset], assets[incoming.asset] != nil else { return nil }

        // Extend both source regions into the overlap while keeping all other clips in place.
        let before = min(outgoing.source.count, incoming.source.lowerBound, frame - previousEnd)
        let after = min(incoming.source.count, leftMedia.frameCount - outgoing.source.upperBound, nextStart - frame)
        // The new ramps can replace a join fade only if they cover all of its audible samples.
        guard before >= outgoing.fadeOut, after >= incoming.fadeIn, before + after >= 2 else { return nil }
        return TimelineCutJoin(trackID: trackID, outgoingID: outgoing.id, incomingID: incoming.id, frame: frame,
                               before: outgoing.fadeOut...before, after: incoming.fadeIn...after)
    }

    func crossfading(_ join: TimelineCutJoin, frames: Int, equalPower: Bool = false) -> TimelineProject? {
        guard cutJoin(at: join.frame, on: join.trackID) == join, let overlap = join.overlap(frames: frames),
              let track = tracks.firstIndex(where: { $0.id == join.trackID }),
              let outgoing = tracks[track].regions.firstIndex(where: { $0.id == join.outgoingID }),
              let incoming = tracks[track].regions.firstIndex(where: { $0.id == join.incomingID }) else { return nil }
        var result = self
        let end = tracks[track].regions[outgoing].source.upperBound + (overlap.upperBound - join.frame)
        let lower = tracks[track].regions[incoming].source.lowerBound - (join.frame - overlap.lowerBound)
        result.tracks[track].regions[outgoing].crossfadeOutgoing(through: end, frames: frames)
        result.tracks[track].regions[incoming].crossfadeIncoming(from: lower, at: overlap.lowerBound, frames: frames)
        // Replace both join curves, including a pre-existing non-linear
        // ramp. An explicit equal-gain overlap always sums to unity.
        result.tracks[track].regions[outgoing].fadeOutShape = equalPower ? .equalPower : nil
        result.tracks[track].regions[incoming].fadeInShape = equalPower ? .equalPower : nil
        return result
    }
}
