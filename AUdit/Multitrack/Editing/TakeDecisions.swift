import Foundation

/// Read decisions from the live comp. A passage copied out of a take gets
/// a new clip ID, but retains its media ID and source-to-timeline offset.
/// This also works for older projects without additional saved metadata.
struct TakeDecisions {
    struct Passage {
        let lane: UUID?
        let name: String
        let frames: Range<Int>
        let join: Int?
        let fade: Range<Int>?
    }
    let passages: [Passage]

    init(comp: TimelineTrack, lanes: [TimelineTrack]) {
        let clips = comp.regions.sorted { $0.start < $1.start }
        passages = clips.enumerated().map { index, clip in
            let source = lanes.first { lane in
                lane.regions.contains {
                    $0.asset == clip.asset && $0.source.overlaps(clip.source) &&
                    $0.source.lowerBound - $0.start == clip.source.lowerBound - clip.start
                }
            }
            let previous = index > 0 ? clips[index - 1] : nil
            let overlap: Range<Int>? = previous.flatMap {
                let end = min($0.end, clip.end)
                return clip.start < end && ($0.fadeOut > 0 || clip.fadeIn > 0) ? clip.start..<end : nil
            }
            let join = previous.map { _ in clip.start + (overlap?.count ?? 0) / 2 }
            return Passage(lane: source?.id, name: source?.name ?? clip.name, frames: clip.start..<clip.end,
                           join: join, fade: overlap)
        }
    }

    func summary(at frame: Int) -> String {
        let current = passages.filter { $0.frames.contains(frame) }.map(\.name).joined(separator: " + ")
        let sounding = current.isEmpty ? "Gap" : current
        guard let change = passages.first(where: { ($0.join ?? -1) >= frame }), let join = change.join else {
            return "\(sounding) · No later join"
        }
        return "\(sounding) · Next join at \(join) · \(change.name) · \(change.fade?.count ?? 0) fade frames"
    }

    func chosen(_ lane: UUID) -> [Range<Int>] {
        passages.compactMap { $0.lane == lane ? $0.frames : nil }
    }
}
