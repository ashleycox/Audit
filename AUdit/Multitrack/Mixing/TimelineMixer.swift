import Accelerate
import Foundation

enum TimelineMixer {
    @concurrent static func renderPreview(_ project: TimelineProject, within window: Range<Int>) async throws -> AudioClip {
        if !window.isEmpty, project.duration > 0 {
            if let stream = try await TimelineForwardPlayback.prepare(project, metering: false) {
                defer { stream.cancel() }
                // Preview with the stateful path when the project needs it. Disable meter gathering
                // for this offline render.
                return try await stream.render(at: project.sampleRate, within: window, allowShortRead: true)
            }
            let audible = window.clamped(to: 0..<project.duration)
            if !audible.isEmpty { return try await render(project, within: audible) }
        }
        return try AudioClip.silence(frames: 0, sampleRate: project.sampleRate, channels: 2)
    }

    @concurrent static func render(_ project: TimelineProject, within requested: Range<Int>? = nil) async throws -> AudioClip {
        // A plain file split into tracks must still be able to save its full PCM
        // precision. Device playback and effects use Float32, source media uses Float64.
        let tracks = project.audibleTracks
        // A neutral master can qualify for a shortcut that avoids unnecessary mix processing. The
        // remaining checks ensure the track audio is also safe to reuse.
        if !project.automatedMix, project.masterGainDB == 0, project.masterInserts.allSatisfy(\.bypassed),
           tracks.allSatisfy({ track in
               track.gainDB == 0 && track.depth == 0 && track.inserts.allSatisfy(\.bypassed)
                   && (track.pan == 0 || (abs(track.pan) == 1 && project.format(of: track) == .mono))
           }) {
            try project.validate()
            let duration = project.duration
            let range = requested ?? 0..<duration
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= duration else {
                throw TimelineFailure.invalid("Choose a nonempty timeline range.")
            }
            let indexedTracks = tracks.map { ($0, TimelineRegionIndex($0.regions)) }
            let silence = try AudioClip.silence(frames: range.count, sampleRate: project.sampleRate, channels: 2)
            var audio = try silence.processing { output, start in
                let lower = range.lowerBound + start
                // The output spool is local to the requested excerpt. Translate each block to
                // project frames before looking up overlapping regions.
                let absolute = lower..<(lower + output.count / 2)
                for (track, index) in indexedTracks {
                    let regions = index.overlapping(absolute)
                    guard !regions.isEmpty else { continue }
                    let dry = try drySamples(track, in: project, within: absolute, regions: regions)
                    output.withUnsafeMutableBufferPointer { sum in
                        dry.withUnsafeBufferPointer { samples in
                            let input = samples.baseAddress!, destination = sum.baseAddress!
                            if track.pan == 0 {
                                vDSP_vaddD(input, 1, destination, 1, destination, 1, vDSP_Length(sum.count))
                            } else {
                                let side = track.pan == 1 ? 1 : 0
                                vDSP_vaddD(input + side, 2, destination + side, 2, destination + side, 2, vDSP_Length(absolute.count))
                            }
                        }
                    }
                }
            }
            audio.cuePoints = project.mixCues.compactMap { cue in
                guard range.contains(cue.frame) || (cue.frame == range.upperBound && range.upperBound == duration) else { return nil }
                return cue.moved(to: cue.frame - range.lowerBound)
            }
            return audio
        }
        try project.validate()
        let duration = project.duration
        guard duration > 0 else { throw TimelineFailure.invalid("Add audio to the project before playing or exporting it.") }
        if let requested, requested.isEmpty || requested.lowerBound < 0 || requested.upperBound > duration {
            throw TimelineFailure.invalid("Choose a nonempty timeline range.")
        }
        let start = requested?.lowerBound ?? 0
        var audio: AudioClip
        if let stream = try await TimelineForwardPlayback.prepare(project, metering: false) {
            defer { stream.cancel() }
            audio = try await stream.render(at: project.sampleRate, within: requested)
        } else {
            let source = try await TimelinePlaybackSource.prepare(project)
            let range = requested ?? 0..<source.frameCount
            audio = try AudioClip.make(frames: range.count, sampleRate: project.sampleRate, channels: 2) { block in
                try source.planes(within: (start + block.lowerBound)..<(start + block.upperBound), metering: false).audio
            }
        }
        let end = requested?.upperBound ?? duration
        audio.cuePoints = project.mixCues.compactMap { cue in
            guard cue.frame >= start, cue.frame < end || (cue.frame == end && end == duration) else { return nil }
            return cue.moved(to: cue.frame - start)
        }
        return audio
    }

    static func process(_ clip: AudioClip, inserts: [PluginInsert], owner: String) async throws -> AudioClip {
        try await PluginRenderer.render(clip, inserts: inserts, includeTails: true, owner: owner)
    }

    static func renderTrack(_ track: TimelineTrack, in project: TimelineProject, within interval: Range<Int>, regions: [TimelineRegion]? = nil) throws -> [[Float]] {
        let samples = try drySamples(track, in: project, within: interval, regions: regions)
        return samples.withUnsafeBufferPointer { interleaved in
            [0, 1].map { channel in
                var plane = [Float](repeating: 0, count: interval.count)
                if let base = interleaved.baseAddress, !interval.isEmpty {
                    vDSP_vdpsp(base + channel, 2, &plane, 1, vDSP_Length(interval.count))
                }
                return plane
            }
        }
    }

    /// A stereo interleaved block before inserts, position, or gain. Repeated and
    /// overlapping regions share their source media and apply their own fade curves.
    static func drySamples(_ track: TimelineTrack, in project: TimelineProject, within interval: Range<Int>, regions: [TimelineRegion]? = nil) throws -> [Double] {
        guard interval.count <= Int.max / 2 else { throw AudioEditError.invalidFormat }
        var result = [Double](repeating: 0, count: interval.count * 2)
        for region in regions ?? track.regions {
            guard let asset = project.assets[region.asset] else { throw TimelineFailure.invalid("A timeline source is missing.") }
            let lower = max(region.start, interval.lowerBound)
            let end = min(region.end, interval.upperBound)
            guard lower < end else { continue }
            let attack = region.fadeInRange, release = region.fadeOutRange
            var gain = pow(10, region.gainDB / 20)
            let labels = asset.channelCount >= 2 ? StereoDownmix.labels(asset) : nil
            let routing = try StereoDownmix(channels: asset.channelCount, labels: labels)
            var frame = lower
            while frame < end {
                try Task.checkCancellation()
                let count = min(16384, end - frame)
                // Translate a timeline frame through the region's source offset. Multiple regions
                // can read different portions of the same retained recording.
                let source = region.source.lowerBound + (frame - region.start)
                let samples = asset.interleaved(source..<(source + count))
                let channels = asset.channelCount
                let sourceRange = source..<(source + count)
                // Use a vectorized multiply-add when the source span needs neither a fade
                // calculation nor channel remapping.
                let flat = attack?.overlaps(sourceRange) != true && release?.overlaps(sourceRange) != true
                let stereo = channels == 2 && track.format != .mono
                    && routing.weights[0] == (1, 0) && routing.weights[1] == (0, 1)
                if flat && (channels == 1 || stereo) {
                    let offset = (frame - interval.lowerBound) * 2
                    result.withUnsafeMutableBufferPointer { destination in
                        let first = destination.baseAddress! + offset
                        if channels == 2 {
                            vDSP_vsmaD(samples, 1, &gain, first, 1, first, 1, vDSP_Length(count * 2))
                        } else {
                            vDSP_vsmaD(samples, 1, &gain, first, 2, first, 2, vDSP_Length(count))
                            vDSP_vsmaD(samples, 1, &gain, first + 1, 2, first + 1, 2, vDSP_Length(count))
                        }
                    }
                    frame += count
                    continue
                }
                for index in 0..<count {
                    let position = source + index
                    var level = gain
                    if let attack, attack.contains(position) {
                        let progress = Double(position - attack.lowerBound) / Double(max(1, attack.count - 1))
                        level *= (region.fadeInShape ?? .linear).amplitude(progress)
                    }
                    if let release, release.contains(position) {
                        let progress = Double(release.upperBound - position - 1) / Double(max(1, release.count - 1))
                        level *= (region.fadeOutShape ?? .linear).amplitude(progress)
                    }
                    let offset = index * channels
                    var left = samples[offset], right = left
                    if channels > 1 {
                        (left, right) = routing.mix(samples, at: offset)
                        if track.format == .mono {
                            left = labels == nil ? samples[offset..<(offset + channels)].reduce(0, +) / Double(channels) : (left + right) / 2
                            right = left
                        }
                    }
                    let destination = (frame - interval.lowerBound + index) * 2
                    result[destination] += left * level
                    result[destination + 1] += right * level
                }
                frame += count
            }
        }
        return result
    }
}

extension TimelineProject {
    var mixCues: [AudioClip.Cue] { cues(in: audibleTracks) }

    func cues(in tracks: [TimelineTrack]) -> [AudioClip.Cue] {
        let end = duration
        return projectCues.filter { (0...end).contains($0.frame) } + tracks.flatMap { track in
            track.regions.flatMap { region -> [AudioClip.Cue] in
                guard let asset = assets[region.asset] else { return [] }
                return asset.cuePoints.compactMap { cue in
                    guard region.source.contains(cue.frame) || (cue.frame == asset.frameCount && cue.frame == region.source.upperBound) else { return nil }
                    return cue.moved(to: region.start + (cue.frame - region.source.lowerBound))
                }
            }
        }
    }
}
