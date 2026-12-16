import Foundation

/// The numeric editor and the waveform lane identify a point by its absolute
/// frame. Resolving against the live envelope avoids stale indices after Undo.
struct AutomationSelection: Equatable {
    var parameter = TrackAutomation.Parameter.gain
    var frames: Set<Int> = []
}

extension MixEnvelope {
    /// Resolve all destinations from the original envelope. Adjacent selected
    /// points may move together, but may not silently overwrite other points.
    func moving(_ selected: Set<Int>, by delta: Int, amount: Double, within bounds: ClosedRange<Double>,
                duration: Int) -> MixEnvelope? {
        guard !selected.isEmpty, delta != 0 || amount != 0, amount.isFinite else { return nil }
        var result = self
        var found = 0
        var previous = -1
        for i in result.points.indices {
            if selected.contains(result.points[i].frame) {
                found += 1
                let (time, overflow) = result.points[i].frame.addingReportingOverflow(delta)
                let value = result.points[i].value + amount
                guard !overflow, (0...duration).contains(time), bounds.contains(value) else { return nil }
                result.points[i].frame = time
                result.points[i].value = value
            }
            guard result.points[i].frame > previous else { return nil }
            previous = result.points[i].frame
        }
        return found == selected.count ? result : nil
    }
}

extension TimelineSession {
    func automationSelection(for track: TimelineTrack) -> AutomationSelection {
        var state = panels.pointSelection[track.id] ?? AutomationSelection()
        let points = track.automation?[state.parameter].points ?? []
        state.frames.formIntersection(points.map(\.frame))
        return state
    }

    func canWriteAutomation(_ track: TimelineTrack) -> Bool {
        editingAvailable && timelineNavigationAvailable && !track.locked && !previewingEdit && duration > 0
    }

    /// Recheck the entire source lane on mouse-up. A change elsewhere on this
    /// track should not be overwritten by the old value captured on mouse-down.
    @discardableResult func writeLane(_ lane: MixEnvelope, on track: TimelineTrack, selection state: AutomationSelection) -> Bool {
        guard let live = project.tracks.first(where: { $0.id == track.id }), canWriteAutomation(live),
              live.automation?[state.parameter] == track.automation?[state.parameter],
              lane.points.allSatisfy({ (0...duration).contains($0.frame) }),
              (try? lane.validate(state.parameter.bounds)) != nil else { return false }
        var mix = live.automation ?? TrackAutomation()
        guard lane != mix[state.parameter] else { return false }
        mix[state.parameter] = lane
        var next = project
        guard let index = next.tracks.firstIndex(where: { $0.id == track.id }) else { return false }
        next.tracks[index].automation = mix == TrackAutomation() ? nil : mix
        guard commit(next, action: "Edit " + state.parameter.rawValue + " Automation") else { return false }
        panels.pointSelection[track.id] = state
        return true
    }

    func toggleAutomationLane(_ id: UUID) {
        guard timelineNavigationAvailable, project.tracks.contains(where: { $0.id == id }) else { return }
        if !panels.envelopes.insert(id).inserted { panels.envelopes.remove(id) }
    }
}
