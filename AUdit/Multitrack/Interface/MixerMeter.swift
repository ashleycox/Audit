import SwiftUI

/// One vertical signal per track or master side. The value is read on
/// demand. Neither a change of hold nor a clip creates a focusable button.
struct MixerMeter: View {
    let session: TimelineSession
    var track: TimelineTrack?
    var channel = 0
    let resetID: String
    private var display = EditorDisplay()
    private var input: Bool { track != nil && (session.recording || session.checkingInputs) }
    private var hold: TimelinePlaybackPeakHold { session.playbackPeakHold }
    private var held: MeterHold? {
        if let track { return hold.held(track: track.id, monitoringInput: input) }
        return hold.master[channel]
    }
    private var current: Float {
        if let track { return session.trackLevels[track.id] ?? 0 }
        return session.masterLevels.indices.contains(channel) ? session.masterLevels[channel] : 0
    }
    private var profile: MeterProfile {
        if input { return hold.input.current.profile }
        return track == nil ? hold.profiles.master : hold.profiles.track
    }
    private var live: Bool {
        if let track { return input ? hold.input.current.overloads.contains(track.id) : hold.live.trackOverloads.contains(track.id) }
        return hold.live.masterOverloads.contains(channel)
    }
    private var clip: Bool { held?.clipped == true || live }
    private var name: String {
        if track != nil { return input ? "Input" : "After track gain" }
        return channel == 0 ? "Left" : "Right"
    }
    private var resetTitle: String { track != nil ? "Reset Track Hold" : "Reset Channel Hold" }
    private var reading: String {
        profile.reading(current: current, held: held?.peak, liveOverload: live, heldOverload: held?.clipped == true)
    }
    private var oldName: String { track.map { $0.name + " · " + name } ?? "Master " + name.lowercased() }

    var body: some View {
        VStack(spacing: 2) {
            if display.showClipping && clip {
                let side = track == nil ? (channel == 0 ? "L " : "R ") : ""
                Text(side + (live ? "CLIP" : "HELD")).font(.caption.bold()).foregroundStyle(.red).minimumScaleFactor(0.8)
            } else {
                Text(track == nil ? (channel == 0 ? "L" : "R") : input ? "In" : profile.unit).font(.caption)
            }
            bar
            // A single compact number shows the held level by default.
            // The full reading, units and measurement follow the meter profile.
            Text(valueLabel).font(.caption.monospacedDigit()).minimumScaleFactor(0.75)
        }
        .lineLimit(1).frame(maxWidth: 42)
        .contentShape(Rectangle())
        .onTapGesture { reset() }
        .contextMenu { resetActions }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(name)
        .accessibilityValue(reading)
        .accessibilityIdentifier(oldName)
        .accessibilityActions {
            if held != nil { Button(resetTitle, action: reset) }
            if track == nil, !hold.master.isEmpty { Button("Reset Both Holds", action: resetMaster) }
        }
        .shortcutAction(MixerView.command(resetID, track == nil ? "Reset Master \(name) Hold" : resetTitle),
                        enabled: held != nil, perform: reset)
        .helpTag(name + ". " + reading + ". Click to clear the hold.")
        .accessibilityHint("")
    }

    private var valueLabel: String {
        let value = display.numericMeters ? current : held?.peak
        guard let value else { return "—" }
        return profile.label(value).replacingOccurrences(of: " " + profile.unit, with: "")
    }

    private var bar: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                RoundedRectangle(cornerRadius: 3).fill(live ? Color.red : Color.accentColor)
                    .frame(height: height * MeterHold.fraction(current, floor: profile.floor))
                if let reference = profile.referenceFraction {
                    Rectangle().fill(.secondary).frame(height: 1).offset(y: -max(0, height - 1) * reference)
                }
                if let peak = held?.peak, peak > 0 {
                    Rectangle().fill(.primary).frame(height: 2)
                        .offset(y: -max(0, height - 2) * MeterHold.fraction(peak, floor: profile.floor))
                }
            }
        }
        .frame(width: display.enlarged ? 14 : 10)
    }

    @ViewBuilder private var resetActions: some View {
        Button(resetTitle, action: reset).disabled(held == nil)
        if track == nil { Button("Reset Both Holds", action: resetMaster).disabled(hold.master.isEmpty) }
    }

    private func reset() {
        if let track { session.playbackPeakHold.reset(track: track.id, monitoringInput: input) }
        else { session.playbackPeakHold.reset(channel: channel) }
    }

    private func resetMaster() {
        for side in 0..<2 { session.playbackPeakHold.reset(channel: side) }
    }
}
