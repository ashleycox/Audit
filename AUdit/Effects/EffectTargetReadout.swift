import SwiftUI

struct EffectTargetReadout: View {
    let editor: EditorSession

    var body: some View {
        LabeledContent("Apply to", value: editor.effectTargetSummary)
            .accessibilityElement(children: .combine)
        if let project = editor.projectTarget, project.passage.tracks.count > 1 {
            Text("Measurements use " + editor.displayName).font(.caption)
        }
    }
}

/// Preview routing is part of listening, independent of which channels
/// will receive the edit. Keep this toggle with the playback controls.
struct EffectPreviewContext: View {
    let editor: EditorSession
    @Bindable var audition: EffectAudition
    let identifier: String

    var body: some View {
        if editor.projectTarget != nil || editor.selectedChannels.count < editor.clip.channelCount {
            Toggle(editor.projectTarget == nil ? "Preview with other channels" : "Preview with project mix", isOn: $audition.inContext)
                .accessibilityIdentifier(identifier)
        }
    }
}
