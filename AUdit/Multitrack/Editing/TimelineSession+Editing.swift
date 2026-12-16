import Foundation

extension TimelineSession {
    var closesGapAfterDelete: Bool { defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true }

    func targets(all: Bool) -> Set<UUID> {
        all ? Set(project.tracks.map(\.id)) : selectedTracks
    }

    func copyRange(all: Bool, removing: Bool) {
        guard editingAvailable, all || passageChannel == .both, !selection.isEmpty else { return }
        let ids = targets(all: all)
        let tracks = project.tracks.filter { ids.contains($0.id) }
        guard !tracks.isEmpty else { return }
        let selected = selection
        let cut = tracks.map { track in
            track.regions.compactMap { $0.intersecting(selected, offset: -selected.lowerBound) }
        }
        let mediaIDs = Set(cut.flatMap { $0 }.map(\.asset))
        var contents = TimelineClipboard(tracks: cut, media: project.assets.filter { mediaIDs.contains($0.key) },
                                         frames: selected.count, rate: rate, formats: tracks.map { track in
            if track.format == nil && track.regions.contains(where: { (project.assets[$0.asset]?.channelCount ?? 0) > 2 }) { return nil }
            return project.format(of: track)
        })
        // Copy project-wide metadata only when the copied passage includes every track. Track
        // subsets carry their own media and markers.
        if project.tracks.allSatisfy({ ids.contains($0.id) }) {
            let reachesEnd = selected.upperBound == duration
            contents.projectCues = project.projectCues.compactMap { cue in
                guard selected.contains(cue.frame) || (reachesEnd && cue.frame == selected.upperBound) else { return nil }
                return cue.moved(to: cue.frame - selected.lowerBound)
            }
        }
        let referenceFormat = tracks.count == 1 ? project.format(of: tracks[0]) : nil
        if removing && !deleteRange(all: all, action: "Cut") { return }
        let clipboard = AudioClipboard.shared
        guard let referenceFormat else {
            clipboard.replace(with: nil, timeline: contents)
            return
        }
        let track = TimelineTrack(name: tracks[0].name, regions: cut[0], retainedEnd: contents.frames, format: referenceFormat)
        let snapshot = TimelineProject(sampleRate: rate, tracks: [track], assets: contents.media, projectCues: contents.projectCues)
        let range = 0..<contents.frames
        let passage = TimelinePassage(project: snapshot, trackIDs: [track.id], range: range, channel: .both)
        let cues = snapshot.cues(in: [track])
        do {
            if var shared = try passage.sharedDrySamples(track, within: range) {
                shared.cuePoints = cues
                clipboard.replace(with: shared, timeline: contents)
            } else {
                let copiedRevision = revision
                clipboard.prepare(contents) {
                    var mixed = try await passage.mixedDrySamples(track, within: range)
                    mixed.cuePoints = cues
                    return mixed
                } onFailure: { [weak self] error in
                    guard self?.revision == copiedRevision else { return }
                    self?.errorMessage = error.localizedDescription
                }
            }
        } catch {
            clipboard.replace(with: nil, timeline: contents)
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func deleteRange(all: Bool, action: String, silence: Bool = false) -> Bool {
        guard editingAvailable, all || passageChannel == .both, !selection.isEmpty else { return false }
        let ids = targets(all: all)
        guard !ids.isEmpty else { return false }
        var next = project
        do {
            let start = selection.lowerBound
            let ripple = !silence && closesGapAfterDelete
            let state = speechState
            try next.delete(selection, in: ids, closeGap: ripple)
            let previous = selection, head = position
            guard commit(next, action: action) else { return false }
            let join = min(start, duration)
            finishEdit(silence ? .effect : .deletion, previous: previous, head: head, result: join..<join,
                       cursor: join, changed: ripple ? nil : previous)
            if !silence { speech.didDelete(state: state, frames: previous.count, ripple: ripple) }
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    var canPaste: Bool {
        guard passageChannel == .both, !selectedTracks.isEmpty || project.tracks.isEmpty,
              !project.tracks.contains(where: { selectedTracks.contains($0.id) && $0.locked }) else { return false }
        let reference = AudioClipboard.shared.reference
        if reference.timeline?.rate == rate { return true }
        return (reference.audio?.frameCount ?? 0) > 0
    }

    func pasteRange(at start: Int) {
        guard editingAvailable, canPaste, (0...duration).contains(start) else { return }
        let reference = AudioClipboard.shared.reference, ids = selectedTracks
        if let contents = reference.timeline, contents.rate == rate {
            paste(contents, at: start, on: ids)
        } else if let audio = reference.audio {
            if audio.sampleRate == rate {
                paste(TimelineClipboard(audio: audio), at: start, on: ids, newAudio: true)
                return
            }
            // Keep listening during conversion. Place the audio at the frame
            // captured by the command even if the playhead has moved on.
            let targetRate = rate, revision = self.revision
            busy = true
            operation = WorkingFolders.task(in: defaults) { [weak self] in
                defer { self?.busy = false; self?.operation = nil }
                do {
                    let contents = try await TimelineClipboard.converting(audio, to: targetRate)
                    try Task.checkCancellation()
                    guard let self, self.revision == revision, documentAllowsEdits() else { return }
                    paste(contents, at: start, on: ids, newAudio: true)
                } catch is CancellationError {} catch { self?.errorMessage = error.localizedDescription }
            }
        }
    }

    private func paste(_ contents: TimelineClipboard, at start: Int, on ids: Set<UUID>, newAudio: Bool = false) {
        let group = UUID()
        var next = project
        guard (0...duration).contains(start), start <= Int.max - contents.frames else { return }
        let targets = next.tracks.indices.filter { ids.contains(next.tracks[$0].id) }
        guard !targets.contains(where: { next.tracks[$0].locked }) else { errorMessage = "Unlock the destination tracks before pasting."; return }
        // A clipboard asset can share an ID with a different revision already present in the
        // destination. Keep that destination asset and assign the imported version a new ID.
        var remapped = [UUID: UUID]()
        for (id, audio) in contents.media {
            if let existing = next.assets[id] {
                guard existing.sampleIdentity != audio.sampleIdentity || existing.cuePoints != audio.cuePoints ||
                        existing.sourceFormat != audio.sourceFormat else { continue }
                let newID = UUID()
                remapped[id] = newID
                next.assets[newID] = audio
            } else { next.assets[id] = audio }
        }
        for (offset, clips) in contents.tracks.enumerated() {
            let index: Int
            if offset < targets.count { index = targets[offset] }
            else {
                index = next.tracks.endIndex
                let format: TrackFormat?
                if let formats = contents.formats, formats.indices.contains(offset) { format = formats[offset] }
                else {
                    let channels = clips.compactMap { contents.media[$0.asset]?.channelCount }.max() ?? 2
                    format = channels == 1 ? .mono : (channels == 2 ? .stereo : nil)
                }
                let track = freshTrack(TimelineTrack(name: "", format: format), index: index, group: group, automaticName: true)
                next.tracks.append(track)
            }
            var regions: [TimelineRegion] = []
            for region in next.tracks[index].regions {
                if region.end <= start { regions.append(region); continue }
                if region.start < start, let left = region.intersecting(0..<start) { regions.append(left) }
                guard var right = region.intersecting(start..<max(start, region.end)),
                      right.end <= Int.max - contents.frames else { errorMessage = "The pasted region exceeds the timeline."; return }
                // A split leaves two regions with the same source. Give the moving right-hand
                // fragment its own identity when the left-hand fragment remains.
                if region.start < start { right.id = UUID() }
                right.start += contents.frames
                regions.append(right)
            }
            for var clip in clips {
                clip.id = UUID()
                clip.asset = remapped[clip.asset] ?? clip.asset
                clip.start += start
                // Preserve the exact fades and source offsets on timeline copies.
                regions.append(newAudio ? freshClip(clip) : clip)
            }
            if next.tracks[index].retainedEnd > start {
                guard next.tracks[index].retainedEnd <= Int.max - contents.frames else { errorMessage = "The pasted region exceeds the timeline."; return }
                next.tracks[index].retainedEnd += contents.frames
            }
            next.tracks[index].retainedEnd = max(next.tracks[index].retainedEnd, start + contents.frames)
            next.tracks[index].regions = regions
        }
        if !targets.isEmpty, targets.count == project.tracks.count, contents.tracks.count >= targets.count {
            guard next.projectCues.allSatisfy({ $0.frame < start || $0.frame <= Int.max - contents.frames }) else { return }
            next.projectCues = next.projectCues.map { $0.frame < start ? $0 : $0.moved(to: $0.frame + contents.frames) }
            do { next.namedRanges = try next.namedRanges.map { try $0.inserting(contents.frames, at: start) } }
            catch { errorMessage = error.localizedDescription; return }
        }
        var occupied = Set(next.projectCues.map(\.frame))
        next.projectCues += contents.projectCues.compactMap { cue in
            guard (0...contents.frames).contains(cue.frame), occupied.insert(start + cue.frame).inserted else { return nil }
            return cue.moved(to: start + cue.frame)
        }
        next.projectCues.sort { $0.frame < $1.frame }
        let previous = selection, head = position
        guard commit(next, action: "Paste") else { return }
        finishEdit(.paste, previous: previous, head: head, result: start..<(start + contents.frames), cursor: position)
    }

    func trimToSelection() {
        guard editingAvailable, passageChannel == .both, !selection.isEmpty, !selectedTracks.isEmpty else { return }
        guard !project.tracks.contains(where: { selectedTracks.contains($0.id) && $0.locked }) else {
            errorMessage = "Unlock the selected tracks before trimming."; return
        }
        var next = project
        for index in next.tracks.indices where selectedTracks.contains(next.tracks[index].id) {
            next.tracks[index].retainedEnd = 0
            next.tracks[index].regions = next.tracks[index].regions.compactMap { $0.intersecting(selection) }
        }
        if next.tracks.allSatisfy({ selectedTracks.contains($0.id) }) {
            next.namedRanges = next.namedRanges.compactMap { $0.limited(to: selection) }
        }
        commit(next, action: "Trim to Selection")
    }

    var canSplitAtPlayhead: Bool { canSplit(at: currentPosition(), on: selectedTracks) }

    func canSplit(at frame: Int, on ids: Set<UUID>) -> Bool {
        guard timelineNavigationAvailable, editingAvailable, passageChannel == .both else { return false }
        let tracks = project.tracks.filter { ids.contains($0.id) }
        return tracks.allSatisfy { !$0.locked } && tracks.contains { track in
            track.regions.contains { $0.start < frame && frame < $0.end }
        }
    }

    func splitAtPlayhead() {
        _ = split(at: currentPosition(), on: selectedTracks)
    }

    func split(at frame: Int, on tracks: Set<UUID>) -> Bool {
        guard canSplit(at: frame, on: tracks) else { return false }
        var next = project
        for index in next.tracks.indices where tracks.contains(next.tracks[index].id) {
            next.tracks[index].regions = next.tracks[index].regions.flatMap { region in
                guard frame > region.start, frame < region.end,
                      let left = region.intersecting(region.start..<frame),
                      var right = region.intersecting(frame..<region.end) else { return [region] }
                right.id = UUID()
                return [left, right]
            }
        }
        return commit(next, action: EditorCommand.splitAtPlayhead.title)
    }

    func applyClipEdit(_ edited: TimelineRegion, replacing original: TimelineRegion, on trackID: UUID,
                       action: String = "Edit Clip") -> Bool {
        guard edited.id == original.id, edited.asset == original.asset, editingAvailable,
              let lane = project.tracks.firstIndex(where: { $0.id == trackID }), !project.tracks[lane].locked,
              let index = project.tracks[lane].regions.firstIndex(of: original) else { return false }
        guard edited != original else { return true }
        var next = project
        next.tracks[lane].regions[index] = edited
        if edited.start != original.start, edited.source == original.source {
            // Placement leaves project landmarks at their absolute time even if the last clip moves earlier.
            let markerEnd = next.projectCues.map(\.frame).max() ?? 0
            let rangeEnd = next.namedRanges.map(\.frames.upperBound).max() ?? 0
            let landmarksEnd = max(markerEnd, rangeEnd)
            if landmarksEnd > next.duration { next.tracks[lane].retainedEnd = landmarksEnd }
        }
        return commit(next, action: action)
    }
}
