import Foundation

/// A cut moves later material independently for each affected track or
/// channel. Use the same coordinate map in the review list and Play Joins.
/// Index sets store spans, so even an hour-long cut needs a single entry.
struct StagedEditProjection {
    enum Target: Hashable {
        case channel(Int)
        case track(UUID)
    }

    private var cuts: [Target: IndexSet] = [:]
    private var completeCuts = IndexSet()

    init(_ edits: [StagedEdit], channelCount: Int? = nil) {
        for edit in edits where edit.included && edit.shiftsAudio && edit.range.lowerBound >= 0 {
            for target in Self.targets(edit) {
                cuts[target, default: []].insert(integersIn: edit.range)
            }
            if let channelCount, edit.track == nil, edit.channels == Array(0..<channelCount) {
                completeCuts.insert(integersIn: edit.range)
            }
        }
    }

    static func targets(_ edit: StagedEdit) -> [Target] {
        if edit.track != nil { return edit.tracks.map(Target.track) }
        return edit.channels.map(Target.channel)
    }

    func positions(for edit: StagedEdit) -> [Int: [Target]] {
        let start = edit.range.lowerBound
        guard start >= 0 else { return [:] }
        return Dictionary(grouping: Self.targets(edit)) { target in
            start - (cuts[target]?.count(in: 0..<start) ?? 0)
        }
    }

    func waveformLength(_ frames: Int) -> Int {
        // A partial ripple pads the end of each shortened channel.
        frames - completeCuts.count(in: 0..<frames)
    }

    func timelineLength(_ project: TimelineProject) -> Int {
        // A whole last clip can disappear after a gap. Its former start
        // isn't a retained end unless the track already had one.
        project.tracks.reduce(0) { maximum, track in
            guard let spans = cuts[.track(track.id)] else { return max(maximum, track.duration) }
            var end = track.retainedEnd - spans.count(in: 0..<track.retainedEnd)
            for region in track.regions where !spans.contains(integersIn: region.start..<region.end) {
                end = max(end, region.end - spans.count(in: 0..<region.end))
            }
            return max(maximum, end)
        }
    }
}

extension StagedEdit {
    /// Explicitly recheck the donor, channels and bounds. Leave the new
    /// decision bypassed so a user can audition the current samples first.
    func rechecked(in audio: AudioClip) throws -> Self {
        guard track == nil else { throw AudioEditError.invalidRange }
        var edit = try ProjectEditReview.Decision(self, waveform: true).resolve(in: audio)
        edit.included = false
        return edit
    }
}
