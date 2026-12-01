import SwiftUI

struct EffectTargetReadout: View {
    let editor: EditorSession
    @Bindable var audition: EffectAudition
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Apply to", value: editor.effectTargetSummary)
                .accessibilityElement(children: .combine)
            if let project = editor.projectTarget, project.passage.tracks.count > 1 {
                Text("Measurements use " + editor.displayName).font(.caption)
            }
            // The context toggle changes audition output when there is a project mix or an
            // unselected channel to hear. Applying the effect still uses the displayed
            // target.
            if editor.projectTarget != nil || editor.selectedChannels.count < editor.clip.channelCount {
                Toggle(editor.projectTarget == nil ? "Preview with other channels" : "Preview with project mix", isOn: $audition.inContext)
                    .accessibilityIdentifier(identifier)
            }
        }
    }
}
