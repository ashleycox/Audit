import Foundation

extension TimelineSession {
    @discardableResult func nudgeSelection(_ command: EditorCommand, visibleFrames: Int) -> Bool {
        guard canPerform(command), let distance = command.edgeDistance else { return false }
        let step = distance.frames(visible: visibleFrames, rate: rate, defaults: defaults)
        guard let nudge = SelectionNudge(command: command, selection: selection, distance: step, duration: duration, rate: rate) else { return false }
        let shouldAudition: Bool
        // Keep auditioning subsequent adjustments once a selection-nudge preview is already active.
        if case .selectionNudge = playbackPurpose { shouldAudition = true }
        else { shouldAudition = status == "Paused" }
        selection = nudge.selection
        speech.didMark(start: nudge.start, frame: nudge.boundary, rate: rate, state: speechState)
        if shouldAudition {
            play(1, from: nudge.audition.lowerBound, until: nudge.audition.upperBound, purpose: .selectionNudge(at: position))
        }
        return true
    }
}
