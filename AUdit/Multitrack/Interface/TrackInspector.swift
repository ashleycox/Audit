import SwiftUI

struct TrackInspector: View {
    let session: TimelineSession
    let track: TimelineTrack
    @Environment(\.dismiss) private var dismiss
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

    var body: some View {
        VStack {
            Form {
                Section("Track") {
                    TextField("Name", text: $name)
                    HStack { Toggle("Mute", isOn: $muted); Toggle("Solo", isOn: $solo); Toggle("Lock editing", isOn: $locked) }
                    LabeledContent("Gain (dB)") { TextField("Gain in dB", value: $gain, format: .number).labelsHidden().frame(width: 72) }
                    positionControl(.pan, value: $pan)
                    positionControl(.depth, value: $depth)
                    Button("Track Effects…") { session.editTrackEffects(track.id) }
                        .disabled(track.locked)
                }
                Section("Recording") {
                    Picker("Source", selection: $source) {
                        Text("Choose an input").tag(nil as CaptureSource?)
                        if let source, !session.availableInputs.contains(where: { $0.id == source }) {
                            Text("Unavailable input").tag(Optional(source))
                        }
                        ForEach(session.availableInputs) { item in Text(item.name).tag(Optional(item.id)) }
                    }.onChange(of: source) { _, newSource in
                        channel = 0
                        let available = session.availableInputs.first { $0.id == newSource }?.channels ?? 1
                        channelCount = min(available, session.project.format(of: track) == .stereo ? 2 : 1)
                    }
                    if let source, let choice = session.availableInputs.first(where: { $0.id == source }) {
                        Picker("First channel", selection: $channel) {
                            ForEach(0..<choice.channels, id: \.self) { index in Text((index + 1).formatted()).tag(index) }
                        }.onChange(of: channel) { _, index in channelCount = min(channelCount, choice.channels - index) }
                        Picker("Channel count", selection: $channelCount) {
                            ForEach(1...max(1, choice.channels - channel), id: \.self) { Text($0.formatted()).tag($0) }
                        }
                    }
                    Toggle("Arm for recording", isOn: $armed).disabled(source == nil || locked)
                    if source?.isHardware == true {
                        Toggle("Monitor input through track effects", isOn: $monitor)
                    }
                    Button("Refresh Inputs") { Task { await session.refreshInputs() } }
                }
                if !track.regions.isEmpty {
                    Section("Clips") {
                        ForEach(track.regions.sorted(by: { $0.start < $1.start })) { region in
                            Button {
                                session.selectedRegion = region.id
                                session.selection = region.start..<region.end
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
        .sheet(item: $clip) { region in ClipInspector(session: session, trackID: track.id, region: region) }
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
        let route = source.map { RecordingRoute(source: $0, firstChannel: channel, channels: channelCount) }
        session.updateTrack(track.id, action: "Track Settings") {
            $0.name = name
            $0.gainDB = gain
            if $0.pan != pan { $0.stereoPanning = true }
            $0.pan = pan
            $0.depth = depth
            $0.muted = muted
            $0.solo = solo
            $0.locked = locked
            $0.armed = armed && route != nil && !locked
            // Direct input monitoring is available only for a hardware device. Clear the saved
            // monitor flag when assigning another source.
            if source?.isHardware == true { $0.monitorsInput = monitor } else { $0.monitorsInput = false }
            $0.input = route
        }
        dismiss()
    }
}
