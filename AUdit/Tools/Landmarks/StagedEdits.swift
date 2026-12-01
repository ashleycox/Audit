import Foundation
import Observation

struct StagedEdit: Identifiable, Sendable {
    enum Action: Sendable {
        case cut
        case roomTone(AudioClip)
        case repair(AnalysisClippingRepair.Target)
    }

    struct ClipTarget: Sendable {
        let region: UUID
        let offset: Int
    }

    let id = UUID()
    let findingID: UUID
    let title: String
    let revision: UUID
    let range: Range<Int>
    let track: UUID?
    let target: String
    let channels: [Int]
    let clip: ClipTarget?
    let action: Action
    var included = true

    var operation: String {
        switch action {
        case .cut: "Cut and close gap"
        case .roomTone: "Replace with room tone"
        case .repair: "Repair clipping"
        }
    }

    var shiftsAudio: Bool {
        if case .cut = action { return true }
        return false
    }

    static func conflict(in edits: [Self]) -> (Self, Self)? {
        for (index, first) in edits.enumerated() {
            if let other = edits.dropFirst(index + 1).first(where: { $0.track == first.track && $0.range.overlaps(first.range) }) {
                return (first, other)
            }
        }
        return nil
    }
}

@MainActor @Observable final class StagedEdits {
    struct Receipt: Identifiable {
        let id: UUID
        let title: String
        let operation: String
        let target: String

        init(_ edit: StagedEdit) {
            id = edit.id
            title = edit.title
            operation = edit.operation
            target = edit.target
        }
    }

    struct RoomTone {
        let revision: UUID
        let finding: AnalysisFinding
        let track: UUID?
        let channel: Int?
    }

    var entries: [StagedEdit] = []
    var receipts: [Receipt] = []
    var roomTone: RoomTone?
    var isReviewing = false
}

enum StagedEditRender {
    @concurrent static func build(_ source: EditComparison.Candidate, applying edits: [StagedEdit]) async throws -> EditComparison.Candidate {
        guard StagedEdit.conflict(in: edits) == nil else {
            throw ToolFailure.problem("Included edits overlap on the same source. Exclude one of them to continue.")
        }
        // Edits store coordinates from the original revision. Render later ranges first so closing a gap
        // cannot shift an earlier edit's source positions.
        let descending = edits.sorted { $0.range.lowerBound > $1.range.lowerBound }
        switch source {
        case .waveform(var clip):
            for edit in descending {
                try Task.checkCancellation()
                switch edit.action {
                case .cut:
                    clip = try await ChannelEditing.edit(.deleteSelection, document: clip, channels: edit.channels, range: edit.range,
                                                         clipboard: nil, ripple: true).output
                case .roomTone(let tone):
                    let replacement = try fittedTone(tone, replacing: clip, range: edit.range, channels: edit.channels)
                    clip = try keepTiming(in: clip, range: edit.range, with: replacement)
                case .repair(let target):
                    let audio = try ClippingReconstruction.replacement(in: target.clip, channel: target.channel, range: target.range, extent: target.extent)
                    clip = try keepTiming(in: clip, range: edit.range, with: audio)
                }
            }
            return .waveform(clip)
        case .project(var project):
            for edit in descending {
                try Task.checkCancellation()
                guard let trackID = edit.track else { throw AudioEditError.invalidRange }
                if case .cut = edit.action {
                    try project.delete(edit.range, in: [trackID], closeGap: true, rippleNamedRanges: false)
                    continue
                }
                guard let target = edit.clip,
                      let track = project.tracks.firstIndex(where: { $0.id == trackID && !$0.locked }),
                      let region = project.tracks[track].regions.firstIndex(where: { $0.id == target.region }),
                      let clip = project.assets[project.tracks[track].regions[region].asset] else { throw AudioEditError.invalidRange }
                // Fixed-duration project treatments operate on the region's source frame range. Translate from
                // project time using the captured offset before preparing replacement samples.
                let range = (edit.range.lowerBound - target.offset)..<(edit.range.upperBound - target.offset)
                let audio: AudioClip
                switch edit.action {
                case .roomTone(let tone): audio = try fittedTone(tone, replacing: clip, range: range, channels: edit.channels)
                case .repair(let repair):
                    audio = try ClippingReconstruction.replacement(in: repair.clip, channel: repair.channel, range: repair.range, extent: repair.extent)
                case .cut: throw AudioEditError.invalidRange
                }
                // Write updated audio under a new asset ID before redirecting this clip. Other occurrences can still
                // reference the original asset.
                let asset = UUID()
                project.assets[asset] = try keepTiming(in: clip, range: range, with: audio)
                project.tracks[track].regions[region].asset = asset
            }
            // A one-track project loses time when its only track is cut.
            // Transform project ranges together with project cues in that case.
            if project.tracks.count == 1 {
                for edit in descending where edit.shiftsAudio {
                    project.namedRanges = project.namedRanges.compactMap { $0.removing(edit.range) }
                }
            }
            try project.validate()
            let prepared = project.retainingReferencedMedia()
            try prepared.validateNamedRanges()
            return .project(prepared)
        }
    }

    @concurrent static func audition(_ source: EditComparison.Candidate, range: Range<Int>,
                                     unavailable: Set<PluginDescriptor>) async throws -> AudioClip {
        switch source {
        case .waveform(let clip): return clip.sliced(range.clamped(to: 0..<clip.frameCount))
        case .project(let project):
            return try await TimelineMixer.renderPreview(project.playbackSnapshot(omitting: unavailable), within: range)
        }
    }

    private static func keepTiming(in clip: AudioClip, range: Range<Int>, with audio: AudioClip) throws -> AudioClip {
        var replacement = audio
        // Keep the replaced interval's cues and restore the original document-wide cues and named ranges.
        // These fixed-duration edits change PCM without moving marker positions.
        replacement.cuePoints = clip.sliced(range).cuePoints
        var result = try clip.replacing(range, with: replacement, includingEndCue: true)
        result.cuePoints = clip.cuePoints
        result.namedRanges = clip.namedRanges
        return result
    }

    private static func fittedTone(_ tone: AudioClip, replacing source: AudioClip, range: Range<Int>, channels: [Int]) throws -> AudioClip {
        // A room-tone donor must share the target rate and channel layout before any selected
        // samples can be replaced.
        guard tone.frameCount > 0, tone.sampleRate == source.sampleRate, tone.channelCount == channels.count,
              !channels.isEmpty, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= source.frameCount else {
            throw AudioEditError.invalidRange
        }
        let input = source.sliced(range)
        let width = tone.channelCount
        let edge = min(Int((source.sampleRate * 0.005).rounded()), (range.count - 1) / 2)
        let overlap = range.count > tone.frameCount ? min(edge, (tone.frameCount - 1) / 3) : 0
        // Repeating a donor consumes the overlap at each wrap. Use the shortened period to advance the new
        // segment while blending the tail of the previous segment.
        let period = tone.frameCount - overlap
        let audio = try input.selectingChannels(channels).processing { values, start in
            let count = values.count / width
            var offset = 0
            while offset < count {
                let phase = (start + offset) % period
                let limit = phase < overlap ? overlap : period
                let length = min(count - offset, limit - phase)
                let fresh = tone.interleaved(phase..<(phase + length))
                let previous = phase < overlap ? tone.interleaved((period + phase)..<(period + phase + length)) : []
                for frame in 0..<length {
                    let position = start + offset + frame
                    // Crossfade the room tone into the original audio at each outer edge independently of the seams
                    // between repeated donor segments.
                    let mix = edge == 0 ? 1 : min(1, Double(min(position, range.count - 1 - position)) / Double(edge))
                    let seam = previous.isEmpty ? 1 : Double(phase + frame) / Double(overlap)
                    for channel in 0..<width {
                        let index = (offset + frame) * width + channel
                        let sample = frame * width + channel
                        let wet = previous.isEmpty ? fresh[sample] : previous[sample] * (1 - seam) + fresh[sample] * seam
                        values[index] = values[index] * (1 - mix) + wet * mix
                    }
                }
                offset += length
            }
        }
        return try input.replacingChannels(channels, with: audio)
    }
}

extension AnalysisWorkspace {
    func canStage(_ command: EditorCommand) -> Bool {
        if command == .reviewStagedEdits { return !stagedEdits.entries.isEmpty || !stagedEdits.receipts.isEmpty }
        guard current, !busy, let selected, let revision = source.revision, !selected.range.isEmpty else { return false }
        if command == .chooseStagedRoomTone { return selected.kind == .roomTone }
        guard !stagedEdits.entries.contains(where: { $0.findingID == selected.id && $0.revision == revision }) else { return false }
        return stagedEdit(command, finding: selected, revision: revision) != nil
    }

    func stage(_ command: EditorCommand) {
        guard canStage(command), let revision = source.revision, let selected else { return }
        if command == .chooseStagedRoomTone {
            stagedEdits.roomTone = .init(revision: revision, finding: selected, track: selected.trackID ?? track, channel: selected.channel ?? channel)
            status = "Room tone selected from \(EditorTime.string(frame: selected.range.lowerBound, rate: source.rate))."
        } else if let entry = stagedEdit(command, finding: selected, revision: revision) {
            stagedEdits.entries.append(entry)
            status = "\(entry.operation) staged."
        }
    }

    private func stagedEdit(_ command: EditorCommand, finding: AnalysisFinding, revision: UUID) -> StagedEdit? {
        let trackID = finding.trackID ?? track
        let channelID = finding.channel ?? channel
        let range = finding.range
        let action: StagedEdit.Action
        var target: String
        var clipTarget: StagedEdit.ClipTarget?
        var channels: [Int]

        if command == .stageFindingRepair {
            var attributed = finding
            attributed.trackID = trackID
            attributed.channel = channelID
            guard let repair = source.clippingTarget(for: attributed) else { return nil }
            action = .repair(repair)
            target = repair.label
            channels = [repair.channel]
            if let clip = repair.region { clipTarget = .init(region: clip.region, offset: repair.projectOffset) }
        } else if let waveform = source.waveform {
            let clip = waveform.clip
            guard range.lowerBound >= 0, range.upperBound <= clip.frameCount,
                  channelID.map({ (0..<clip.channelCount).contains($0) }) ?? true else { return nil }
            channels = channelID.map { [$0] } ?? Array(0..<clip.channelCount)
            target = channelID.map { "Channel \($0 + 1)" } ?? "All channels"
            if command == .stageFindingCut {
                guard range.count < clip.frameCount else { return nil }
                action = .cut
            } else {
                guard let tone = matchingTone(for: finding, revision: revision),
                      tone.lowerBound >= 0, tone.upperBound <= clip.frameCount,
                      let selected = try? clip.sliced(tone).selectingChannels(channels) else { return nil }
                action = .roomTone(selected)
            }
        } else if let project = source.timeline?.project, let trackID,
                  let track = project.tracks.first(where: { $0.id == trackID && !$0.locked }),
                  range.lowerBound >= 0, range.upperBound <= track.duration,
                  track.regions.contains(where: { ($0.start..<$0.end).overlaps(range) }) {
            target = track.name
            if command == .stageFindingCut {
                guard channelID == nil, range.count < project.duration else { return nil }
                action = .cut
                channels = []
            } else {
                guard let tone = matchingTone(for: finding, revision: revision),
                      let destination = sourceRegion(containing: range, in: track, project: project),
                      let donor = sourceRegion(containing: tone, in: track, project: project),
                      destination.0.channelCount == donor.0.channelCount else { return nil }
                channels = channelID.map { [$0] } ?? Array(0..<destination.0.channelCount)
                guard let selected = try? donor.0.sliced((tone.lowerBound - donor.1.offset)..<(tone.upperBound - donor.1.offset)).selectingChannels(channels) else { return nil }
                clipTarget = destination.1
                if let channelID { target += " · Channel \(channelID + 1)" }
                action = .roomTone(selected)
            }
        } else { return nil }
        return .init(findingID: finding.id, title: finding.title, revision: revision, range: range, track: trackID,
                     target: target, channels: channels, clip: clipTarget, action: action)
    }

    private func matchingTone(for finding: AnalysisFinding, revision: UUID) -> Range<Int>? {
        // Keep the donor tied to the same revision and source scope. An overlapping donor would reuse audio
        // from the passage about to be replaced.
        guard let tone = stagedEdits.roomTone, tone.revision == revision,
              tone.track == (finding.trackID ?? track), tone.channel == (finding.channel ?? channel),
              !tone.finding.range.isEmpty, !tone.finding.range.overlaps(finding.range) else { return nil }
        return tone.finding.range
    }

    private func sourceRegion(containing range: Range<Int>, in track: TimelineTrack,
                              project: TimelineProject) -> (AudioClip, StagedEdit.ClipTarget)? {
        let overlapping = track.regions.filter { ($0.start..<$0.end).overlaps(range) }
        // A repair tied to source samples needs one region covering the full passage. A gap or a
        // mix of regions has no single source mapping.
        guard overlapping.count == 1, let region = overlapping.first, region.start <= range.lowerBound, region.end >= range.upperBound,
              region.gainDB == 0, let audio = project.assets[region.asset], !StereoDownmix.needsStereoRemap(audio),
              audio.channelCount == (project.format(of: track) == .mono ? 1 : 2) else { return nil }
        let offset = region.start - region.source.lowerBound
        let sourceRange = (range.lowerBound - offset)..<(range.upperBound - offset)
        guard region.fadeInRange?.overlaps(sourceRange) != true, region.fadeOutRange?.overlaps(sourceRange) != true else { return nil }
        return (audio, .init(region: region.id, offset: offset))
    }
}
