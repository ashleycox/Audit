import SwiftUI

struct TransportSettings: View {
    @AppStorage(PausedWindMode.preference) private var pausedWindMode = PausedWindMode.hold
    @AppStorage("rewindSpeed") private var reverse = 3.0
    @AppStorage("fastForwardSpeed") private var forward = 3.0
    // Each numbered play command has a separately configured region. Repeat and preview
    // settings follow below and use the same preferences as dispatch.
    @AppStorage("transport.stopRule") private var stop = PlaybackRules.Stop.here
    @AppStorage("transport.selectionEnd") private var selectionEnd = PlaybackRules.End.finish
    @AppStorage("transport.passPause") private var pause = 0.0
    @AppStorage("playOneRegion") private var playOne = PlaybackRegion.all
    @AppStorage("playTwoRegion") private var playTwo = PlaybackRegion.selection
    @AppStorage("playThreeRegion") private var playThree = PlaybackRegion.continueToEnd
    @AppStorage("markerPreviewSeconds") private var previewSeconds = 3.0
    @AppStorage("cutPreviewLinked") private var linked = true
    @AppStorage("cutPreviewBefore") private var before = 3.0
    @AppStorage("cutPreviewAfter") private var after = 3.0
    @AppStorage(PreviewMeasurements.joinKey) private var joinThreshold = -24.0

    var body: some View {
        Form {
            Section("Navigation") {
                durationField("Bracket preview (seconds)", value: $previewSeconds)
                    .accessibilityIdentifier("Marker preview (seconds)")
                    .projectSetting("markerPreviewSeconds")
                NavigationDistanceField("Seek distance", .seek)
                NavigationDistanceField("Skip distance", .skip)
                Picker("Rewind and fast-forward when paused", selection: $pausedWindMode) {
                    ForEach(PausedWindMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }.settingIdentifier(PausedWindMode.preference)
                speedControl("Rewind speed", value: $reverse, key: "rewindSpeed")
                speedControl("Fast-forward speed", value: $forward, key: "fastForwardSpeed")
            }
            Section("Playback") {
                Picker("Stop", selection: $stop) {
                    ForEach(PlaybackRules.Stop.allCases, id: \.self) { Text($0.rawValue) }
                }.settingIdentifier("transport.stopRule")
                Picker("At the end of a selection", selection: $selectionEnd) {
                    ForEach(PlaybackRules.End.allCases, id: \.self) { Text($0.rawValue) }
                }.settingIdentifier("transport.selectionEnd")
                TextField("Pause between passes (seconds)", value: $pause, format: .number)
                    .settingIdentifier("transport.passPause")
                    .onSubmit { pause = min(60, max(0, pause)) }
            }
            SettingsSection(.cutPreview) {
                Toggle("Use bracket preview duration on both sides of a cut", isOn: $linked)
                    .settingIdentifier("cutPreviewLinked")
                if !linked {
                    durationField("Before cut (seconds)", value: $before).settingIdentifier("cutPreviewBefore")
                    durationField("After cut (seconds)", value: $after).settingIdentifier("cutPreviewAfter")
                }
                TextField("Possible abrupt join threshold (dBFS)", value: $joinThreshold, format: .number)
                    .settingIdentifier(PreviewMeasurements.joinKey)
                    .helpTag("Flag a cut when the change between adjacent samples reaches this level.")
                    .onSubmit { joinThreshold = joinThreshold.isFinite ? min(0, max(-80, joinThreshold)) : -24 }
            }
            SettingsSection(.playRegions) {
                regionPicker(.playOne, selection: $playOne)
                regionPicker(.playTwo, selection: $playTwo)
                regionPicker(.playThree, selection: $playThree)
            }
            ScrubSettings()
            AuditionContextSettings()
        }
        .formStyle(.grouped)
    }

    private func regionPicker(_ command: EditorCommand, selection: Binding<PlaybackRegion>) -> some View {
        VStack(alignment: .leading) {
            Picker(command.title, selection: selection) {
                ForEach(PlaybackRegion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.settingIdentifier(command.rawValue + "Region")
            PlaybackRepeatPicker(command: command)
        }
    }

    private func durationField(_ title: String, value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number)
            .onSubmit { value.wrappedValue = value.wrappedValue.isFinite ? min(3600, max(0.001, value.wrappedValue)) : 3 }
    }

    private func speedControl(_ title: String, value: Binding<Double>, key: String) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                .labelsHidden().shortcutField(key)
                .frame(width: 62).multilineTextAlignment(.trailing)
                .onSubmit { value.wrappedValue = min(16, max(0.125, value.wrappedValue.isFinite ? value.wrappedValue : 3)) }
            Text("×").accessibilityHidden(true)
        }.projectSetting(key)
    }
}

private struct PlaybackRepeatPicker: View {
    let command: EditorCommand
    @AppStorage private var repeats: Int
    init(command: EditorCommand) {
        self.command = command
        _repeats = AppStorage(wrappedValue: 1, command.rawValue + "Repeats")
    }
    var body: some View {
        Stepper(repeats == 0 ? "\(command.title) · Loop until stopped" : "\(command.title) loop passes: \(repeats)", value: $repeats, in: 0...999)
            .accessibilityIdentifier("transport.repeatCount.\(command.rawValue)")
            .accessibilityLabel("\(command.title) loop passes")
            .accessibilityValue(repeats == 0 ? "Until stopped" : repeats.formatted())
            .projectSetting(command.rawValue + "Repeats")
    }
}
