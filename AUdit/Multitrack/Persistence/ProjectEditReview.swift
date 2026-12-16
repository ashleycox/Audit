import Foundation

/// Decisions are stored in source coordinates. Media stays in the ordinary
/// project inventory, including a donor or handle no longer in the live mix.
struct ProjectEditReview: Codable, Sendable {
    struct Decision: Codable, Sendable {
        enum Treatment: Codable, Sendable {
            case cut, gain(Double), roomTone(Range<Int>), repair
        }

        let id: UUID
        let finding: UUID
        let title: String
        var range: Range<Int>
        var original: Range<Int>?
        let track: UUID
        let linked: Set<UUID>
        let target: String
        let channels: [Int]
        let included: Bool
        var treatment: Treatment
        var crossfade: Int?

        init(_ edit: StagedEdit) throws {
            guard let trackID = edit.track else { throw AudioEditError.invalidRange }
            id = edit.id
            finding = edit.findingID
            title = edit.title
            range = edit.range
            crossfade = edit.crossfade
            original = edit.originalRange
            track = trackID
            linked = edit.linkedTracks
            target = edit.target
            channels = edit.channels
            included = edit.included
            switch edit.action {
            case .cut: treatment = .cut
            case .gain(let level): treatment = .gain(level)
            case .roomTone:
                guard let donor = edit.donor else { throw AudioEditError.invalidRange }
                treatment = .roomTone(donor)
            case .repair: treatment = .repair
            }
        }

        func resolve(in source: TimelineProject, revision: UUID) throws -> StagedEdit {
            guard let strip = source.tracks.first(where: { $0.id == track }),
                  linked.isSubset(of: Set(source.tracks.map(\.id))), range.lowerBound >= 0,
                  !range.isEmpty, range.upperBound <= source.duration else { throw AudioEditError.invalidRange }
            // Never trust stored sample offsets. Relocate each passage against
            // the saved region and validate it before constructing a channel view.
            func locate(_ span: Range<Int>) throws -> (TimelineRegion, AudioClip, Range<Int>) {
                guard !span.isEmpty, span.lowerBound >= 0 else { throw AudioEditError.invalidRange }
                let regions = strip.regions.filter { ($0.start..<$0.end).overlaps(span) }
                guard regions.count == 1, let region = regions.first, region.start <= span.lowerBound,
                      span.upperBound <= region.end, let clip = source.assets[region.asset],
                      !channels.isEmpty, channels.allSatisfy({ (0..<clip.channelCount).contains($0) }) else {
                    throw AudioEditError.invalidRange
                }
                let offset = region.start - region.source.lowerBound
                return (region, clip, (span.lowerBound - offset)..<(span.upperBound - offset))
            }
            var destination: StagedEdit.ClipTarget?
            var donor: Range<Int>?
            let action: StagedEdit.Action
            switch treatment {
            case .cut: action = .cut
            case .gain(let db):
                guard TimelineRegion.gainRange.contains(db) else { throw AudioEditError.invalidParameter }
                action = .gain(db)
            case .roomTone(let span):
                let (region, _, _) = try locate(range)
                let (_, clip, frames) = try locate(span)
                destination = .init(region: region.id, offset: region.start - region.source.lowerBound)
                donor = span
                action = .roomTone(try clip.sliced(frames).selectingChannels(channels))
            case .repair:
                let (region, clip, frames) = try locate(range)
                let offset = region.start - region.source.lowerBound
                destination = .init(region: region.id, offset: offset)
                action = .repair(.init(clip: clip, region: .init(track: track, region: region.id, asset: region.asset),
                                       range: frames, extent: region.source, channel: channels[0], projectOffset: offset, label: target))
            }
            return StagedEdit(id: id, findingID: finding, title: title, revision: revision, range: range,
                              track: track, target: target, channels: channels, clip: destination, action: action,
                              linkedTracks: linked, originalRange: original, donor: donor, crossfade: crossfade, included: included)
        }
    }

    var id = UUID()
    var decisions: [Decision]
    var selected: UUID?

    init(_ entries: [StagedEdit], selected: UUID?) throws {
        decisions = try entries.map(Decision.init)
        self.selected = selected
    }

    func resolved(in source: TimelineProject, revision: UUID) throws -> [StagedEdit] {
        guard Set(decisions.map(\.id)).count == decisions.count else { throw AudioEditError.invalidRange }
        return try decisions.map { try $0.resolve(in: source, revision: revision) }
    }

    /// A version stores the arrangement once. Individual decisions reference
    /// its regions, so revisiting a join never needs a copy of the whole mix.
    struct Version: Codable, Sendable, Identifiable {
        var id = UUID()
        let name: String
        let tracks: [TimelineTrack]
        let cues: [AudioClip.Cue]
        let ranges: [TimelineNamedRange]
        let folders: [TrackFolder]
        let master: Double
        let inserts: [PluginInsert]
        let previousBatch: UUID?
        let review: ProjectEditReview?

        init(_ name: String, project: TimelineProject) {
            self.name = name
            tracks = project.tracks
            cues = project.projectCues
            ranges = project.namedRanges
            folders = project.folders
            master = project.masterGainDB
            inserts = project.masterInserts
            previousBatch = project.appliedReview
            review = project.review
        }

        func restored(in current: TimelineProject) throws -> TimelineProject {
            var copy = current
            copy.tracks = tracks
            copy.folders = folders
            copy.masterGainDB = master
            copy.masterInserts = inserts
            copy.projectCues = cues
            copy.namedRanges = ranges
            copy.appliedReview = previousBatch
            copy.review = review
            try copy.validate()
            try copy.validateNamedRanges()
            _ = try review?.resolved(in: copy, revision: UUID())
            return copy
        }
    }
}
