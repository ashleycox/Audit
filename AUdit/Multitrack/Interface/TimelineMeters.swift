import SwiftUI

/// Timeline reset buttons clear only the signal on the adjacent meter.
struct TimelineTrackMeter: View {
    let session: TimelineSession
    let track: TimelineTrack
    let showsBar: Bool

    var body: some View {
        let input = session.recording || session.checkingInputs
        let level = session.trackLevels[track.id] ?? 0
        let inputs = session.playbackPeakHold.input
        let held = session.playbackPeakHold.held(track: track.id, monitoringInput: input)
        let reset = { session.playbackPeakHold.reset(track: track.id, monitoringInput: input) }
        HStack(spacing: 3) {
            // Track headers and mixer strips already identify the track.
            // Read the stage and its levels here, without repeating its name.
            let stage = input ? "Input" : "After track gain"
            EditorPeakMeter(name: stage,
                            shortName: input ? "In" : "T", current: level, held: held?.peak, showsBar: showsBar,
                            profile: input ? inputs.current.profile : session.playbackPeakHold.profiles.track,
                            liveOverload: input ? inputs.current.overloads.contains(track.id) : session.playbackPeakHold.live.trackOverloads.contains(track.id),
                            heldOverload: held?.clipped)
                // Preserve shortcuts assigned to the meter's own action
                // when the old, longer label served as its identifier.
                .accessibilityIdentifier(track.name + " · " + stage)
                .accessibilityActions {
                    if held != nil { Button("Reset Track Hold", action: reset) }
                }
            // A shortcut follows the keyboard target through reorders.
            // Other tracks remain individually clickable and discoverable.
            let id = session.preferredTimelineLane == track.id ? "meter.reset.track" : "meter.reset.track.\(track.id)"
            MeterHoldResetButton(label: "Reset Track Hold for " + session.trackNames[track], identifier: id, enabled: held != nil, action: reset)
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
            let side = channel == 0 ? "Left" : "Right"
            let name = "Master " + side.lowercased()
            EditorPeakMeter(name: name,
                            shortName: channel == 0 ? "ML" : "MR", current: peak, held: held?.peak,
                            profile: session.playbackPeakHold.profiles.master,
                            liveOverload: session.playbackPeakHold.live.masterOverloads.contains(channel),
                            heldOverload: held?.clipped)
                .accessibilityIdentifier(name)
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
