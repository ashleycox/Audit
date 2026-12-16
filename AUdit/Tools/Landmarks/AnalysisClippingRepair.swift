import Foundation

struct AnalysisClippingRepair: Identifiable, Sendable {
    struct ClipTarget: Sendable {
        let track: UUID
        let region: UUID
        let asset: UUID
    }

    struct Target: Sendable {
        let clip: AudioClip
        let region: ClipTarget?
        let range: Range<Int>
        let extent: Range<Int>
        let channel: Int
        let projectOffset: Int
        let label: String
        var impulse = false
    }

    let id = UUID()
    let revision: UUID
    let target: Target
    let replacement: AudioClip
    let original: AudioClip
    let repaired: AudioClip
    let previewStart: Int

    @concurrent static func prepare(_ target: Target, revision: UUID, leadIn: Double, leadOut: Double) async throws -> Self {
        try Task.checkCancellation()
        let clip = target.clip
        let replacement = try ClippingReconstruction.replacement(in: clip, channel: target.channel, range: target.range, extent: target.extent)
        let updated = try clip.replacing(target.range, with: replacement)
        let from = target.range.lowerBound - min(target.range.lowerBound - target.extent.lowerBound, Int((leadIn * clip.sampleRate).rounded()))
        let end = target.range.upperBound + min(target.extent.upperBound - target.range.upperBound, Int((leadOut * clip.sampleRate).rounded()))
        // Keep the listening context in the same contributing source extent as the clipped samples. A project
        // audition must stay inside the clip that supplied the finding.
        let range = from..<end
        let before = try clip.sliced(range).selectingChannels([target.channel])
        let after = try updated.sliced(range).selectingChannels([target.channel])
        let peak = try TruePeakAnalysis.measure(before, range: 0..<before.frameCount) + TruePeakAnalysis.measure(after, range: 0..<after.frameCount)
        // Use the same gain in both auditions so the rebuilt peaks have room and
        // an A/B comparison does not introduce an unrelated level difference.
        let attenuation = min(0, -1 - (peak.compactMap(\.decibels).max() ?? 0))
        return Self(revision: revision, target: target, replacement: replacement,
                    original: try AudioEffects.gain(before, decibels: attenuation),
                    repaired: try AudioEffects.gain(after, decibels: attenuation), previewStart: from + target.projectOffset)
    }

    func replacing(in clip: AudioClip) throws -> AudioClip {
        // The proposed repair describes samples from one source revision. Reject it if the
        // underlying audio has been replaced.
        guard clip.sampleIdentity == target.clip.sampleIdentity else { throw ToolFailure.problem("The source changed. Find the clipping again before applying a repair.") }
        var replacement = self.replacement
        replacement.cuePoints = clip.sliced(target.range).cuePoints
        return try clip.replacing(target.range, with: replacement)
    }
}

extension AnalysisSource {
    func clippingTarget(for finding: AnalysisFinding) -> AnalysisClippingRepair.Target? {
        guard ready, finding.kind == .overload, let channel = finding.channel else { return nil }
        if let waveform {
            let extent = 0..<waveform.clip.frameCount
            guard (0..<waveform.clip.channelCount).contains(channel),
                  ClippingReconstruction.context(for: finding.range, in: extent, rate: waveform.clip.sampleRate) != nil else { return nil }
            return .init(clip: waveform.clip, region: nil, range: finding.range, extent: extent, channel: channel,
                         projectOffset: 0, label: "Channel \((channel + 1).formatted())")
        }
        guard let timeline, let id = finding.trackID,
              let track = timeline.project.tracks.first(where: { $0.id == id }), !track.locked,
              track.gainDB == 0, track.pan == 0, track.depth == 0, track.inserts.allSatisfy(\.bypassed),
              let context = ClippingReconstruction.context(for: finding.range, in: 0..<track.duration, rate: timeline.rate) else { return nil }
        // Require the entire reconstruction context to come from one dry, unfaded region. A mixed or
        // processed run does not give the repair an unambiguous source sample to replace.
        let candidates = track.regions.filter { ($0.start..<$0.end).overlaps(context) }
        guard candidates.count == 1, let region = candidates.first,
              context.clamped(to: region.start..<region.end) == context, region.gainDB == 0,
              let clip = timeline.project.assets[region.asset], (0..<clip.channelCount).contains(channel),
              clip.channelCount == (timeline.project.format(of: track) == .mono ? 1 : 2), !StereoDownmix.needsStereoRemap(clip) else { return nil }
        let offset = region.start - region.source.lowerBound
        // Fades and the reconstruction use source-frame coordinates, while a finding uses project frames.
        // Offset the entire context so fades just outside the clipped run also prevent an unsafe repair.
        let clipContext = (context.lowerBound - offset)..<(context.upperBound - offset)
        guard region.fadeInRange?.overlaps(clipContext) != true, region.fadeOutRange?.overlaps(clipContext) != true else { return nil }
        let range = (finding.range.lowerBound - offset)..<(finding.range.upperBound - offset)
        return .init(clip: clip, region: .init(track: id, region: region.id, asset: region.asset), range: range, extent: region.source,
                     channel: channel, projectOffset: offset, label: "\(track.name) · \(region.name) · Channel \((channel + 1).formatted())")
    }

    func applyClippingRepair(_ repair: AnalysisClippingRepair) throws {
        guard ready, revision == repair.revision else { throw ToolFailure.problem("The source changed. Find the clipping again before applying a repair.") }
        let title = "Repair Clipping"
        if let region = repair.target.region, let timeline {
            var project = timeline.project
            guard let trackIndex = project.tracks.firstIndex(where: { $0.id == region.track && !$0.locked }),
                  let regionIndex = project.tracks[trackIndex].regions.firstIndex(where: { $0.id == region.region && $0.asset == region.asset }),
                  let current = project.assets[region.asset] else { throw AudioEditError.invalidRange }
            // Keep shared source media intact. Copy the repaired audio under a fresh asset ID and redirect only
            // the recorded clip occurrence.
            let asset = UUID()
            project.assets[asset] = try repair.replacing(in: current)
            project.tracks[trackIndex].regions[regionIndex].asset = asset
            guard timeline.commit(project, action: title) else { throw ToolFailure.problem(timeline.errorMessage ?? "The repair could not be applied.") }
        } else if let waveform, repair.target.region == nil {
            let updated = try repair.replacing(in: waveform.clip)
            waveform.change(to: updated, playhead: waveform.audiblePosition, selected: waveform.selection, name: title)
        } else { throw AudioEditError.invalidRange }
    }
}

extension AnalysisWorkspace {
    func canRepairClipping(_ finding: AnalysisFinding? = nil) -> Bool {
        guard current, !busy, clippingRepair == nil, let finding = finding ?? selected else { return false }
        // The caller can retain a previously selected finding. Recheck
        // both the ID and the bounds before touching its source samples.
        guard results.rows.contains(finding), stage == .rendered || source.waveform?.clip.rack == nil else { return false }
        return source.clippingTarget(for: finding) != nil
    }

    func prepareClippingRepair(_ finding: AnalysisFinding) {
        guard canRepairClipping(finding), let target = source.clippingTarget(for: finding), let revision = source.revision else { return }
        let leadIn = preference("analysis.leadIn", default: 0.3, range: 0...10)
        let leadOut = preference("analysis.leadOut", default: 0.3, range: 0...10)
        if visible.contains(where: { $0.id == finding.id }) { selectedID = finding.id }
        stopPreview()
        work("Preparing clipping repair") { [self] in
            let repair = try await AnalysisClippingRepair.prepare(target, revision: revision, leadIn: leadIn, leadOut: leadOut)
            try validateOperation()
            clippingRepair = repair
            status = "Clipping repair ready for review."
        }
    }

    func auditionClippingRepair(_ repair: AnalysisClippingRepair, original: Bool) {
        guard current, !busy, clippingRepair?.id == repair.id else { return }
        let clip = original ? repair.original : repair.repaired
        do {
            // Playback begins at frame zero of the prepared excerpt. Supply its document origin to keep the
            // analysis position aligned with the finding during either audition.
            try startAnalysisPlayback(clip, range: 0..<clip.frameCount, origin: repair.previewStart,
                                      sequence: nil, message: original ? "Playing original" : "Previewing repair")
        } catch { status = error.localizedDescription }
    }

    func applyClippingRepair(_ repair: AnalysisClippingRepair) {
        guard current, !busy, clippingRepair?.id == repair.id else { return }
        stopPreview()
        do {
            let candidates = selectedID.map(pendingAfter) ?? []
            try source.applyClippingRepair(repair)
            clippingRepair = nil
            synchronize()
            resumeReview(candidates, message: "Applied clipping repair.")
        } catch { status = error.localizedDescription }
    }

    func dismissClippingRepair() {
        if clippingRepair != nil { stopPreview() }
        clippingRepair = nil
    }
}
