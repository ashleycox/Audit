import SwiftUI

struct LiveRecordingCaptionView: View {
    let text: String
    let mark: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                ScrollView(.vertical) {
                    CaptionDisplay(text: text).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Live recording caption").accessibilityValue(text)
                }.frame(idealHeight: 72, maxHeight: 88)
                // Place a marker at the latest captured sample while the caption continues to update.
                Button("Set Recording Marker", action: mark)
                    .accessibilityLabel("Set recording marker").accessibilityIdentifier("recording.markCaptionCue")
                    .helpTag("Record a marker at the latest captured sample.")
            }
        }
    }
}
