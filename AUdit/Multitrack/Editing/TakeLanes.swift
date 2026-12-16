import AppKit

/// A lane is a normal, initially muted project track. Its clips therefore
/// participate in the same trimming, relinking, undo and archive paths as
/// the comp. A pass links the microphones from one recording.
struct TakeLane: Codable, Sendable, Equatable {
    let destination: UUID
    let pass: UUID
}

extension TimelineProject {
    func takes(for destination: UUID) -> [TimelineTrack] {
        tracks.filter { $0.takeLane?.destination == destination }
    }

    /// Preserve an existing performance before the first comp. Give copies
    /// fresh clip identities even when their immutable source audio is shared.
    mutating func retainOriginal(on destination: UUID, pass: UUID) {
        guard let track = tracks.first(where: { $0.id == destination }), !track.regions.isEmpty,
              takes(for: destination).isEmpty else { return }
        let clips = track.regions.map { region in
            var copy = region
            copy.id = UUID()
            return copy
        }
        appendLane(on: track, name: track.name + " · Original", regions: clips, pass: pass)
    }

    private mutating func appendLane(on track: TimelineTrack, name: String, regions: [TimelineRegion], pass: UUID) {
        var lane = TimelineTrack(name: name, regions: regions, muted: true, folderID: track.folderID,
                                 format: format(of: track))
        lane.takeLane = TakeLane(destination: track.id, pass: pass)
        let last = tracks.lastIndex { $0.id == track.id || $0.takeLane?.destination == track.id }
        tracks.insert(lane, at: last.map { $0 + 1 } ?? tracks.endIndex)
    }

    mutating func addTake(_ region: TimelineRegion, on destination: UUID, pass: UUID, originalPass: UUID) throws {
        guard let index = tracks.firstIndex(where: { $0.id == destination && $0.takeLane == nil && !$0.locked }) else {
            throw TimelineFailure.invalid("Choose an unlocked recording track for the comp.")
        }
        let track = tracks[index]
        retainOriginal(on: destination, pass: originalPass)
        let number = takes(for: destination).count + 1
        var recorded = region
        recorded.name = track.name + " · Take " + number.formatted()
        // On a new track, make the first pass audible immediately. Subsequent
        // passes never replace an existing comp without an explicit choice.
        if track.regions.isEmpty {
            tracks[index].regions = [recorded]
            recorded.id = UUID()
        }
        appendLane(on: track, name: recorded.name, regions: [recorded], pass: pass)
    }

    struct Comp {
        let project: TimelineProject
        let targets: Set<UUID>
        let joins: [Int]
    }

    /// Replace exactly the marked time, without rippling neighbouring clips.
    /// Apply linked microphone edits to a copy and reject the entire operation
    /// if any linked track no longer admits the same edit.
    func comping(_ laneID: UUID, within range: Range<Int>, fade: Int, linked: Bool) throws -> Comp {
        guard let lane = tracks.first(where: { $0.id == laneID }), let info = lane.takeLane,
              range.lowerBound >= 0, range.upperBound <= duration, !range.isEmpty, fade >= 0 else {
            throw TimelineFailure.invalid("Mark a passage within the project.")
        }
        let lanes = linked ? tracks.filter { $0.takeLane?.pass == info.pass } : [lane]
        var next = self
        var targets = Set<UUID>()
        var joins = [Int]()
        for source in lanes {
            guard let destination = source.takeLane?.destination, targets.insert(destination).inserted,
                  let index = next.tracks.firstIndex(where: { $0.id == destination && $0.takeLane == nil }),
                  !next.tracks[index].locked else {
                throw TimelineFailure.invalid("Each take needs its own unlocked comp track.")
            }
            let fragments = source.regions.compactMap { $0.intersecting(range) }.sorted { $0.start < $1.start }
            var covered = range.lowerBound
            for clip in fragments where clip.start <= covered { covered = max(covered, clip.end) }
            guard covered == range.upperBound else {
                throw TimelineFailure.invalid("The marked passage extends outside \(source.name) or includes a gap.")
            }
            var clips = [TimelineRegion]()
            for clip in next.tracks[index].regions {
                if clip.end <= range.lowerBound || clip.start >= range.upperBound {
                    clips.append(clip)
                    continue
                }
                if let left = clip.intersecting(0..<range.lowerBound) { clips.append(left) }
                if var right = clip.intersecting(range.upperBound..<max(range.upperBound, clip.end)) {
                    if clip.start < range.lowerBound { right.id = UUID() }
                    clips.append(right)
                }
            }
            for var part in fragments {
                part.id = UUID()
                clips.append(part)
            }
            next.tracks[index].regions = clips.sorted { $0.start < $1.start }
            // The caller can display the actual fade lengths. A file edge,
            // short handle or a nearby third clip can shorten a blend.
            for frame in [range.lowerBound, range.upperBound] {
                guard fade > 0, let join = next.cutJoin(at: frame, on: destination) else {
                    joins.append(0)
                    continue
                }
                let length = min(fade, join.maximumFrames, max(2, range.count / 2))
                if let blended = next.crossfading(join, frames: length) {
                    next = blended
                    joins.append(length)
                } else { joins.append(0) }
            }
        }
        try next.validate()
        return Comp(project: next, targets: targets, joins: joins)
    }
}

extension TimelineSession {
    var compTrack: TimelineTrack? {
        guard selectedTracks.count == 1, let track = selectedTrack else { return nil }
        let id = track.takeLane?.destination ?? track.id
        return project.tracks.first { $0.id == id && $0.takeLane == nil }
    }

    func openTakes() {
        guard canPerform(.manageTakes), let compTrack else { return }
        halt()
        EditingSheet.present(EditingSheetShortcuts.takes, in: NSApp.mainWindow) { close in
            TakeLaneView(session: self, destination: compTrack.id, close: close)
        }
    }
}
