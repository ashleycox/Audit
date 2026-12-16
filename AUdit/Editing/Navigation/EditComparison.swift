import Foundation

struct EditComparison: Sendable {
    enum Source: Sendable {
        case waveform(AudioClip, channels: [Int])
        case project(TimelineProject, tracks: Set<UUID>)
    }

    struct Request: Sendable {
        let source: Source
        var selection: Range<Int>
        let ripple: Bool
        let before: Int
        let after: Int
        let unavailablePlugins: Set<PluginDescriptor>
        let measureLoudness: Bool
        let joinThreshold: Double
    }

    enum Candidate: Sendable {
        case waveform(AudioClip)
        case project(TimelineProject)

        var duration: Int {
            switch self {
            case .waveform(let clip): clip.frameCount
            case .project(let project): project.duration
            }
        }
    }

    struct Preview: Sendable {
        let audio: AudioClip
        let entry: Int
        let exit: Int

        func correspondingFrame(from frame: Int, in previous: Self) -> Int {
            // Align the audio before and after the edited region by distance to its nearest edge,
            // so switching versions preserves the listening context.
            if frame <= previous.entry { return max(0, entry - (previous.entry - frame)) }
            if frame >= previous.exit { return exit + (frame - previous.exit) }
            let offset = min(frame - previous.entry, exit - entry)
            return entry + offset
        }
    }

    struct Variant: Sendable {
        let candidate: Candidate
        let preview: Preview
        let measurements: PreviewMeasurements
        let shiftedFrames: Int
        let crossfadeFrames: Int?
        let difference: AudioClip?

        var suspect: Bool {
            let threshold = pow(10, measurements.joinThreshold / 20)
            return measurements.joins.contains { $0.differences.contains { ($0 ?? 0) >= threshold } }
        }
    }

    let original: Preview
    let cut: Variant
    let crossfade: Variant?
    let originalDuration: Int

    @concurrent static func prepare(_ request: Request) async throws -> Self {
        let interval = request.selection
        guard interval.lowerBound >= 0, !interval.isEmpty, request.before >= 0, request.after >= 0 else {
            throw AudioEditError.invalidRange
        }
        let candidate: Candidate
        var optionalCrossfade: (Candidate, Range<Int>)?
        let originalDuration: Int
        let original: Preview

        switch request.source {
        case .waveform(let source, let channels):
            guard interval.upperBound <= source.frameCount else { throw AudioEditError.invalidRange }
            originalDuration = source.frameCount
            let start = max(0, interval.lowerBound - request.before)
            let end = interval.upperBound + min(request.after, source.frameCount - interval.upperBound)
            original = .init(audio: source.sliced(start..<end), entry: interval.lowerBound - start, exit: interval.upperBound - start)
            let edited = try await ChannelEditing.edit(.deleteSelection, document: source, channels: channels, range: interval,
                                                        clipboard: nil, ripple: request.ripple)
            var plain = edited.output
            // A non-ripple comparison leaves the surrounding timeline in place. Retain source
            // markers and ranges at their original positions.
            if !request.ripple { plain.cuePoints = source.cuePoints; plain.namedRanges = source.namedRanges }
            candidate = .waveform(plain)
            let overlap = min(Int((source.sampleRate * 0.005).rounded()), interval.lowerBound, source.frameCount - interval.upperBound)
            if request.ripple, channels.count == source.channelCount, overlap >= 2 {
                let join = interval.lowerBound
                let fadeStart = join - overlap
                let combined = try AudioEffects.crossfade(plain.sliced(fadeStart..<join),
                                                          with: plain.sliced(join..<(join + overlap)), frames: overlap)
                var faded = try plain.replacing(fadeStart..<(join + overlap), with: combined)
                faded.cuePoints = plain.cuePoints.map { cue in
                    if cue.frame >= join { return cue.moved(to: cue.frame - overlap) }
                    return cue
                }.sorted { $0.frame < $1.frame }
                faded.namedRanges = plain.namedRanges.compactMap { range in
                    let outgoing = range.frames.clamped(to: 0..<join)
                    let incoming = range.frames.clamped(to: join..<plain.frameCount)
                    let shifted = (incoming.lowerBound - overlap)..<(incoming.upperBound - overlap)
                    if outgoing.isEmpty { return range.withFrames(shifted) }
                    if incoming.isEmpty { return range.withFrames(outgoing) }
                    return range.withFrames(min(outgoing.lowerBound, shifted.lowerBound)..<max(outgoing.upperBound, shifted.upperBound))
                }
                optionalCrossfade = (.waveform(faded), fadeStart..<join)
            }
        case .project(let project, let tracks):
            guard interval.upperBound <= project.duration, !tracks.isEmpty,
                  tracks.isSubset(of: Set(project.tracks.map(\.id))) else { throw AudioEditError.invalidRange }
            originalDuration = project.duration
            let start = max(0, interval.lowerBound - request.before)
            let end = interval.upperBound + min(request.after, Int.max - interval.upperBound)
            let dry = try await TimelineMixer.renderPreview(project.playbackSnapshot(omitting: request.unavailablePlugins), within: start..<end)
            original = .init(audio: dry, entry: interval.lowerBound - start, exit: interval.upperBound - start)
            var edited = project
            try edited.delete(interval, in: tracks, closeGap: request.ripple)
            candidate = .project(edited)
            if request.ripple, tracks.count == 1, let track = tracks.first,
               let join = edited.cutJoin(at: interval.lowerBound, on: track) {
                let overlap = min(join.maximumFrames, max(join.minimumFrames, Int((project.sampleRate * 0.005).rounded())))
                if let faded = edited.crossfading(join, frames: overlap), let blend = join.overlap(frames: overlap) {
                    optionalCrossfade = (.project(faded), blend)
                }
            }
        }

        let cut = try await preview(candidate, original: original, request: request, crossfade: nil)
        let crossfade: Variant?
        if let (candidate, blend) = optionalCrossfade {
            crossfade = try await preview(candidate, original: original, request: request, crossfade: blend)
        } else { crossfade = nil }
        return Self(original: original, cut: cut, crossfade: crossfade, originalDuration: originalDuration)
    }

    @concurrent private static func preview(_ candidate: Candidate, original: Preview, request: Request,
                                            crossfade: Range<Int>?) async throws -> Variant {
        let interval = request.selection
        let waveformOverlap: Int
        if case .waveform = candidate { waveformOverlap = crossfade?.count ?? 0 } else { waveformOverlap = 0 }
        let join = min(candidate.duration, interval.lowerBound - waveformOverlap)
        let finish = min(candidate.duration, request.ripple ? join : interval.upperBound)
        let start = max(0, join - request.before)
        let end = finish + min(request.after, Int.max - finish)
        let audio: AudioClip
        switch candidate {
        case .waveform(let clip):
            audio = clip.sliced(start..<min(clip.frameCount, end))
        case .project(let project):
            audio = try await TimelineMixer.renderPreview(project.playbackSnapshot(omitting: request.unavailablePlugins), within: start..<end)
        }
        let preview = Preview(audio: audio, entry: join - start, exit: finish - start)
        let joins: [Int]
        if let crossfade { joins = [crossfade.lowerBound - start, crossfade.upperBound - start] }
        else { joins = request.ripple ? [preview.entry] : [preview.entry, preview.exit] }
        let measurements = try await PreviewMeasurements.measure(original: original.audio, processed: audio,
                                                                  includeLoudness: request.measureLoudness,
                                                                  joins: joins, joinThreshold: request.joinThreshold)
        // Subtraction has a clear meaning only when both sources share
        // their clock. Never subtract time-shifted material after a cut.
        let difference: AudioClip?
        if !request.ripple, original.audio.frameCount == audio.frameCount,
           original.audio.channelCount == audio.channelCount, audio.frameCount > 0 {
            difference = try original.audio.processing { block, offset in
                let frames = block.count / audio.channelCount
                let changed = audio.interleaved(offset..<(offset + frames))
                for index in block.indices { block[index] -= changed[index] }
            }
        } else { difference = nil }
        return Variant(candidate: candidate, preview: preview, measurements: measurements,
                       shiftedFrames: request.ripple ? interval.count + waveformOverlap : 0, crossfadeFrames: crossfade?.count, difference: difference)
    }
}

extension EditComparison {
    /// Saved ranges, successive marker pairs and reviewed nudges identify
    /// candidate cuts without scanning every possible pair of samples.
    static func candidates(in source: Source, including local: [Range<Int>]) -> [Range<Int>] {
        let marks: [Int]
        let named: [TimelineNamedRange]
        let end: Int
        switch source {
        case .waveform(let clip, _):
            marks = clip.cueFrames
            named = clip.namedRanges
            end = clip.frameCount
        case .project(let project, let tracks):
            marks = project.cues(in: project.tracks.filter { tracks.contains($0.id) }).map(\.frame).sorted()
            named = project.namedRanges
            end = project.duration
        }
        var unique = Set(named.map(\.frames))
        unique.formUnion(local)
        for (start, finish) in zip(marks, marks.dropFirst()) where start < finish { unique.insert(start..<finish) }
        return unique.filter { $0.lowerBound >= 0 && $0.upperBound <= end && !$0.isEmpty && $0.count < end }.sorted {
            ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound)
        }
    }

    @concurrent static func suspect(_ request: Request, nearby: [Range<Int>], forward: Bool,
                                    crossfade: Bool) async throws -> Range<Int>? {
        let candidates = candidates(in: request.source, including: nearby + [request.selection])
        guard let index = candidates.firstIndex(of: request.selection) else { return nil }
        for offset in 1..<candidates.count {
            try Task.checkCancellation()
            let next = (index + candidates.count + (forward ? offset : -offset)) % candidates.count
            var query = request
            query.selection = candidates[next]
            let comparison = try await prepare(query)
            let variant = crossfade ? comparison.crossfade ?? comparison.cut : comparison.cut
            if variant.suspect { return query.selection }
        }
        return nil
    }
}
