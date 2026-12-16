import SwiftUI

/// A right-click on a particular meter must not discard evidence of an overload
/// elsewhere in the mix. The transport's Reset Peak Hold still clears all meters.
struct TimelineTrackMeter: View {
    let session: TimelineSession
    let track: TimelineTrack
    let showsBar: Bool

    private func reset() {
        if session.recording || session.checkingInputs { session.playbackPeakHold.input.reset(track: track.id) }
        else { session.playbackPeakHold.reset(track: track.id) }
    }

    var body: some View {
        let input = session.recording || session.checkingInputs
        let level = session.trackLevels[track.id] ?? 0
        let inputs = session.playbackPeakHold.input
        let held = input ? inputs.held[track.id] : session.playbackPeakHold.tracks[track.id]
        EditorPeakMeter(name: track.name + (input ? " · Input" : " · After track gain"),
                        shortName: input ? "In" : "T", current: level, held: held?.peak ?? level, showsBar: showsBar,
                        profile: input ? inputs.current.profile : session.playbackPeakHold.profiles.track,
                        liveOverload: input ? inputs.current.overloads.contains(track.id) : session.playbackPeakHold.live.trackOverloads.contains(track.id),
                        heldOverload: held?.clipped)
            .contextMenu {
                Button("Reset Track Hold") { reset() }
                    .disabled(held == nil)
            }
            .accessibilityAction(named: "Reset Track Hold") {
                if held != nil { reset() }
            }
    }
}

struct TimelineMasterMeter: View {
    let session: TimelineSession
    let channel: Int

    var body: some View {
        let peak = session.masterLevels.indices.contains(channel) ? session.masterLevels[channel] : 0
        let held = session.playbackPeakHold.master[channel]?.peak
        EditorPeakMeter(name: channel == 0 ? "Master left" : "Master right",
                        shortName: channel == 0 ? "ML" : "MR", current: peak, held: held ?? peak,
                        profile: session.playbackPeakHold.profiles.master,
                        liveOverload: session.playbackPeakHold.live.masterOverloads.contains(channel),
                        heldOverload: session.playbackPeakHold.master[channel]?.clipped)
            .contextMenu {
                Button("Reset Channel Hold") { session.playbackPeakHold.reset(channel: channel) }
                    .disabled(held == nil)
            }
            .accessibilityAction(named: "Reset Channel Hold") {
                if held != nil { session.playbackPeakHold.reset(channel: channel) }
            }
    }
}
