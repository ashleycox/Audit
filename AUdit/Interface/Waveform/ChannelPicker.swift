import SwiftUI

struct ChannelPicker: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Channels").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<session.clip.channelCount, id: \.self) { channel in
                        let title = session.clip.channelCount == 2 ? (channel == 0 ? "Left" : "Right") : "Channel \(channel + 1)"
                        Toggle(title, isOn: Binding(get: { session.selectedChannels.contains(channel) },
                                                    set: { _ in session.toggleChannel(channel) }))
                            // Apply changes immediately to the editor while keeping at least
                            // one channel selected. Done closes the picker once the target
                            // is set.
                            .disabled(session.selectedChannels == [channel])
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(idealHeight: min(260, CGFloat(session.clip.channelCount) * 32))
            HStack {
                Button("Select All") { session.perform(.allChannels) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 300).shortcutScope("Channel Selection")
    }
}
