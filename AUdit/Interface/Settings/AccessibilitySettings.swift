import AVFAudio
import SwiftUI

struct AccessibilitySettings: View {
    var defaults = UserDefaults.standard
    @AppStorage("announceTimes") private var announceTimes = false
    @AppStorage("spokenTimeUnits") private var spokenTimeUnits = "seconds"
    @AppStorage("spokenPrecision") private var precision = 3
    @AppStorage("spokenFieldOrder") private var order = SpokenField.defaultOrder
    @AppStorage("heldSeekSeconds") private var heldInterval = 0.0
    @AppStorage("spokenMeterSeconds") private var meterInterval = 3.0
    @AppStorage("clippingRepeatSeconds") private var clipInterval = 0.0
    @AppStorage("waveActivityDB") private var activity = -60
    @AppStorage(EditStatusWindow.enabledKey) private var editStatus = false
    @AppStorage(EditStatusWindow.refreshKey) private var liveStatus = false
    @AppStorage(EditStatusWindow.unitsKey) private var statusUnits = "time"
    @AppStorage(HelpTags.preference) private var helpTags = true
    @AppStorage(EditorSpeech.Policy.detailed) private var detailed = false
    @AppStorage(EditorSpeech.Policy.coalesce) private var coalesce = false
    @AppStorage(EditorSpeech.Policy.quiet) private var quiet = false
    @AppStorage(EditorSpeech.Policy.priority) private var priority = true
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var exampleVoice: AVSpeechSynthesizer?

    var body: some View {
        Form {
            Section("Help and edit status") {
                Toggle("Show help tags", isOn: $helpTags).settingIdentifier(HelpTags.preference)
                    .helpTag("Show a short explanation when you point at a command or control.")
                Toggle("Enable Edit Status readout", isOn: $editStatus).settingIdentifier(EditStatusWindow.enabledKey)
                    .helpTag("Make Show Edit Status available from the Window menu and its shortcut.")
                Toggle("Update Edit Status during playback", isOn: $liveStatus)
                    .disabled(!editStatus).settingIdentifier(EditStatusWindow.refreshKey)
                    .helpTag("Follow the playhead automatically. Turn this off to read a stable snapshot.")
                Picker("Edit Status positions", selection: $statusUnits) {
                    Text("Time").tag("time")
                    Text("Sample frames").tag("frames")
                }.disabled(!editStatus).settingIdentifier(EditStatusWindow.unitsKey)
                    .helpTag("Choose the units used for the playhead and selection in Edit Status.")
            }
            SettingsSection(.announcements) {
                Toggle("Detailed edit confirmations", isOn: $detailed).settingIdentifier(EditorSpeech.Policy.detailed)
                Toggle("Combine repeated announcements", isOn: $coalesce).settingIdentifier(EditorSpeech.Policy.coalesce)
                Toggle("Pause routine announcements during playback", isOn: $quiet).settingIdentifier(EditorSpeech.Policy.quiet)
                Toggle("Give recording warnings priority", isOn: $priority).settingIdentifier(EditorSpeech.Policy.priority)
                Text("Requested readings, input warnings and clipping alerts remain available during playback.")
                    .font(.callout).foregroundStyle(.secondary)
                AnnouncementPreferences(defaults: defaults, preview: previewAnnouncements)
                Toggle("Include times when setting brackets or markers", isOn: $announceTimes)
                    .accessibilityIdentifier("Include times when setting markers")
                    .projectSetting("announceTimes")
                Picker("Held seek announcements", selection: $heldInterval) {
                    Text("First and final position").tag(0.0)
                    ForEach([0.25, 0.5, 1, 2], id: \.self) { Text("Also every \($0.formatted()) s").tag($0) }
                }.settingIdentifier("heldSeekSeconds")
                Picker("Meter reading interval", selection: $meterInterval) {
                    ForEach([0.5, 1, 3, 5, 10], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                }.settingIdentifier("spokenMeterSeconds")
                Picker("Repeat clipping warnings", selection: $clipInterval) {
                    Text("Once until reset").tag(0.0)
                    ForEach([1.0, 3, 5, 10, 30], id: \.self) { Text("Every \($0.formatted()) s").tag($0) }
                }.settingIdentifier("clippingRepeatSeconds")
            }
            SettingsSection(.spokenPosition) {
                Picker("Spoken positions", selection: $spokenTimeUnits) {
                    Text("Seconds").tag("seconds")
                    Text("Sample frames").tag("frames")
                }.settingIdentifier("spokenTimeUnits")
                if spokenTimeUnits == "seconds" {
                    Picker("Maximum decimal places", selection: $precision) {
                        ForEach(0...6, id: \.self) { Text($0.formatted()).tag($0) }
                    }.settingIdentifier("spokenPrecision")
                }
                let fields = SpokenField.ordered(order)
                if navigation?.project != nil {
                    Text("Spoken field order").frame(maxWidth: .infinity, alignment: .leading)
                        .projectSetting("spokenFieldOrder")
                }
                ForEach(fields, id: \.self) { field in
                    LabeledContent {
                        if field != .time { SpokenFieldToggle(field: field) }
                        ForEach([-1, 1], id: \.self) { offset in
                            let index = fields.firstIndex(of: field) ?? 0
                            // Only adjacent swaps change the speech order. Disable movement
                            // at either end so the same field cannot be inserted twice or
                            // disappear.
                            let other = index + offset
                            Button("Move " + field.title + (offset < 0 ? " earlier" : " later"),
                                   systemImage: offset < 0 ? "chevron.up" : "chevron.down") {
                                var next = fields
                                next.swapAt(index, other)
                                order = next.map(\.rawValue).joined(separator: ",")
                            }
                            .buttonStyle(.borderless).labelStyle(.iconOnly)
                            .accessibilityIdentifier("spoken.order." + field.rawValue + (offset < 0 ? ".up" : ".down"))
                            .disabled(!fields.indices.contains(other))
                        }
                    } label: { Text(field.title) }
                }
                // Resolve from the visible bindings, including order changes
                // and context switches, without using the active document.
                LabeledContent("Example") {
                    Text(positionExample).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Button("Hear Example") { speakExample(positionExample) }
                    .accessibilityIdentifier("speech.hearExample")
            }
            SettingsSection(.description) {
                Picker("Activity threshold", selection: $activity) {
                    ForEach([-96, -80, -72, -60, -48, -36, -24], id: \.self) { Text("\($0) dBFS").tag($0) }
                }.settingIdentifier("waveActivityDB")
                Button("Hear Waveform Example") {
                    let time = EditorTime.spoken(60_012, rate: 48_000, units: spokenTimeUnits, precision: precision)
                    speakExample("First sample above \(activity) dBFS at " + time)
                }.accessibilityIdentifier("speech.previewWaveform")
            }
        }
        .formStyle(.grouped)
        .onDisappear { exampleVoice?.stopSpeaking(at: .immediate) }
    }

    // Each of these preferences can change while this form stays open.
    // Reading the bindings also keeps the silent example up to date.
    @AppStorage(SpokenField.cue.preference) private var exampleCue = false
    @AppStorage(SpokenField.track.preference) private var exampleTrack = false
    @AppStorage(SpokenField.channel.preference) private var exampleChannel = false

    private var positionExample: String {
        let parts = SpokenField.ordered(order).compactMap { field -> String? in
            switch field {
            case .cue: exampleCue ? "Marker Introduction" : nil
            case .track: exampleTrack ? "Narration" : nil
            case .channel: exampleChannel ? "Left channel" : nil
            case .time: EditorTime.spoken(60_012, rate: 48_000, units: spokenTimeUnits, precision: precision)
            }
        }
        return (["Playhead"] + parts).joined(separator: ", ")
    }

    private func previewAnnouncements(_ state: SpeechTransport) {
        let speech = EditorSpeech(defaults: defaults)
        let examples: [String] = SpeechEvent.allCases.compactMap { event in
            // Sample only the events enabled for the chosen transport state. This makes the
            // preview exercise the same preference matrix as the live editor.
            guard event.enabled(in: state, defaults: defaults) else { return nil }
            if quiet && (state == .playing || state == .winding) && event != .clipping { return nil }
            switch event {
            case .start, .finish:
                return speech.positionText(event.rawValue + (announceTimes ? "" : " set"), frame: 60_012, rate: 48_000, includeTime: announceTimes)
                    + (detailed ? ", frame " + 60_012.formatted() : "")
            case .markerAdded: return speech.markerAddedText(frame: 60_012, rate: 48_000)
            case .deletion: return detailed ? "Selection deleted, 100 frames, gap closed" : "Selection deleted"
            case .position: return speech.positionText("Playhead", frame: 60_012, rate: 48_000)
            case .transport: return state.rawValue.capitalized
            case .clipping: return "Left channel clipped"
            case .meter: return "Right channel peak, minus 6 dBFS"
            }
        }
        speakExample(examples.isEmpty ? "Announcements are off while " + state.rawValue : examples.joined(separator: ". "))
    }

    private func speakExample(_ text: String) {
        // Use a VoiceOver announcement when it is running. Otherwise the ordinary speech
        // synthesizer lets the user hear examples independently.
        if NSWorkspace.shared.isVoiceOverEnabled { EditorSpeech(defaults: defaults).speak(text) }
        else {
            let voice = exampleVoice ?? AVSpeechSynthesizer()
            exampleVoice = voice
            voice.stopSpeaking(at: .immediate)
            voice.speak(AVSpeechUtterance(string: text))
        }
    }
}

private struct SpokenFieldToggle: View {
    let field: SpokenField
    @AppStorage private var enabled: Bool

    init(field: SpokenField) {
        self.field = field
        _enabled = AppStorage(wrappedValue: false, field.preference)
    }

    var body: some View {
        Toggle("Speak " + field.title, isOn: $enabled)
            .settingIdentifier(field.preference)
    }
}
