import SwiftUI

struct EditorPeakMeter: View {
    let name: String
    var shortName: String? = nil
    let current: Float
    let held: Float
    var floor = -60
    var showsBar = true
    private var display = EditorDisplay()

    // Keep the clip indicator visible while a full-scale peak is held, even if the
    // instantaneous bar has dropped.
    private var clipped: Bool { max(current, held) >= 1 }
    private var showsClip: Bool { display.showClipping && clipped }
    private var heldText: String { ChannelLevels.label(held) + " dBFS" }

    var body: some View {
        HStack(spacing: 4) {
            if let shortName { Text(shortName).font(display.timeFont) }
            if showsBar {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(clipped ? Color.red : Color.accentColor)
                            .frame(width: geometry.size.width * MeterHold.fraction(current, floor: floor))
                    }
                }
                .frame(minWidth: 16, maxWidth: .infinity)
                .frame(height: display.enlarged ? 8 : 5)
            }
            if showsClip {
                Text("CLIP")
                    .font(display.font.weight(.bold))
                    .padding(.horizontal, 3)
                    .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
            }
            if display.numericMeters || showsClip || !showsBar {
                Text(heldText).font(display.timeFont).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(ChannelLevels.label(current)) dBFS, peak hold \(heldText)" + (clipped ? ", clipped" : ""))
        .helpTag("\(name). Held peak \(heldText)." + (clipped ? " Reached full scale." : ""))
    }
}
