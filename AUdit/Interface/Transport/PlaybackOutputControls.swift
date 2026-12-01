import SwiftUI

struct PlaybackOutputControls: View {
    private let output = PlaybackOutput.shared
    var body: some View {
        Form {
            // Changing one output level goes through the shared route with the other level
            // preserved. These controls affect monitoring of playback, independent of the
            // edited samples.
            Slider(value: Binding(get: { output.volume }, set: { output.set(volume: $0, balance: output.balance) }), in: 0...1) {
                Text("Playback volume")
            }.accessibilityValue(output.volume.formatted(.percent)).accessibilityIdentifier("playbackOutput.volume")
                .helpTag("Set the listening volume for playback.")
            Slider(value: Binding(get: { output.balance }, set: { output.set(volume: output.volume, balance: $0) }), in: -1...1) {
                Text("Left/right balance")
            }.accessibilityValue(output.balance == 0 ? "Centre" : "\(abs(output.balance).formatted(.percent)) \(output.balance < 0 ? "left" : "right")")
                .accessibilityIdentifier("playbackOutput.balance").helpTag("Shift playback towards the left or right output.")
            PlaybackChannelModePicker(selection: Binding(get: { output.channelMode }, set: { output.setChannelMode($0) }))
            Button("Restore Full Volume and Centre Balance") { output.set(volume: 1, balance: 0) }
                .accessibilityIdentifier("playbackOutput.resetLevels").helpTag("Set playback volume to full and balance to centre.")
        }.formStyle(.grouped).frame(minWidth: 420, minHeight: 200)
            .shortcutScope("Playback Output")
            .onAppear { output.refreshChannelMode() }
    }
}

struct PlaybackChannelModePicker: View {
    @Binding var selection: PlaybackChannelMode

    var body: some View {
        Picker("Playback channel mode", selection: $selection) {
            ForEach(PlaybackChannelMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .accessibilityIdentifier(PlaybackChannelMode.key)
        .helpTag("Set how the playback output routes stereo audio. Keep each side separate, mix both, or send one side to both outputs.")
    }
}
