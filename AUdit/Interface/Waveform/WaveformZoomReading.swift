import SwiftUI

/// Use backing pixels for a true 1:1 view on Retina displays. The
/// visible range and anchor remain in sample frames across resizes.
struct WaveformZoomReading: View {
    let session: EditorSession
    var expanded: Bool

    var body: some View {
        let range = session.visibleRange
        let units = (Double(range.count) / session.clip.sampleRate)
            .formatted(.number.grouping(.never).precision(.fractionLength(0...7))) + " s"
        let pixels = max(1, session.navigation.waveformPixels)
        let density = (Double(range.count) / Double(pixels)).formatted(.number.precision(.significantDigits(1...5)))
        let amplitude = session.navigation.amplitudeScale.formatted(.number.precision(.significantDigits(1...5)))
        let anchor = session.navigation.zoomAnchor ?? session.zoomCentre
        let description = "\(units) visible, \(density) frames per pixel, anchor frame \(anchor), amplitude \(amplitude)×"
        Button { session.perform(.specifyZoom) } label: {
            ViewThatFits(in: .horizontal) {
                if expanded {
                    HStack(spacing: 5) {
                        Text(units)
                        Text(density + " fr/px").foregroundStyle(.secondary)
                        if session.navigation.amplitudeScale != 1 { Text("↕ " + amplitude + "×") }
                    }.fixedSize()
                }
                Text(units).fixedSize()
                Image(systemName: "magnifyingglass")
            }
        }
        .font(.callout.monospacedDigit())
        .accessibilityLabel("Specify Zoom").accessibilityValue(description)
        // The pointer needs the full reading when only the icon fits.
        // VoiceOver already has it as the button's value.
        .hoverHelpTag(description)
        .accessibilityIdentifier(EditorCommand.specifyZoom.rawValue)
        .disabled(!session.canPerform(.specifyZoom))
    }
}
