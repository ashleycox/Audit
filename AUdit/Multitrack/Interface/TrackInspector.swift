import SwiftUI

struct TrackInspector: View {
    let session: TimelineSession
    let track: TimelineTrack
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var name: String
    @State private var gain: Double
    @State private var depth: Double
    @State private var pan: Double
    @State private var muted: Bool
    @State private var solo: Bool
    @State private var locked: Bool
    @State private var armed: Bool
    @State private var monitor: Bool
    @State private var source: CaptureSource?
    @State private var channel: Int
    @State private var channelCount: Int
    @State private var clip: TimelineRegion?

    init(session: TimelineSession, track: TimelineTrack) {
        self.session = session
        self.track = track
        _name = State(initialValue: track.name)
        _gain = State(initialValue: track.gainDB)
        _depth = State(initialValue: track.depth)
        _pan = State(initialValue: track.pan)
        _muted = State(initialValue: track.muted)
        _solo = State(initialValue: track.solo)
        _locked = State(initialValue: track.locked)
        _armed = State(initialValue: track.armed)
        _monitor = State(initialValue: track.monitorsInput)
        _source = State(initialValue: track.input?.source)
        _channel = State(initialValue: track.input?.firstChannel ?? 0)
        _channelCount = State(initialValue: track.input?.channels ?? (session.project.format(of: track) == .stereo ? 2 : 1))
    }

    private var route: RecordingRoute? {
        source.map { RecordingRoute(source: $0, firstChannel: channel, channels: channelCount) }
    }

    var body: some View {
        VStack {
            Form {
                Section(session.trackNames[track] == track.name ? "Track" : session.trackNames[track]) {
                    TextField("Name", text: $name).focused($nameFocused)
                    HStack(spacing: 18) {
                        Toggle("Mute", isOn: $muted)
                        Toggle("Solo", isOn: $solo)
                        Toggle("Lock editing", isOn: $locked)
                    }
                    .toggleStyle(.checkbox)
                    LabeledContent("Gain (dB)") { TextField("Gain in dB", value: $gain, format: .number).labelsHidden().frame(width: 72) }
                    positionControl(.pan, value: $pan)
                    positionControl(.depth, value: $depth)
                    Button("Track Effects…") { session.editTrackEffects(track.id) }
                        .disabled(track.locked)
                }
                Section("Recording") {
                    Picker("Input", selection: $source) {
                        Text("Choose an input").tag(nil as CaptureSource?)
                        if let source, !session.availableInputs.contains(where: { $0.id == source }) {
                            Text("Unavailable input").tag(Optional(source))
                        }
                        ForEach(session.availableInputs) { item in Text(item.name).tag(Optional(item.id)) }
                    }.accessibilityIdentifier("Source").onChange(of: source) { _, newSource in
                        if newSource == nil { armed = false }
                        channel = 0
                        let available = session.availableInputs.first { $0.id == newSource }?.channels ?? 1
                        channelCount = min(max(1, available), session.project.format(of: track) == .stereo ? 2 : 1)
                    }
                    if let source, let choice = session.availableInputs.first(where: { $0.id == source }) {
                        channelPickers(for: choice)
                    }
                    // A saved device can vanish while this sheet is open.
                    // Keep disarming possible without silently rerouting it.
                    Toggle("Arm for recording", isOn: $armed)
                        .disabled(locked || (!armed && !session.canUseRecordingRoute(route, available: session.availableInputs)))
                    if source?.isHardware == true {
                        Toggle("Monitor input", isOn: $monitor)
                            .accessibilityIdentifier("Monitor input through track effects")
                    }
                    Button("Refresh Inputs") { Task { await session.refreshInputs() } }
                }
                if !track.regions.isEmpty {
                    Section("Clips") {
                        ForEach(track.regions.sorted(by: { $0.start < $1.start })) { region in
                            Button {
                                // Inspecting a clip is independent of the
                                // current edit range, even on Cancel.
                                clip = region
                            } label: {
                                HStack { Text(region.name); Spacer(); Text(EditorTime.string(frame: region.start, rate: session.rate)).monospacedDigit() }
                            }.accessibilityIdentifier("clip.inspect.\(region.id)")
                                .disabled(locked || track.locked || !session.editingAvailable)
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Button("Remove Track", role: .destructive) { dismiss(); session.removeTracks([track.id]) }.disabled(track.locked)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") { apply() }.keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !(-96...24).contains(gain))
            }.padding(12)
        }
        .frame(minWidth: 400, minHeight: 400, idealHeight: 520).shortcutScope("Track Settings")
        .onAppear { nameFocused = true }
        .sheet(item: $clip) { region in ClipInspector(session: session, trackID: track.id, region: region) }
    }

    /// A device can return with fewer inputs after a format change.
    /// Preserve the saved span and display it explicitly until the user
    /// chooses a valid channel. A refresh must never reroute a take.
    @ViewBuilder private func channelPickers(for choice: InputChoice) -> some View {
        let available = max(0, min(256, choice.channels))
        let validStart = (0..<available).contains(channel)
        let remaining = validStart ? available - channel : 0
        Picker("First channel", selection: $channel) {
            if !validStart {
                Text("Unavailable channel").tag(channel)
            }
            ForEach(0..<available, id: \.self) { index in Text((index + 1).formatted()).tag(index) }
        }
        .onChange(of: channel) { _, index in
            if (0..<available).contains(index) {
                channelCount = min(max(1, channelCount), available - index)
            }
        }
        Picker("Channel count", selection: $channelCount) {
            if channelCount < 1 || channelCount > remaining {
                Text("\(channelCount) unavailable").tag(channelCount)
            }
            ForEach(0..<remaining, id: \.self) { index in Text((index + 1).formatted()).tag(index + 1) }
        }.disabled(!validStart)
    }

    private func positionControl(_ axis: TrackPositionAxis, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(axis.title)
                Spacer()
                TrackPositionField(axis: axis, value: value).frame(width: 56)
                Text("%").accessibilityHidden(true)
                Button(axis.reset) { value.wrappedValue = 0; session.speech.speak(axis.confirmation) }.fixedSize()
            }
            HStack(spacing: 8) {
                Text(axis.lower).fixedSize()
                TrackPositionSlider(axis: axis, value: value)
                Text(axis.upper).fixedSize()
            }.font(.callout)
        }
    }

    private func apply() {
        // Merely inspecting the first track of a waveform must not make
        // an undo entry, start a new project or drop a staged edit review.
        let shouldArm = armed && route != nil && !locked
        let shouldMonitor = source?.isHardware == true && monitor
        guard name != track.name || gain != track.gainDB || pan != track.pan || depth != track.depth
                || muted != track.muted || solo != track.solo || locked != track.locked
                || shouldArm != track.armed || shouldMonitor != track.monitorsInput || route != track.input else {
            dismiss()
            return
        }
        session.updateTrack(track.id, action: "Track Settings") {
            $0.name = name
            $0.gainDB = gain
            if $0.pan != pan { $0.stereoPanning = true }
            $0.pan = pan
            $0.depth = depth
            $0.muted = muted
            $0.solo = solo
            $0.locked = locked
            $0.armed = shouldArm
            // Direct input monitoring is available only for a hardware device. Clear the saved
            // monitor flag when assigning another source.
            $0.monitorsInput = shouldMonitor
            $0.input = route
        }
        dismiss()
    }
}
