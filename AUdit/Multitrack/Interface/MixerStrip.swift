import SwiftUI

/// A strip keeps the same order and width whether it has inserts, sends
/// or neither. Expand details only on the channels being inspected.
struct MixerStrip: View {
    let session: TimelineSession
    let row: TrackStatus.Row?
    let active: Bool
    let names: [UUID: String]
    let height: CGFloat
    let browse: () -> Void
    @Binding var details: Bool
    var nearby = true
    @State private var routing = false
    @State private var panInUse = false
    @State private var gainInUse = false

    /// Never recycle a shortcut target, an inspector or an edit in progress.
    /// The grouped header remains reachable by keyboard and VoiceOver even
    /// outside the visible area. Activating it scrolls to this exact strip.
    private var showsControls: Bool {
        nearby || active || details || routing || panInUse || gainInUse
    }

    private var track: TimelineTrack? { row?.track }
    private var channel: String {
        row.map { session.trackNames.mixerChannel($0.track, number: $0.number) } ?? "Master"
    }
    private var editable: Bool { session.editingAvailable && session.timelineNavigationAvailable && track?.locked != true }
    private var inserts: [PluginInsert] { track?.inserts ?? session.project.masterInserts }
    private var gain: Double { track?.gainDB ?? session.project.masterGainDB }
    private var group: String { track?.id.uuidString ?? "master" }
    private var label: String { row.map { TrackNames.numbered($0.track, number: $0.number) } ?? "Master" }

    /// A quick pass across the mixer reads the mix, without announcing
    /// continuously changing peaks or the detailed signal path.
    private var summary: String {
        var words = ["Gain " + Self.number(gain) + " decibels"]
        if let row {
            let track = row.track
            words.append("Pan " + Self.panReading(track.pan * 100))
            if track.muted { words.append("Muted") }
            if track.solo { words.append("Solo") }
            if track.armed { words.append("Armed") }
            if track.input != nil && !row.hasUsableInput { words.append("Input unavailable") }
            if let omission = row.omission { words.append(omission) }
            if track.locked { words.append("Locked") }
            if row.excluded && !track.muted { words.append("Silent due to solo") }
        }
        return words.joined(separator: ". ")
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    private static func panReading(_ pan: Double) -> String {
        if pan == 0 { return "centre" }
        return number(abs(pan)) + (pan < 0 ? "% left" : "% right")
    }

    private func identifier(_ id: String) -> String {
        guard let track else { return "master." + id }
        return (active ? "strip." : "strip.\(track.id).") + id
    }

    var body: some View {
        VStack(spacing: 6) {
            if let row {
                Button(action: browse) {
                    Text(row.title).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain).foregroundStyle(.primary)
                .frame(height: 20)
                .accessibilityIdentifier(identifier("select"))
                .accessibilityLabel("Focus strip for " + channel)
                .accessibilityAddTraits(active ? .isSelected : [])
                .helpTag(row.title).accessibilityHint("Sets the target for mixer shortcuts.")
                if showsControls {
                    switches(row.track)
                    MixerFader(kind: .pan, id: identifier("pan"), channel: channel, value: row.track.pan * 100,
                               inUse: $panInUse) {
                        session.setMixerValue($0, replacing: $1, track: row.id, pan: true)
                    }.disabled(!editable).frame(height: 42)
                }
            } else {
                HStack(spacing: 5) {
                    Text("Master").font(.headline)
                    Text(session.playbackPeakHold.profiles.master.unit).font(.caption).foregroundStyle(.secondary)
                }
                .frame(height: 20).accessibilityHidden(true)
            }
            if showsControls {
                MixerFader(kind: .gain, id: identifier("gain"), channel: channel, value: gain,
                           editable: editable, inUse: $gainInUse,
                           set: { session.setMixerValue($0, replacing: $1, track: track?.id, pan: false) }) {
                    if let track {
                        MixerMeter(session: session, track: track, resetID: identifier("reset"))
                    } else {
                        masterMeters
                    }
                }
                .frame(height: height + (track == nil ? 78 : 0))
                disclosure
            }
        }
        .padding(8)
        .background((track?.colour.flatMap(TrackColour.init(rawValue:))?.shade ?? Color.accentColor)
            .opacity(active ? 0.12 : track == nil ? 0.08 : 0.035), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(
            active ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: active ? 2 : 1))
        .padding(2)
        .mixerGroup(group, label: label, value: summary)
    }

    private func switches(_ track: TimelineTrack) -> some View {
        HStack(spacing: 3) {
            toggle(track, .muteTracks, "mute", "Mute", "M", track.muted)
            toggle(track, .soloTracks, "solo", "Solo", "S", track.solo)
            // Mute and Solo stay under the pointer when Setup becomes Arm.
            Group {
                if row?.hasUsableInput == true {
                    toggle(track, .armTracks, "arm", "Arm for recording", "Arm", track.armed)
                } else {
                    TrackInputButton(session: session, track: track, id: identifier("setupInput"), mixerChannel: channel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 24)
        .mixerGroup(group + ".controls", label: "Track controls")
    }

    private func toggle(_ track: TimelineTrack, _ command: EditorCommand, _ id: String, _ label: String,
                        _ title: String, _ enabled: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { enabled }, set: { _ in
            session.performTrackMenuCommand(command, trackID: track.id)
        }))
        .toggleStyle(.button)
        .accessibilityIdentifier(identifier(id))
        .accessibilityLabel(label + (command == .armTracks ? " on " : " ") + channel)
        .hoverHelpTag(label)
        .disabled(!session.canPerformTrackMenuCommand(command, trackID: track.id))
    }

    private var masterMeters: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(0..<2, id: \.self) { channel in
                MixerMeter(session: session, channel: channel, resetID: "meter.reset.master.\(channel)")
            }
        }
        .shortcutAction(MixerView.command("master.reset", "Reset Master Hold"), enabled: !session.playbackPeakHold.master.isEmpty) {
            for side in 0..<2 { session.playbackPeakHold.reset(channel: side) }
        }
        .mixerGroup("master.meters", label: "Meters after master gain")
    }

    private var disclosure: some View {
        DisclosureGroup(isExpanded: $details) {
            VStack(spacing: 6) {
                if let row {
                    detailsForTrack(row)
                }
                effectButton
            }
            .padding(.top, 5)
        } label: {
            Text("Details")
                .accessibilityLabel("Details for " + channel)
                .accessibilityIdentifier(identifier("details"))
        }
        // Discovery of a folded operation must still respect its own
        // lock or transport state, independently of the disclosure.
        .revealShortcuts(hiddenActions, whenExpanded: $details)
    }

    private var hiddenActions: [ShortcutTarget] {
        var targets: [ShortcutTarget] = []
        if let track {
            if session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id) {
                targets.append(MixerView.command(identifier("settings"), "Track Settings"))
            }
            if editable { targets.append(MixerView.command(identifier("routing"), "Routing and Sends")) }
        }
        if editable {
            targets.append(MixerView.command(identifier("inserts"), track == nil ? "Master Inserts" : "Track Inserts"))
        }
        return targets
    }

    private func detailsForTrack(_ row: TrackStatus.Row) -> some View {
        let mix = row.track.automation
        let output = mix?.output.flatMap { names[$0] } ?? "Master"
        let sends = (mix?.sends ?? [:]).compactMap { id, level in
            names[id].map { $0 + ", " + Self.number(level) + " dB" }
        }.sorted()
        return VStack(spacing: 6) {
            VStack(spacing: 3) {
                if let input = row.input { Text(row.hasUsableInput ? "From " + input : input) }
                if let omission = row.omission { Text(omission) }
                Text("To " + output)
                if !sends.isEmpty { Text("Sends to " + sends.joined(separator: "\n")) }
            }
            .accessibilityElement(children: .combine)
            Button("Routing and Sends…") { routing = true }
                .accessibilityIdentifier(identifier("routing")).disabled(!editable)
                .accessibilityLabel("Routing and Sends for " + channel)
                .sheet(isPresented: $routing) {
                    MixAutomationView(session: session, track: row.track) { routing = false }
                }
            Button("Track Settings…") {
                session.performTrackMenuCommand(.trackSettings, trackID: row.id)
            }
            .accessibilityIdentifier(identifier("settings"))
            .accessibilityLabel("Track Settings for " + channel)
            .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: row.id))
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private var effectButton: some View {
        let names = inserts.map { $0.descriptor.name + ($0.bypassed ? " (bypassed)" : "") }.joined(separator: ", ")
        return VStack(spacing: 3) {
            Button(inserts.isEmpty ? "Inserts…" : "Inserts (\(inserts.count))…") {
                if let track { session.editTrackEffects(track.id) }
                else {
                    PluginWindows.shared.edit(session.masterInsertChain, title: "Master Effects",
                                              owner: session.analysisDocument, master: true,
                                              defaults: session.defaults, commit: session.setMasterInsertChain)
                }
            }
            .accessibilityIdentifier(identifier("inserts"))
            .accessibilityLabel("Inserts for " + channel)
            .accessibilityValue(names.isEmpty ? "None" : names)
            .disabled(!editable)
            if !names.isEmpty { Text(names).font(.callout).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true) }
        }
    }
}
