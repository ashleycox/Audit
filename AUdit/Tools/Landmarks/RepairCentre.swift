import Foundation

/// The scan is deliberately conservative. The two samples on each side must
/// be available on the same source. Proposed repairs always start bypassed.
struct RepairCentre: Sendable {
    var threshold = -24.0
    var tolerance = 500.0
    var clicks = true
    var clipping = true

    struct Source: Sendable {
        let clip: AudioClip
        let track: String?
        let target: AnalysisClippingRepair.ClipTarget?
        let offset: Int
        let extent: Range<Int>
        let channels: [Int]
        let exclusions: [Range<Int>]
    }

    @concurrent func scan(_ inputs: [Source], range: Range<Int>, revision: UUID) async throws -> [StagedEdit] {
        guard (-100 ... -3).contains(threshold), (100...10000).contains(tolerance), clicks || clipping else {
            throw ToolFailure.problem("Choose a defect and check the impulse threshold and tolerance.")
        }
        let limit = pow(10, threshold / 20)
        var rows = [StagedEdit]()
        for input in inputs {
            let audio = input.clip, extent = input.extent
            guard extent.lowerBound >= 0, extent.upperBound <= audio.frameCount, extent.count >= 5 else { continue }
            let window = range.clamped(to: (extent.lowerBound + input.offset)..<(extent.upperBound + input.offset))
            guard !window.isEmpty else { continue }
            let first = max(extent.lowerBound + 2, window.lowerBound - input.offset)
            let last = min(extent.upperBound - 2, window.upperBound - input.offset)
            guard first < last else { continue }
            let lookahead = max(1, Int(audio.sampleRate * 0.01))
            for channel in input.channels {
                guard (0..<audio.channelCount).contains(channel) else { throw AudioEditError.invalidRange }
                let mono = try audio.selectingChannels([channel])
                let label = (input.track.map { $0 + " · " } ?? "") + "Channel " + String(channel + 1)
                var frame = first
                while frame < last {
                    try Task.checkCancellation()
                    let end = min(frame + 16384, last)
                    let origin = frame - 2
                    let data = mono.interleaved(origin..<min(extent.upperBound, end + lookahead + 2))
                    while frame < end {
                        let i = frame - origin
                        let sample = data[i]
                        let ceiling = sample < 0 ? -1.0 : audio.positiveFullScale
                        let flat = abs(sample - ceiling) <= 1e-7
                        let prediction = 0.5 * (data[i - 1] + data[i + 1])
                        let local = max(abs(data[i - 1] - data[i - 2]), abs(data[i + 2] - data[i + 1]),
                                        abs(data[i - 1] - data[i + 1]) * 0.5)
                        let impulse = clicks && abs(sample - prediction) > max(limit, tolerance / 100 * local)
                        var stop = frame + 1
                        if clipping && flat && abs(data[i - 1] - ceiling) > 1e-7 {
                            while stop < last, stop - frame <= lookahead, abs(data[stop - origin] - ceiling) <= 1e-7 {
                                stop += 1
                            }
                        } else if !impulse {
                            frame += 1
                            continue
                        }
                        let span = frame..<stop
                        frame = stop
                        guard span.count <= lookahead,
                              let context = ClippingReconstruction.context(for: span, in: extent, rate: audio.sampleRate),
                              !input.exclusions.contains(where: { $0.overlaps(context) }) else { continue }
                        var target = AnalysisClippingRepair.Target(clip: audio, region: input.target, range: span,
                            extent: extent, channel: channel, projectOffset: input.offset, label: label)
                        // A full-scale single impulse can also look like a
                        // clipped peak. Prefer clipping only with a valid fit.
                        let fitted = clipping && flat && (try? ClippingReconstruction.replacement(
                            in: audio, channel: channel, range: span, extent: extent)) != nil
                        guard fitted || (impulse && span.count == 1) else { continue }
                        target.impulse = !fitted
                        let bounds = (span.lowerBound + input.offset)..<(span.upperBound + input.offset)
                        let region = input.target.map { StagedEdit.ClipTarget(region: $0.region, offset: input.offset) }
                        rows.append(.init(findingID: UUID(), title: fitted ? "Clipped peak" : "Possible click",
                                          revision: revision, range: bounds, track: input.target?.track, target: label,
                                          channels: [channel], clip: region, action: .repair(target), included: false))
                    }
                }
            }
        }
        return rows.sorted { ($0.range.lowerBound, $0.target) < ($1.range.lowerBound, $1.target) }
    }
}

extension AnalysisClippingRepair.Target {
    /// Copy only the affected channel into the current candidate. Another
    /// accepted repair may already have changed a different channel here.
    func applying(to current: AudioClip, in interval: Range<Int>) throws -> AudioClip {
        guard interval.count == range.count, interval.lowerBound >= 0, interval.upperBound <= current.frameCount,
              (0..<current.channelCount).contains(channel), current.channelCount == clip.channelCount else {
            throw AudioEditError.invalidRange
        }
        let source = current.sliced(interval)
        if impulse {
            guard range.count == 1, extent.upperBound <= clip.frameCount,
                  let context = ClippingReconstruction.context(for: range, in: extent, rate: clip.sampleRate) else {
                throw AudioEditError.invalidRange
            }
            let samples = try clip.selectingChannels([channel]).interleaved(context)
            let value = (samples[1] + samples[3]) / 2
            guard value.isFinite else { throw AudioEditError.invalidFormat }
            return try source.processing { values, _ in values[channel] = value }
        }
        let estimate = try ClippingReconstruction.replacement(in: clip, channel: channel, range: range, extent: extent)
        return try source.replacingChannels([channel], with: estimate.selectingChannels([channel]))
    }
}

extension AnalysisSource {
    var canScanRepairs: Bool {
        guard ready else { return false }
        if let waveform { return !waveform.selectedChannels.isEmpty }
        guard let timeline, !timeline.selectedTracks.isEmpty else { return false }
        let tracks = timeline.project.tracks.filter { timeline.selectedTracks.contains($0.id) }
        return !tracks.contains(where: \.locked) && tracks.contains { !$0.regions.isEmpty }
    }

    func repairInputs() throws -> [RepairCentre.Source] {
        guard canScanRepairs else { throw ToolFailure.problem("Select audio channels or unlock the selected tracks first.") }
        if let waveform {
            return [.init(clip: waveform.clip, track: nil, target: nil, offset: 0, extent: 0..<waveform.clip.frameCount,
                          channels: waveform.selectedChannels, exclusions: [])]
        }
        guard let timeline else { throw AudioEditError.invalidRange }
        let project = timeline.project
        var inputs = [RepairCentre.Source]()
        for track in project.tracks where timeline.selectedTracks.contains(track.id) {
            for region in track.regions {
                guard let audio = project.assets[region.asset] else { throw AudioEditError.unreadableAudio }
                let offset = region.start - region.source.lowerBound
                // A source sample cannot safely be identified at a boundary
                // shared by two audible clips. Exclude their full overlap.
                let exclusions = track.regions.compactMap { other -> Range<Int>? in
                    guard other.id != region.id else { return nil }
                    let common = (other.start..<other.end).clamped(to: region.start..<region.end)
                    guard !common.isEmpty else { return nil }
                    return (common.lowerBound - offset)..<(common.upperBound - offset)
                }
                inputs.append(.init(clip: audio, track: track.name,
                                    target: .init(track: track.id, region: region.id, asset: region.asset),
                                    offset: offset, extent: region.source, channels: Array(0..<audio.channelCount),
                                    exclusions: exclusions))
            }
        }
        return inputs
    }
}

extension AnalysisWorkspace {
    /// Repeated scans keep decisions already reviewed and add new rows only.
    func scanRepairs(_ options: RepairCentre) async throws -> String {
        guard current, !busy, let revision = source.revision,
              stagedEdits.failedRevision != revision else { throw AudioEditError.invalidRange }
        let inputs = try source.repairInputs()
        let range = source.selection.isEmpty ? 0..<source.duration : source.selection
        let rows = try await options.scan(inputs, range: range, revision: revision)
        try Task.checkCancellation()
        guard current, !busy, source.revision == revision else { throw AudioEditError.invalidRange }
        struct Key: Hashable {
            let track: UUID?
            let channel: Int
            let span: Range<Int>
            init?(_ entry: StagedEdit) {
                guard case .repair(let target) = entry.action else { return nil }
                track = entry.track
                channel = target.channel
                span = entry.range
            }
        }
        var known = Set(stagedEdits.entries.filter { $0.revision == revision }.compactMap(Key.init))
        let fresh = rows.filter { row in Key(row).map { known.insert($0).inserted } == true }
        if let first = fresh.first {
            stagedEdits.entries.append(contentsOf: fresh)
            stagedEdits.selectedID = first.id
            saveReview()
        }
        return fresh.isEmpty ? "No new repair candidates." : "Added \(fresh.count) repairs, all bypassed. Choose Selected Edit to compare each one."
    }
}
