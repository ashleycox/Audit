import Foundation

struct TimelineCrossfadeDraft: Hashable {
    let join: TimelineCutJoin
    let revision: UUID
    let trackName: String
    var initialFrames: Int? = nil
}

extension TimelineSession {
    func crossfadeTarget(at frame: Int, on trackID: UUID? = nil) -> TimelineCrossfadeDraft? {
        guard clipPlacementAvailable, passageChannel == .both, selectedTracks.count == 1,
              let track = selectedTrack, trackID == nil || trackID == track.id,
              let join = project.cutJoin(at: frame, on: track.id) else { return nil }
        // Carry the source project revision into the draft so preview and apply can reject an edit
        // made stale by another change.
        return TimelineCrossfadeDraft(join: join, revision: revision, trackName: trackNames[track])
    }

    func directCrossfadeTargets(on track: TimelineTrack) -> [TimelineCrossfadeDraft] {
        guard clipPlacementAvailable, passageChannel == .both, selectedTracks == [track.id], !track.locked else { return [] }
        var frames = Set([currentPosition()])
        if let clip = track.regions.first(where: { $0.id == selectedRegion }) {
            frames.insert(clip.start)
            frames.insert(clip.end)
        }
        return frames.sorted().compactMap { crossfadeTarget(at: $0, on: track.id) }
    }

    @discardableResult func openCrossfade(at frame: Int, on trackID: UUID? = nil, initialFrames: Int? = nil) -> Bool {
        guard var target = crossfadeTarget(at: frame, on: trackID),
              initialFrames.map({ target.join.overlap(frames: $0) != nil }) ?? true else { return false }
        target.initialFrames = initialFrames
        crossfadePreviewError = nil
        trackDialog = .crossfade(target)
        return true
    }

    func canApplyCrossfade(_ draft: TimelineCrossfadeDraft) -> Bool {
        editingAvailable && !captureStarting && revision == draft.revision && passageChannel == .both
            && selectedTracks == [draft.join.trackID] && trackDialog == .crossfade(draft)
    }

    func canPreviewCrossfade(_ draft: TimelineCrossfadeDraft) -> Bool {
        canApplyCrossfade(draft) && project.audibleTracks.contains { $0.id == draft.join.trackID }
    }

    func previewCrossfade(_ draft: TimelineCrossfadeDraft, frames: Int, equalPower: Bool = false) {
        guard canPreviewCrossfade(draft), let edited = project.crossfading(draft.join, frames: frames, equalPower: equalPower),
              let overlap = draft.join.overlap(frames: frames) else { return }
        crossfadePreviewError = nil
        playEditPreview(.previewCrossfade(edited), around: overlap)
    }

    func stopCrossfadePreview() {
        if previewingCrossfade { halt() }
    }

    func applyCrossfade(_ draft: TimelineCrossfadeDraft, frames: Int, equalPower: Bool = false) -> Bool {
        guard canApplyCrossfade(draft), let edited = project.crossfading(draft.join, frames: frames, equalPower: equalPower) else { return false }
        return commit(edited, action: "Crossfade at Cut")
    }
}
