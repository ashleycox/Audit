import SwiftUI

/// Each reset affects only the signal on that meter. The mixer already
/// has a dedicated track button, so only the header needs an inline one.
struct TimelineTrackMeter: View {
    let session: TimelineSession
    let track: TimelineTrack
    let showsBar: Bool
    var showsReset = true

    var body: some View {
        let input = session.recording || session.checkingInputs
        let level = session.trackLevels[track.id] ?? 0
        let inputs = session.playbackPeakHold.input
        let held = session.playbackPeakHold.held(track: track.id, monitoringInput: input)
        let reset = { session.playbackPeakHold.reset(track: track.id, monitoringInput: input) }
        HStack(spacing: 3) {
            EditorPeakMeter(name: track.name + (input ? " · Input" : " · After track gain"),
                            shortName: input ? "In" : "T", current: level, held: held?.peak ?? 0, showsBar: showsBar,
                            profile: input ? inputs.current.profile : session.playbackPeakHold.profiles.track,
                            liveOverload: input ? inputs.current.overloads.contains(track.id) : session.playbackPeakHold.live.trackOverloads.contains(track.id),
                            heldOverload: held?.clipped)
                .accessibilityActions {
                    if held != nil { Button("Reset Track Hold", action: reset) }
                }
            if showsReset {
                // A shortcut follows the keyboard target through reorders.
                // Other tracks remain individually clickable and discoverable.
                let id = session.preferredTimelineLane == track.id ? "meter.reset.track" : "meter.reset.track.\(track.id)"
                MeterHoldResetButton(label: "Reset Track Hold for " + track.name, identifier: id, enabled: held != nil, action: reset)
            }
        }
        .contextMenu {
            Button("Reset Track Hold", action: reset).disabled(held == nil)
        }
    }
}

struct TimelineMasterMeter: View {
    let session: TimelineSession
    let channel: Int

    var body: some View {
        let peak = session.masterLevels.indices.contains(channel) ? session.masterLevels[channel] : 0
        let held = session.playbackPeakHold.master[channel]
        let reset = { session.playbackPeakHold.reset(channel: channel) }
        HStack(spacing: 3) {
            EditorPeakMeter(name: channel == 0 ? "Master left" : "Master right",
                            shortName: channel == 0 ? "ML" : "MR", current: peak, held: held?.peak ?? 0,
                            profile: session.playbackPeakHold.profiles.master,
                            liveOverload: session.playbackPeakHold.live.masterOverloads.contains(channel),
                            heldOverload: held?.clipped)
                .accessibilityActions {
                    if held != nil { Button("Reset Channel Hold", action: reset) }
                }
            MeterHoldResetButton(label: channel == 0 ? "Reset Master Left Hold" : "Reset Master Right Hold",
                                 identifier: "meter.reset.master.\(channel)", enabled: held != nil, action: reset)
        }
        .contextMenu {
            Button("Reset Channel Hold", action: reset).disabled(held == nil)
        }
    }
}
