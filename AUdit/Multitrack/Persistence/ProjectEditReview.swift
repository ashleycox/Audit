import Foundation

/// Decisions are stored in source coordinates. Media stays in the ordinary
/// project inventory, including a donor or handle no longer in the live mix.
struct ProjectEditReview: Codable, Sendable {
    struct Decision: Codable, Sendable {
        enum Treatment: Codable, Sendable {
            case cut, gain(Double), roomTone(Range<Int>), repair, click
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

        init(_ edit: StagedEdit, waveform: Bool = false) throws {
            // A local waveform has one source. Keep its identity in the
            // existing track field without introducing a dummy project.
            guard let trackID = edit.track ?? (waveform ? edit.revision : nil) else { throw AudioEditError.invalidRange }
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
            case .unavailable(let value):
                guard waveform else { throw AudioEditError.invalidRange }
                treatment = value
            case .cut: treatment = .cut
            case .gain(let level): treatment = .gain(level)
            case .roomTone:
                guard let donor = edit.donor else { throw AudioEditError.invalidRange }
                treatment = .roomTone(donor)
            case .repair(let target): treatment = target.impulse ? .click : .repair
            }
        }

        /// Do not attach donor samples, restoration handles or timeline
        /// offsets from the open file to an edit made on lost audio.
        func unavailable() throws -> StagedEdit {
            guard !range.isEmpty, range.lowerBound >= 0, linked.isEmpty,
                  original.map({ !$0.isEmpty && $0.lowerBound >= 0 }) ?? true,
                  !channels.isEmpty, channels.allSatisfy({ (0..<Int.max).contains($0) }),
                  Set(channels).count == channels.count else { throw AudioEditError.invalidRange }
            return StagedEdit(id: id, findingID: finding, title: title, revision: UUID(), range: range,
                              track: nil, target: target, channels: channels, clip: nil, action: .unavailable(treatment),
                              originalRange: original, crossfade: crossfade, included: included)
        }

        func resolve(in audio: AudioClip) throws -> StagedEdit {
            let extent = 0..<audio.frameCount
            func valid(_ span: Range<Int>) -> Bool {
                !span.isEmpty && span.lowerBound >= 0 && span.upperBound <= audio.frameCount
            }
            guard valid(range), original.map(valid) ?? true, linked.isEmpty,
                  !channels.isEmpty, Set(channels).count == channels.count,
                  channels.allSatisfy({ (0..<audio.channelCount).contains($0) }),
                  crossfade.map({ (0...audio.frameCount).contains($0) }) ?? true else { throw AudioEditError.invalidRange }
            let action: StagedEdit.Action
            var donor: Range<Int>?
            switch treatment {
            case .cut: action = .cut
            case .gain(let gain):
                guard TimelineRegion.gainRange.contains(gain) else { throw AudioEditError.invalidParameter }
                action = .gain(gain)
            case .roomTone(let frames):
                guard valid(frames) else { throw AudioEditError.invalidRange }
                donor = frames
                action = .roomTone(try audio.sliced(frames).selectingChannels(channels))
            case .repair, .click:
                let impulse: Bool
                if case .click = treatment { impulse = true } else { impulse = false }
                action = .repair(.init(clip: audio, region: nil, range: range, extent: extent, channel: channels[0],
                                       projectOffset: 0, label: target, impulse: impulse))
            }
            return StagedEdit(id: id, findingID: finding, title: title, revision: audio.sampleIdentity, range: range,
                              track: nil, target: target, channels: channels, clip: nil, action: action,
                              originalRange: original, donor: donor, crossfade: crossfade, included: included)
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
            case .repair, .click:
                let isImpulse: Bool
                if case .click = treatment { isImpulse = true } else { isImpulse = false }
                let (region, clip, frames) = try locate(range)
                let offset = region.start - region.source.lowerBound
                destination = .init(region: region.id, offset: offset)
                action = .repair(.init(clip: clip, region: .init(track: track, region: region.id, asset: region.asset),
                                       range: frames, extent: region.source, channel: channels[0], projectOffset: offset, label: target, impulse: isImpulse))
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
        decisions = try entries.map { try Decision($0) }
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
        // A version owns a snapshot of the timecode settings. Do not copy
        // private analysis attachments into a second hidden archive.
        let programmeClock: ProgrammeTimecode?
        let automatic: Bool?
        let named: Bool?
        let previousBatch: UUID?
        let review: ProjectEditReview?

        init(_ name: String, project: TimelineProject, automatic: Bool = false, named: Bool = false) {
            self.name = name
            tracks = project.tracks
            cues = project.projectCues
            ranges = project.namedRanges
            folders = project.folders
            master = project.masterGainDB
            inserts = project.masterInserts
            programmeClock = project.programmeClock
            self.automatic = automatic
            self.named = named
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
            // Older project versions contain neither field. Keep the active
            // clock when the older writer did not capture a clock at all.
            if automatic != nil { copy.programmeClock = programmeClock }
            copy.appliedReview = previousBatch
            copy.review = review
            try copy.validate()
            try copy.validateNamedRanges()
            _ = try review?.resolved(in: copy, revision: UUID())
            return copy
        }
    }
}

extension TimelineProject {
    /// Saving a named take does not consume an Undo step. If we jump back
    /// across the edit that created the audio, retain its explicitly saved
    /// take and the chain of source arrangements needed to reopen its joins.
    mutating func preserveNamedVersions(from current: Self) {
        let existing = Set(reviewVersions.map(\.id))
        let saved = current.reviewVersions.filter { $0.named == true && !existing.contains($0.id) }
        guard !saved.isEmpty else { return }
        var required = Set(saved.map(\.id))
        var pending = saved.compactMap(\.previousBatch)
        let versions = Dictionary(current.reviewVersions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        while let id = pending.popLast() {
            guard !existing.contains(id), required.insert(id).inserted else { continue }
            if let previous = versions[id]?.previousBatch { pending.append(previous) }
        }
        reviewVersions += current.reviewVersions.filter { required.contains($0.id) }
        // install() prunes sources outside the final arrangement and versions.
        assets.merge(current.assets) { original, _ in original }
    }
}
