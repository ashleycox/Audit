import SwiftUI

struct AnalysisClippingRepairView: View {
    static let scope = "Repair Clipping"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("clippingRepair.original", "Play Original"), ("clippingRepair.preview", "Preview Repair"), ("clippingRepair.stop", "Stop"),
        ("clippingRepair.cancel", "Cancel"), ("clippingRepair.apply", "Apply Repair")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1) })

    let model: AnalysisWorkspace
    let repair: AnalysisClippingRepair

    private var time: String {
        let range = repair.target.range, rate = repair.target.clip.sampleRate, offset = repair.target.projectOffset
        // Add the source offset before formatting the preview interval so the readout uses document
        // time.
        return EditorTime.string(frame: range.lowerBound + offset, rate: rate) + " to "
            + EditorTime.string(frame: range.upperBound + offset, rate: rate)
    }

    var body: some View {
        let frames = repair.target.range.count
        VStack(alignment: .leading, spacing: 12) {
            Text("Repair Clipping").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            LabeledContent("Target", value: repair.target.label)
            LabeledContent("Range", value: time + " · \(frames.formatted()) \(frames == 1 ? "frame" : "frames")")
            Text("Reconstructed peaks can exceed full scale. Both previews use the same reduced level. Leave headroom before export.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Play Original") { model.auditionClippingRepair(repair, original: true) }
                    .disabled(!model.current || model.busy)
                    .accessibilityIdentifier("clippingRepair.original")
                Button("Preview Repair") { model.auditionClippingRepair(repair, original: false) }
                    .disabled(!model.current || model.busy)
                    .accessibilityIdentifier("clippingRepair.preview")
                Button("Stop") { model.stopPreview() }.disabled(!model.previewing)
                    .accessibilityIdentifier("clippingRepair.stop")
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { model.dismissClippingRepair() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("clippingRepair.cancel")
                Button("Apply Repair") { model.applyClippingRepair(repair) }
                    .disabled(!model.current || model.busy).accessibilityIdentifier("clippingRepair.apply")
            }
        }
        .padding(16).frame(width: 430)
        .shortcutScope(Self.scope)
    }
}
