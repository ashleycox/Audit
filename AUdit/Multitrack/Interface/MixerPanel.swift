import SwiftUI

/// One panel per project. Closing a document closes the panel and drops its
/// snapshot of the accessibility tree, including references to old clips.
@MainActor final class MixerPanel: NSWindowController, NSWindowDelegate {
    static let title = "Mixer"
    private weak var panels: TimelinePanels?

    init(session: TimelineSession) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 910, height: 390),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        super.init(window: panel)
        panels = session.panels
        panel.title = Self.title
        panel.identifier = .init("AUdit.Surface." + Self.title)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 446, height: 264)
        panel.contentViewController = ShortcutSurface.hosting(MixerView(session: session).defaultAppStorage(session.defaults), sizing: [])
        panel.delegate = self
        panel.center()
        RelatedDocumentWindows.shared.attach(panel, to: session.analysisDocument, title: Self.title)
        panel.setFrameAutosaveName("Timeline Mixer")
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { panels?.mixer = nil }
}

extension TimelineSession {
    func toggleMixer() {
        if let mixer = panels.mixer { mixer.close(); panels.mixer = nil }
        else if !project.tracks.isEmpty && timelineNavigationAvailable {
            let mixer = MixerPanel(session: self)
            panels.mixer = mixer
            mixer.showWindow(nil)
            mixer.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Changes from the inspector, keyboard or an undo can invalidate an
    /// in-progress slider gesture. Never overwrite a newer gain or position.
    func setMixerValue(_ value: Double, replacing previous: Double, track id: UUID?, pan: Bool) {
        guard timelineNavigationAvailable, editingAvailable, value != previous else { return }
        if let id, let track = project.tracks.first(where: { $0.id == id }), !track.locked {
            guard (pan ? track.pan * 100 : track.gainDB) == previous,
                  (pan ? -100.0...100 : -96...24).contains(value) else { return }
            updateTrack(id, action: pan ? "Track Pan" : "Track Gain") {
                if pan { $0.pan = value / 100 }
                else { $0.gainDB = value }
            }
        } else if id == nil, !pan, project.masterGainDB == previous { setMasterGain(value) }
    }

    /// Selection follows the strip without transferring keyboard focus out
    /// of the mixer. A hidden track is revealed before changing the target.
    func focusMixerTrack(_ id: UUID) {
        guard timelineNavigationAvailable, documentAllowsEdits(), let track = project.tracks.first(where: { $0.id == id }) else { return }
        revealFolder(track.folderID)
        selectedTracks = [id]
        selectedRegion = nil
        trackSelectionAnchor = id
        setTrackCommandTarget(id)
    }
}

struct MixerView: View {
    let session: TimelineSession
    @State private var width = 192.0

    static var targets: Set<ShortcutTarget> {
        let context = MixerPanel.title
        var targets = TrackShortcutCatalogue.controls(context, [
            "mixer.previous": "Previous Strip", "mixer.next": "Next Strip", "mixer.bankBack": "Previous Bank",
            "mixer.bankForward": "Next Bank", "mixer.track": "Go to Strip", "mixer.return": "Return to Editor",
            "strip.select": "Select Strip", "strip.solo": "Solo", "strip.arm": "Arm",
            "strip.mute": "Mute", "strip.inserts": "Track Inserts", "strip.settings": "Track Settings",
            "master.inserts": "Master Inserts", "strip.reset": "Reset Track Hold", "master.reset": "Reset Master Hold"
        ], focus: ["strip.pan": "Pan", "strip.gain": "Track Gain", "master.gain": "Master Gain"])
        for (name, label) in ["strip.pan.slider": "Pan", "strip.gain.slider": "Track Gain",
                              "master.gain.slider": "Master Gain", "mixer.width": "Strip Width"] {
            for action in ["Increase", "Decrease"] {
                targets.insert(ShortcutTarget(kind: "control", context: context, name: name, action: action, label: label))
            }
        }
        return targets
    }

    var body: some View {
        GeometryReader { geometry in
            let rows = TrackStatus(session).rows
            let active = rows.firstIndex { $0.id == session.preferredTimelineLane } ?? 0
            let available = max(1, geometry.size.width - 24)
            let stripWidth = min(width, available / 2)
            let capacity = max(1, Int(available / stripWidth) - 1)
            let start = active / capacity * capacity
            let bank = rows.dropFirst(start).prefix(capacity)
            VStack(alignment: .leading, spacing: 8) {
                navigation(rows, active: active, count: capacity, bank: start)
                Divider()
                // One vertical scroll view keeps the meter, pan and fader rows
                // aligned at small heights. The master never leaves the bank.
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(bank) { row in
                            MixerStrip(session: session, row: row, active: row.number == active + 1,
                                       names: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) }))
                                .frame(width: stripWidth)
                        }
                        Spacer(minLength: 0)
                        MixerStrip(session: session, row: nil, active: false, names: [:]).frame(width: stripWidth)
                    }
                }
            }
            .padding(10)
            .controlSize(.small)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func navigation(_ rows: [TrackStatus.Row], active: Int, count: Int, bank: Int) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                navigationButton("Previous Bank", "backward.end", "bankBack", rows, bank - count)
                navigationButton("Previous Strip", "chevron.left", "previous", rows, active - 1)
                navigationButton("Next Strip", "chevron.right", "next", rows, active + 1)
                navigationButton("Next Bank", "forward.end", "bankForward", rows, bank + count)
            }
            if rows.indices.contains(active) {
                Picker("Go to Strip", selection: Binding(get: { rows[active].id }, set: session.focusMixerTrack)) {
                    ForEach(rows) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
                .accessibilityIdentifier("mixer.track")
            }
            Slider(value: $width, in: 168...280, step: 8) { Text("Strip Width") }
                .labelsHidden().frame(width: 72).accessibilityIdentifier("mixer.width")
                .accessibilityValue("\(Int(width)) points")
                .helpTag("Adjust the width of each strip.")
            Button("Return to Editor", systemImage: "waveform") { session.panels.returnToEditor(session) }
                .accessibilityIdentifier("mixer.return")
                .helpTag("Return to the selected track.")
        }
        .labelStyle(.iconOnly)
        .disabled(!session.timelineNavigationAvailable)
    }

    private func navigationButton(_ title: String, _ icon: String, _ id: String, _ rows: [TrackStatus.Row], _ index: Int) -> some View {
        Button(title, systemImage: icon) {
            if rows.indices.contains(index) { session.focusMixerTrack(rows[index].id) }
        }.accessibilityIdentifier("mixer." + id)
            .disabled(!rows.indices.contains(index))
            .helpTag(title)
    }
}

private struct MixerStrip: View {
    let session: TimelineSession
    let row: TrackStatus.Row?
    let active: Bool
    let names: [UUID: String]
    private var track: TimelineTrack? { row?.track }
    private var title: String { row?.title ?? "Master" }
    private var editable: Bool { session.editingAvailable && session.timelineNavigationAvailable && track?.locked != true }
    private var inserts: [PluginInsert] { track?.inserts ?? session.project.masterInserts }
    private var routing: String {
        guard let track else { return "Stereo output" }
        let output = track.automation?.output.flatMap { names[$0] } ?? "Master"
        let sends = (track.automation?.sends ?? [:]).compactMap { names[$0.key] }.sorted()
        return "To " + output + (sends.isEmpty ? "" : " · Sends to " + sends.joined(separator: ", "))
    }
    private var summary: String {
        if let row {
            let input = session.recording || session.checkingInputs
            let profile = MeterProfile(input ? .input : .track, session.defaults)
            let current = session.trackLevels[row.id] ?? 0
            let peak = session.playbackPeakHold.held(track: row.id, monitoringInput: input)?.peak ?? 0
            let stage = input ? "Input" : "After track gain"
            return "\(row.state), \(routing), \(stage) \(profile.measurementName) \(profile.label(current)), hold \(profile.label(peak))"
        }
        let profile = MeterProfile(.master, session.defaults)
        return "After master gain, held left \(profile.label(session.playbackPeakHold.master[0]?.peak ?? 0)), right \(profile.label(session.playbackPeakHold.master[1]?.peak ?? 0))"
    }

    private func identifier(_ id: String) -> String {
        guard let track else { return "master." + id }
        // The selected strip owns the permanent shortcut. Button clicks on
        // adjacent strips always affect their own channel.
        return (active ? "strip." : "strip.\(track.id).") + id
    }

    var body: some View {
        VStack(spacing: 7) {
            if let row {
                Button { session.focusMixerTrack(row.id) } label: {
                    Label(title, systemImage: row.selected ? "checkmark.circle.fill" : "circle")
                        .font(.headline).lineLimit(1)
                }.buttonStyle(.borderless)
                    .accessibilityIdentifier(identifier("select"))
                    .accessibilityValue(summary)
                    .disabled(!session.timelineNavigationAvailable)
                    .helpTag(title + ". " + summary)
                    .frame(height: 20)
            } else {
                Text(title).font(.headline).accessibilityValue(summary).frame(height: 20)
            }
            Text(routing).lineLimit(1).helpTag(routing).font(.callout)
            meters.frame(height: 48)
            if let track {
                HStack(spacing: 4) {
                    toggle(.muteTracks, "mute", "Mute", "speaker.slash", track.muted)
                    toggle(.soloTracks, "solo", "Solo", "headphones", track.solo)
                    toggle(.armTracks, "arm", "Arm for recording", "record.circle", track.armed)
                    Button("Track Settings", systemImage: "slider.horizontal.3") {
                        session.performTrackMenuCommand(.trackSettings, trackID: track.id)
                    }
                    .accessibilityIdentifier(identifier("settings"))
                    .helpTag("Track Settings")
                    .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id))
                }.frame(height: 24).labelStyle(.iconOnly)
            } else { Text("Stereo mix").frame(height: 24) }
            Divider()
            if let track {
                MixerFader(name: "Pan (%)", id: identifier("pan"), value: track.pan * 100, limits: -100...100) {
                    session.setMixerValue($0, replacing: $1, track: track.id, pan: true)
                }.disabled(!editable)
            } else { Text("Left · Right").foregroundStyle(.secondary).frame(height: 51) }
            MixerFader(name: "Gain (dB)", id: identifier("gain"), value: track?.gainDB ?? session.project.masterGainDB, limits: -96...24) {
                session.setMixerValue($0, replacing: $1, track: track?.id, pan: false)
            }.disabled(!editable)
            let effects = inserts.map { $0.descriptor.name + ($0.bypassed ? " (bypassed)" : "") }.joined(separator: ", ")
            Button("Inserts (\(inserts.count))…") {
                if let track { session.editTrackEffects(track.id) }
                else {
                    PluginWindows.shared.edit(session.masterInsertChain, title: "Master Effects", owner: session.analysisDocument, master: true,
                                              defaults: session.defaults, commit: session.setMasterInsertChain)
                }
            }
            .accessibilityIdentifier(identifier("inserts"))
            .accessibilityLabel(title + " inserts")
            .accessibilityValue(effects)
            .disabled(!editable)
            Text(effects.isEmpty ? "No inserts" : effects).font(.caption).lineLimit(1).helpTag(effects)
        }
        .padding(9)
        .background((track?.colour.flatMap(TrackColour.init(rawValue:))?.shade ?? Color.accentColor)
            .opacity(active ? 0.15 : track == nil ? 0.09 : 0.035))
        .overlay(Rectangle().stroke(active ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: active ? 2 : 1))
        .padding(2)
    }

    @ViewBuilder private var meters: some View {
        if let track {
            let input = session.recording || session.checkingInputs
            VStack(spacing: 3) {
                TimelineTrackMeter(session: session, track: track, showsBar: true, showsReset: false)
                Button("Reset Hold") { session.playbackPeakHold.reset(track: track.id, monitoringInput: input) }
                    .disabled(session.playbackPeakHold.held(track: track.id, monitoringInput: input) == nil)
                    .accessibilityIdentifier(identifier("reset"))
            }
        } else {
            VStack(spacing: 1) {
                TimelineMasterMeter(session: session, channel: 0)
                TimelineMasterMeter(session: session, channel: 1)
                Button("Reset Hold") {
                    for channel in 0..<2 { session.playbackPeakHold.reset(channel: channel) }
                }.disabled(session.playbackPeakHold.master.isEmpty)
                    .accessibilityIdentifier(identifier("reset"))
            }
        }
    }

    private func toggle(_ command: EditorCommand, _ id: String, _ label: String, _ icon: String, _ enabled: Bool) -> some View {
        Toggle(isOn: Binding(get: { enabled }, set: { _ in
            if let track { session.performTrackMenuCommand(command, trackID: track.id) }
        })) { Label(label, systemImage: icon) }
            .toggleStyle(.button)
            .accessibilityIdentifier(identifier(id))
            .accessibilityLabel(label + " " + title)
            .helpTag(label + " " + title)
            .disabled(track.map { !session.canPerformTrackMenuCommand(command, trackID: $0.id) } ?? true)
    }
}

/// Stage a drag until mouse-up, so one continuous gesture produces one undo
/// item. Keyboard and accessibility increments commit without a mouse event.
private struct MixerFader: View {
    let name, id: String
    let value: Double
    let limits: ClosedRange<Double>
    let set: (Double, Double) -> Void
    @State private var original: Double?
    @State private var drag: Double?

    var body: some View {
        let position = Binding(get: { drag ?? value }, set: { next in
            if original == nil { set(min(limits.upperBound, max(limits.lowerBound, next)), value) }
            else { drag = next }
        })
        VStack(spacing: 3) {
            HStack {
                Text(name)
                Spacer(minLength: 4)
                TextField(name, value: position, format: .number.grouping(.never).precision(.fractionLength(0...2)))
                    .labelsHidden().multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(id)
                    .frame(width: 65)
            }
            Slider(value: position, in: limits, step: 0.1) {
                Text(name)
            } onEditingChanged: { editing in
                if editing { original = value }
                else {
                    if let drag, let original { set(drag, original) }
                    drag = nil
                    original = nil
                }
            }.labelsHidden().accessibilityIdentifier(id + ".slider")
        }.frame(height: 51)
    }
}
