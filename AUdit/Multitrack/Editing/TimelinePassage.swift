import Foundation

/// A fixed set of tracks, frames and channels shared by Preview and Apply.
struct TimelinePassage: Sendable {
    let project: TimelineProject
    let trackIDs: Set<UUID>
    let range: Range<Int>
    let channel: StereoEditTarget

    var tracks: [TimelineTrack] {
        project.tracks.filter { track in
            trackIDs.contains(track.id) && track.regions.contains { range.overlaps($0.start..<$0.end) }
        }
    }

    func channelIndices(on track: TimelineTrack) throws -> [Int] {
        let count = project.format(of: track) == .mono ? 1 : 2
        if let index = channel.index {
            guard count == 2 else { throw AudioEditError.incompatibleFormat }
            return [index]
        }
        return Array(0..<count)
    }

    func sharedDrySamples(_ track: TimelineTrack, within interval: Range<Int>) throws -> AudioClip? {
        let channels = project.format(of: track) == .mono ? 1 : 2
        let regions = track.regions.compactMap { $0.intersecting(interval) }.sorted { $0.start < $1.start }
        // Plain, disjoint regions retain their original precision and sparse gaps. A mix is
        // needed where regions overlap or apply gain, fades, or a different channel layout.
        var cursor = interval.lowerBound, spans: [AudioClip] = []
        for region in regions {
            try Task.checkCancellation()
            // Reuse the original samples only for gain-neutral, nonoverlapping regions with the
            // requested channel layout. Other cases need the passage renderer.
            guard cursor <= region.start, region.gainDB == 0, let asset = project.assets[region.asset], asset.channelCount == channels,
                  !StereoDownmix.needsStereoRemap(asset),
                  region.fadeInRange?.overlaps(region.source) != true,
                  region.fadeOutRange?.overlaps(region.source) != true else { return nil }
            if region.start > cursor {
                spans.append(try AudioClip.silence(frames: region.start - cursor, sampleRate: project.sampleRate, channels: channels))
            }
            spans.append(asset.sliced(region.source))
            cursor = region.end
        }
        if cursor < interval.upperBound {
            spans.append(try AudioClip.silence(frames: interval.upperBound - cursor, sampleRate: project.sampleRate, channels: channels))
        }
        return try AudioClip.joining(spans, sampleRate: project.sampleRate, channels: channels)
    }

    @concurrent func dry(_ track: TimelineTrack, within interval: Range<Int>) async throws -> AudioClip {
        if let shared = try sharedDrySamples(track, within: interval) { return shared }
        return try await mixedDrySamples(track, within: interval)
    }

    @concurrent func mixedDrySamples(_ track: TimelineTrack, within interval: Range<Int>) async throws -> AudioClip {
        let channels = project.format(of: track) == .mono ? 1 : 2
        let bed = try AudioClip.silence(frames: interval.count, sampleRate: project.sampleRate, channels: channels)
        return try bed.processing { samples, offset in
            let start = interval.lowerBound + offset
            let block = start..<(start + samples.count / channels)
            let stereo = try TimelineMixer.drySamples(track, in: project, within: block)
            samples = channels == 2 ? stereo : stride(from: 0, to: stereo.count, by: 2).map { stereo[$0] }
        }
    }

    @concurrent func applying(name: String, transform: @Sendable (AudioClip) async throws -> AudioClip) async throws -> (project: TimelineProject, selected: Range<Int>) {
        let affected = tracks
        guard !affected.isEmpty, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= project.duration,
              !project.tracks.contains(where: { trackIDs.contains($0.id) && $0.locked }) else {
            throw TimelineFailure.invalid("Choose an audio passage on unlocked tracks.")
        }
        var next = project, longest = 0
        for track in affected {
            try Task.checkCancellation()
            let input = try await dry(track, within: range)
            let indices = try channelIndices(on: track)
            let result = try await transform(input.selectingChannels(indices))
            guard result.channelCount == indices.count, result.sampleRate == project.sampleRate else {
                throw AudioEditError.incompatibleFormat
            }
            longest = max(longest, result.frameCount)
            var replacedRange = range
            var replacement = result
            if indices.count < input.channelCount {
                var bed = input
                if result.frameCount != range.count && track.duration > range.upperBound {
                    replacedRange = range.lowerBound..<track.duration
                    bed = try await dry(track, within: replacedRange)
                }
                replacement = try ChannelEditing.replacing(in: bed, channels: indices, range: 0..<range.count, with: result)
            }
            try next.replacePassage(replacedRange, on: track.id, with: replacement, name: name)
        }
        try Task.checkCancellation()
        try next.validate()
        guard longest <= Int.max - range.lowerBound else { throw AudioEditError.invalidRange }
        return (next, range.lowerBound..<(range.lowerBound + longest))
    }

    @concurrent func preview(inContext: Bool, original: Bool, name: String,
                             options: EffectPreviewOptions = EffectPreviewOptions(), playhead: Int = 0,
                             transform: @Sendable (AudioClip) async throws -> AudioClip) async throws -> AudioClip {
        let processed = original ? (project: project, selected: range) : try await applying(name: name, transform: transform)
        var candidate = processed.project
        let portion = options.outputRange(input: range.count, output: processed.selected.count, rate: project.sampleRate, playhead: playhead)
        let start = processed.selected.lowerBound + portion.lowerBound
        let end = min(candidate.duration, processed.selected.lowerBound + portion.upperBound)
        guard start < end else { throw TimelineFailure.invalid("The processed passage contains no audio to preview.") }
        if !inContext {
            candidate = candidate.trackMix(trackIDs, honourAudibility: false)
            for index in candidate.tracks.indices {
                // Isolate the edited samples before any rack, panning or depth can crossfeed another channel.
                candidate.tracks[index].inserts = []
                candidate.tracks[index].gainDB = 0
                candidate.tracks[index].pan = 0
                candidate.tracks[index].depth = 0
            }
        }
        let finish = min(end, candidate.duration)
        guard finish > start else { throw TimelineFailure.invalid("The processed passage contains no audio to preview.") }
        let mix = try await TimelineMixer.render(candidate, within: start..<finish)
        guard !inContext, let side = channel.index else { return mix }
        return try await ChannelEditing.audition(mix.selectingChannels([side]), channels: [side], sourceCount: 2)
    }
}

private extension TimelineProject {
    mutating func replacePassage(_ range: Range<Int>, on id: UUID, with audio: AudioClip, name: String) throws {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { throw AudioEditError.invalidRange }
        let difference = audio.frameCount - range.count
        let end = max(tracks[index].duration, range.upperBound)
        guard difference <= Int.max - end else { throw AudioEditError.invalidRange }
        let retained = tracks[index].retainedEnd
        try delete(range, in: [id], closeGap: false)
        for i in tracks[index].regions.indices where tracks[index].regions[i].start >= range.upperBound {
            tracks[index].regions[i].start += difference
        }
        tracks[index].retainedEnd = retained >= range.upperBound ? retained + difference : min(retained, range.lowerBound + audio.frameCount)
        if audio.frameCount > 0 {
            let asset = UUID()
            assets[asset] = audio
            tracks[index].regions.append(TimelineRegion(asset: asset, name: name, start: range.lowerBound, source: 0..<audio.frameCount))
        }
    }
}
