import SwiftUI

@MainActor extension SettingEntry {
    static var trackEntries: [Self] {
        var entries: [Self] = []
        func add(_ key: String, _ name: String, _ factory: Any, _ keywords: String = "") {
            let appearance = key.hasPrefix("trackHeader.") || key == "newTrack.headers" || key == "newTrack.height"
            entries.append(Self(pane: appearance ? .display : .templates, key: key, label: name, factory: factory, keywords: keywords))
        }
        add("newTrack.prefix", "Track name prefix", "Track", "numbering")
        add("newTrack.numberImports", "Number imported tracks instead of using filenames", false)
        add("newTrack.format", "New track channels", TrackFormat.mono.rawValue, "mono stereo format")
        add("newTrack.height", "New track height", 0, "lane size automatic")
        add("newTrack.headers", "Expand track headers when opening a project", true)
        add("newTrack.interpolation", "Automation between points", MixEnvelope.Ramp.linear.rawValue, "ramp interpolation")
        add("newTrack.linked", "Link moves on new tracks", false, "group clips")
        add("newClip.overlap", "When moving new clips", ClipOverlap.mix.rawValue, "overlap ripple")
        add("trackHeader.mute", "Show Mute in track headers", true)
        add("trackHeader.solo", "Show Solo in track headers", true)
        add("trackHeader.arm", "Show input setup and arm in track headers", true)
        add("trackHeader.settings", "Show Track Settings in track headers", true)
        add("trackHeader.meter", "Show level meter in track headers", true)
        return entries
    }
}

struct TrackDefaultsSettings: View {
    @AppStorage("newTrack.prefix") private var prefix = "Track"
    @AppStorage("newTrack.numberImports") private var numberImports = false
    @AppStorage("newTrack.format") private var format = TrackFormat.mono
    @AppStorage("newTrack.linked") private var linked = false
    @AppStorage("newTrack.interpolation") private var ramp = MixEnvelope.Ramp.linear
    @AppStorage("newClip.overlap") private var overlap = ClipOverlap.mix

    var body: some View {
        SettingsSection(.newTracks) {
            Picker("New track channels", selection: $format) {
                Text("Mono").tag(TrackFormat.mono)
                Text("Stereo").tag(TrackFormat.stereo)
            }.settingIdentifier("newTrack.format")
            TextField("Track name prefix", text: $prefix).settingIdentifier("newTrack.prefix")
            Toggle("Number imported tracks instead of using filenames", isOn: $numberImports)
                .settingIdentifier("newTrack.numberImports")
            Toggle("Link moves on new tracks", isOn: $linked).settingIdentifier("newTrack.linked")
            Text("Tracks imported together form a group. A new empty track joins the selected track’s group if it has one.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("When moving new clips", selection: $overlap) {
                ForEach(ClipOverlap.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier("newClip.overlap")
            Picker("Automation between points", selection: $ramp) {
                ForEach(MixEnvelope.Ramp.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier("newTrack.interpolation")
            Text("New clips use the fade lengths and curves in Editing. A zero length leaves that edge unfaded.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct TrackAppearanceSettings: View {
    @AppStorage("newTrack.height") private var height = 0
    @AppStorage("newTrack.headers") private var headers = true
    private var display = TrackHeaderDisplay()

    var body: some View {
        SettingsSection(.headers) {
            Picker("New track height", selection: $height) {
                Text("Automatic").tag(0)
                ForEach(Array(stride(from: 64, through: 280, by: 12)), id: \.self) { Text("\($0) points").tag($0) }
            }.settingIdentifier("newTrack.height")
            Toggle("Expand track headers when opening a project", isOn: $headers).settingIdentifier("newTrack.headers")
            Toggle("Show Mute in track headers", isOn: display.$mute).settingIdentifier("trackHeader.mute")
            Toggle("Show Solo in track headers", isOn: display.$solo).settingIdentifier("trackHeader.solo")
            Toggle("Show input setup and arm in track headers", isOn: display.$arm).settingIdentifier("trackHeader.arm")
            Toggle("Show Track Settings in track headers", isOn: display.$settings).settingIdentifier("trackHeader.settings")
            Toggle("Show level meter in track headers", isOn: display.$meter).settingIdentifier("trackHeader.meter")
        }
    }
}
