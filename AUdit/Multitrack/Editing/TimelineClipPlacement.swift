import AppKit
import UniformTypeIdentifiers

struct TimelineClipSnap: Equatable {
    let frame: Int
    let name: String
}

struct TimelineClipPlacement {
    let clip: TimelineRegion
    let snap: TimelineClipSnap?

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
        var names: [Int: String] = [:]
        func add(_ frame: Int, _ name: String) {
            if names[frame] == nil { names[frame] = name }
        }
        func marker(_ frame: Int, _ name: String) {
            add(frame, name.isEmpty ? "Marker" : "Marker \(name)")
        }
        var stationary = track
        // Exclude the clip being dragged so its own edges and source markers cannot become snap
        // targets.
        stationary.regions.removeAll { $0.id == clip.id }
        for point in project.cues(in: [stationary]) { marker(point.frame, point.name) }
        add(currentPosition(), "Playhead")
        if !selection.isEmpty {
            add(selection.lowerBound, "Selection start")
            add(selection.upperBound, "Selection finish")
        }
        for region in stationary.regions {
            add(region.start, "Start of \(region.name)")
            add(region.end, "Finish of \(region.name)")
        }
        return names.keys.sorted().compactMap { frame in names[frame].map { TimelineClipSnap(frame: frame, name: $0) } }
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
        guard clipPlacementAvailable, source != destination || frame != original.start,
              (0...(Int.max - original.source.count)).contains(frame), project.assets[original.asset] != nil,
              let sourceIndex = project.tracks.firstIndex(where: { $0.id == source && !$0.locked }),
              let destinationIndex = project.tracks.firstIndex(where: { $0.id == destination && !$0.locked }),
              let index = project.tracks[sourceIndex].regions.firstIndex(of: original) else { return false }
        var placed = original
        placed.start = frame
        if source == destination {
            guard applyClipEdit(placed, replacing: original, on: source, action: action) else { return false }
            if !selectedTracks.contains(destination) { selectTrack(destination) }
        } else {
            var next = project
            next.tracks[sourceIndex].regions.remove(at: index)
            next.tracks[destinationIndex].regions.append(placed)
            let lastMarker = next.projectCues.map(\.frame).max() ?? 0
            let lastRange = next.namedRanges.map(\.frames.upperBound).max() ?? 0
            if max(lastMarker, lastRange) > next.duration { next.tracks[destinationIndex].retainedEnd = max(lastMarker, lastRange) }
            guard commit(next, action: action) else { return false }
            selectTrack(destination)
        }
        selectedRegion = placed.id
        return true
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
