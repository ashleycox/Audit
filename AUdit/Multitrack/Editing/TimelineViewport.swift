import CoreGraphics
import Foundation

@MainActor struct TimelineViewportSnapshot {
    let range: Range<Int>
    let revision: UUID
    private let previous: Range<Int>?
    private let holding: Bool

    init(_ session: TimelineSession) {
        range = session.visibleRange
        revision = session.revision
        previous = session.previousTimelineViewport
        holding = session.holdsTimelineViewport
    }

    func restore(in session: TimelineSession) {
        // Restore a preview's viewport and selection only while their frame coordinates still refer
        // to the same project revision.
        guard session.revision == revision else { return }
        session.setTimelineViewport(range)
        session.previousTimelineViewport = previous
        session.holdsTimelineViewport = holding
    }
}

extension TimelineSession {
    var timelineNavigationAvailable: Bool {
        !busy && !recording && !checkingInputs && !captureStarting && trackDialog == nil && navigationDialog == nil
    }

    var canSeekTimelineRuler: Bool { timelineNavigationAvailable && duration > 0 }

    func seekTimelineRuler(_ frame: Int, announce: Bool = true) {
        guard canSeekTimelineRuler else { return }
        seek(frame, announce: announce)
    }

    func setTimelineViewport(_ range: Range<Int>, restoring initial: Range<Int>? = nil) {
        let next = range.clamped(to: 0..<duration)
        guard !next.isEmpty, next != visibleRange else { return }
        let previous = (initial ?? visibleRange).clamped(to: 0..<duration)
        if !previous.isEmpty, previous != next { previousTimelineViewport = previous }
        visibleRange = next
        holdsTimelineViewport = true
    }

    var preferredTimelineLane: UUID? { keyboardFocusTrack ?? selectedTrack?.id ?? visibleTrackIDs.first }

    static let defaultTrackHeight: CGFloat = 88
    static let trackHeightRange: ClosedRange<CGFloat> = 64...280

    func setTrackHeight(_ id: UUID, points: CGFloat?) {
        guard project.tracks.contains(where: { $0.id == id }) else { return }
        trackLaneHeights[id] = points.map { min(Self.trackHeightRange.upperBound, max(Self.trackHeightRange.lowerBound, $0)) }
    }

    func canPerformTimelineViewCommand(_ command: EditorCommand) -> Bool? {
        switch command {
        case .toggleMixer: return panels.mixer != nil || (timelineNavigationAvailable && !project.tracks.isEmpty)
        case .toggleProjectOverview: return canSeekTimelineRuler || panels.overview
        case .toggleAutomationLane: return timelineNavigationAvailable && preferredTimelineLane != nil
        case .toggleTimelineTrackHeaders: return project.tracks.count > 1
        case .configureTimelineTrackHeaders: return project.tracks.count > 1 && timelineNavigationAvailable
        case .toggleTimelineRulerScrub: return canSeekTimelineRuler && (rulerScrubEnabled || editingAvailable)
        case .increaseTimelineTrackHeight, .decreaseTimelineTrackHeight, .resetTimelineTrackHeight:
            return project.tracks.count > 1 && (preferredTimelineLane.map { canPerformTrackMenuCommand(command, trackID: $0) } ?? false)
        case .previousZoom:
            guard canSeekTimelineRuler, let previousTimelineViewport else { return false }
            let range = previousTimelineViewport.clamped(to: 0..<duration)
            return !range.isEmpty && range != visibleRange
        case .scrollBackward: return canSeekTimelineRuler && visibleRange.lowerBound > 0
        case .scrollForward: return canSeekTimelineRuler && visibleRange.upperBound < duration
        default: return nil
        }
    }

    func scrollTimelineViewport(forward: Bool) {
        let step = max(1, visibleRange.count / 2)
        let movement = forward ? min(duration - visibleRange.upperBound, step) : -min(visibleRange.lowerBound, step)
        setTimelineViewport((visibleRange.lowerBound + movement)..<(visibleRange.upperBound + movement))
    }

    private func expandedHeight(_ id: UUID) -> CGFloat {
        guard let track = project.tracks.first(where: { $0.id == id }) else { return Self.defaultTrackHeight }
        return laneHeight(track, compact: false)
    }

    func canChangeTrackHeight(_ id: UUID, command: EditorCommand) -> Bool {
        let height = expandedHeight(id)
        switch command {
        case .increaseTimelineTrackHeight: return height < Self.trackHeightRange.upperBound
        case .decreaseTimelineTrackHeight: return height > Self.trackHeightRange.lowerBound
        case .resetTimelineTrackHeight: return trackLaneHeights[id] != nil
        default: return false
        }
    }

    func changeTrackHeight(_ id: UUID, command: EditorCommand) {
        guard canChangeTrackHeight(id, command: command) else { return }
        let height = expandedHeight(id)
        switch command {
        case .increaseTimelineTrackHeight: setTrackHeight(id, points: height + 24)
        case .decreaseTimelineTrackHeight: setTrackHeight(id, points: height - 24)
        case .resetTimelineTrackHeight: setTrackHeight(id, points: nil)
        default: break
        }
    }
}
