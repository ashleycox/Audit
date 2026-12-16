import AppKit
import UniformTypeIdentifiers

struct TimelineClipSnap: Equatable {
    let frame: Int
    let name: String
    var kind = EditSnap.Priority.edge
}

struct TimelineClipPlacement {
    let clip: TimelineRegion
    let snap: TimelineClipSnap?

    init(_ original: TimelineRegion, delta: Int, targets: [TimelineClipSnap], rule: EditSnap,
         scale: WaveformTimeScale, rate: Double, bypass: Bool) {
        var proposed = original
        proposed.start += max(-original.start, min(Int.max - original.end, delta))
        func match(_ frame: Int, limits: ClosedRange<Int>) -> EditSnap.Match? {
            rule.resolve(frame: frame, scale: scale, rate: rate,
                         markers: targets.filter { $0.kind == .marker }.map(\.frame),
                         edges: targets.filter { $0.kind == .edge }.map(\.frame),
                         anchors: targets.filter { $0.kind == .automatic }.map(\.frame),
                         zero: nil, bypass: bypass, bounds: limits)
        }
        let length = original.source.count
        let leading = match(proposed.start, limits: 0...(Int.max - length))
        let trailing = match(proposed.end, limits: length...Int.max)
        let resolved: EditSnap.Match?
        if let end = trailing, leading.map({ (end.priority, abs(end.frame - proposed.end)) <
            ($0.priority, abs($0.frame - proposed.start)) }) ?? true {
            proposed.start = end.frame - length
            resolved = end
        } else {
            if let leading { proposed.start = leading.frame }
            resolved = leading
        }
        snap = resolved.map { item in
            targets.first { $0.frame == item.frame } ?? TimelineClipSnap(frame: item.frame, name: item.label, kind: .grid)
        }
        clip = proposed
    }

    init(_ original: TimelineRegion, delta: Int, targets: [TimelineClipSnap], tolerance: Int) {
        let length = original.source.count
        let lastStart = Int.max - length
        let start = original.start + min(lastStart - original.start, max(-original.start, delta))
        let finish = start + length
        let startSnap = Self.nearest(to: start, within: 0...lastStart, targets: targets)
        let finishSnap = Self.nearest(to: finish, within: length...Int.max, targets: targets)
        let startDistance = startSnap.map { abs($0.frame - start) } ?? Int.max
        let finishDistance = finishSnap.map { abs($0.frame - finish) } ?? Int.max
        var next = original
        next.start = start
        // Use the closest eligible edge, preferring the start on a tie. Moving either edge shifts
        // the whole clip by the same amount.
        if let startSnap, startDistance <= tolerance, startDistance <= finishDistance {
            snap = startSnap
            next.start = startSnap.frame
        } else if let finishSnap, finishDistance <= tolerance {
            snap = finishSnap
            next.start = finishSnap.frame - length
        } else {
            snap = nil
        }
        clip = next
    }

    private static func nearest(to frame: Int, within range: ClosedRange<Int>, targets: [TimelineClipSnap]) -> TimelineClipSnap? {
        var lower = 0, upper = targets.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if targets[middle].frame < frame { lower = middle + 1 }
            else { upper = middle }
        }
        let before = lower > 0 ? targets[lower - 1] : nil
        let after = lower < targets.count ? targets[lower] : nil
        return [before, after].compactMap { $0 }.filter { range.contains($0.frame) }.min {
            abs($0.frame - frame) < abs($1.frame - frame)
        }
    }
}

extension TimelineSession {
    var clipPlacementAvailable: Bool {
        editingAvailable && !captureStarting && !playing && status != "Preparing playback" &&
            trackDialog == nil && navigationDialog == nil
    }

    func clipSnapTargets(for clip: TimelineRegion, on track: TimelineTrack) -> [TimelineClipSnap] {
        var targets = [TimelineClipSnap]()
        var stationary = track
        // A moving edge must not become its own target, including when
        // moving a group or a sequence of later clips.
        stationary.regions.removeAll { $0.id == clip.id || (clip.overlapBehaviour == ClipOverlap.ripple.rawValue && $0.start >= clip.end) }
        for point in project.cues(in: [stationary]) {
            targets.append(.init(frame: point.frame, name: point.name.isEmpty ? "Marker" : "Marker \(point.name)", kind: .marker))
        }
        targets.append(.init(frame: currentPosition(), name: "Playhead", kind: .automatic))
        if !selection.isEmpty {
            targets.append(.init(frame: selection.lowerBound, name: "Selection start", kind: .automatic))
            targets.append(.init(frame: selection.upperBound, name: "Selection finish", kind: .automatic))
        }
        for region in stationary.regions {
            targets.append(.init(frame: region.start, name: "Start of \(region.name)"))
            targets.append(.init(frame: region.end, name: "Finish of \(region.name)"))
        }
        return targets.sorted { $0.frame < $1.frame }
    }

    func clipAlignmentTarget(at frame: Int, on trackID: UUID? = nil) -> (TimelineTrack, TimelineRegion)? {
        let track = (trackID ?? keyboardFocusTrack).flatMap { id in project.tracks.first { $0.id == id } } ?? selectedTrack
        guard clipPlacementAvailable, let track, trackID == nil || trackID == track.id, !track.locked,
              let clip = track.regions.first(where: { $0.id == selectedRegion }), project.assets[clip.asset] != nil,
              frame >= 0, frame <= Int.max - clip.source.count, frame != clip.start else { return nil }
        return (track, clip)
    }

    func alignClipStart(to frame: Int, on trackID: UUID? = nil) -> Bool {
        guard let (track, clip) = clipAlignmentTarget(at: frame, on: trackID),
              moveClip(to: frame, replacing: clip, on: track.id, action: EditorCommand.alignClipStartToPlayhead.title) else { return false }
        speech.read("Clip start", frames: frame, rate: rate)
        return true
    }

    func moveClip(to frame: Int, replacing original: TimelineRegion, on trackID: UUID,
                  action: String = "Move Clip") -> Bool {
        moveClip(to: frame, replacing: original, from: trackID, into: trackID, action: action)
    }

    func moveClip(to frame: Int, replacing original: TimelineRegion, from source: UUID, into destination: UUID,
                  action: String = "Move Clip") -> Bool {
        guard clipPlacementAvailable, source != destination || frame != original.start, project.assets[original.asset] != nil else { return false }
        do {
            let plan = try TimelineMovePlan(project, moving: original, to: frame, from: source, into: destination)
            guard commit(plan.project, action: action) else { return false }
            if source != destination || !selectedTracks.contains(destination) { selectTrack(destination) }
            selectedRegion = original.id
            return true
        } catch {
            speech.speak(error.localizedDescription)
            return false
        }
    }

    func selectedClipForTrackMove(on id: UUID? = nil) -> (track: TimelineTrack, clip: TimelineRegion)? {
        guard clipPlacementAvailable, let id = id ?? preferredTimelineLane,
              let source = project.tracks.first(where: { $0.id == id && !$0.locked }),
              let clip = source.regions.first(where: { $0.id == selectedRegion }),
              project.assets[clip.asset] != nil,
              project.tracks.contains(where: { $0.id != id && !$0.locked }) else { return nil }
        return (source, clip)
    }

    func audioImportTrack(_ id: UUID? = nil) -> TimelineTrack? {
        guard clipPlacementAvailable, let id = id ?? preferredTimelineLane else { return nil }
        return project.tracks.first { $0.id == id && !$0.locked }
    }

    func chooseAudioForTrack(_ trackID: UUID? = nil, at frame: Int? = nil) -> Bool {
        guard let track = audioImportTrack(trackID) else { return false }
        let point = frame ?? currentPosition()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import into Track"
        if panel.runModal() == .OK, audioImportTrack(track.id) != nil {
            importFiles(panel.urls, at: point, into: track.id)
        }
        return true
    }
}
