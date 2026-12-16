import SwiftUI

struct EditorPeakMeter: View {
    let name: String
    var shortName: String? = nil
    let current: Float
    let held: Float?
    var showsBar = true
    var showsNumber = false
    var profile = MeterProfile()
    var liveOverload: Bool?
    var heldOverload: Bool?
    private var display = EditorDisplay()

    private var live: Bool { liveOverload ?? (current >= 1) }
    private var heldClip: Bool { heldOverload ?? ((held ?? 0) >= 1) }
    private var clipped: Bool { live || heldClip }
    private var showsClip: Bool { display.showClipping && clipped }

    /// The fill and numeric level follow the signal. The narrow tick stays at
    /// the maximum, independently of the live and latched overload indicators.
    private var levelBar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(live ? Color.red : Color.accentColor)
                    .frame(width: width * MeterHold.fraction(current, floor: profile.floor))
                if let reference = profile.referenceFraction {
                    Rectangle().fill(.secondary).frame(width: 1).offset(x: max(0, width - 1) * reference)
                }
                if let held, held > 0 {
                    Rectangle().frame(width: 2)
                        .offset(x: max(0, width - 2) * MeterHold.fraction(held, floor: profile.floor))
                }
            }
        }
        .frame(minWidth: 12, maxWidth: .infinity)
        .frame(height: display.enlarged ? 8 : 5)
    }

    var body: some View {
        let details = profile.reading(current: current, held: held, liveOverload: live, heldOverload: heldClip)
        HStack(spacing: 4) {
            if let shortName { Text(shortName).font(display.timeFont).fixedSize() }
            if showsBar { levelBar }
            if showsClip {
                Text(live ? "CLIP" : "HELD")
                    .font(display.font.weight(.bold))
                    .padding(.horizontal, 2)
                    .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
            }
            if display.numericMeters || showsNumber || !showsBar {
                Text(profile.label(current)).font(display.timeFont).layoutPriority(1)
            } else {
                Text(profile.unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        // Expose one named, read-only level. Without the trait AppKit
        // presents the custom bar as an unknown object to VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(name)
        .accessibilityValue(details)
        .helpTag("\(name). \(details).")
        .accessibilityHint("")
    }
}

/// A distinct button keeps a meter readable to VoiceOver even when there is
/// nothing to clear. The identifier belongs to the signal, never its level.
struct MeterHoldResetButton: View {
    let label: String
    let identifier: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(label, systemImage: "arrow.counterclockwise", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 18)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
            .helpTag(label).accessibilityHint("")
            .disabled(!enabled)
    }
}
