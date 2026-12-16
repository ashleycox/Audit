import SwiftUI

struct WaveformRackInformation: View {
    let document: SoundDocument
    let editor: EditorSession
    let job: ToolWork

    var body: some View {
        if let rack = editor.clip.rack {
            Section("Effects Rack on this Mac") {
                let plan = rack.plan
                let state = plan.bypassed ? "Bypassed" : plan.frozen ? "Frozen" : "Active"
                LabeledContent("Rack", value: "\(state) · \(plan.steps.count) \(plan.steps.count == 1 ? "step" : "steps")")
                Text("The audio file plays the saved mix. Save As keeps an editable rack for the new file on this Mac. Moving the file elsewhere leaves the original and the rack settings behind. Clearing saved sessions keeps rack originals.")
                    .fixedSize(horizontal: false, vertical: true)
                renderedCopy
            }
        } else if let missing = document.unavailableRack.withLock({ $0 }) {
            Section("Effects Rack unavailable") {
                if missing.plan != nil {
                    Text("The saved mix still plays. Locate the dry original for \(missing.name) to rebuild its rack in a new document. Compare it with the saved mix before saving.")
                    Button("Locate Original…") { recover(missing) }
                        .accessibilityIdentifier("rack.locate")
                } else {
                    Text("The local rack settings could not be read. Restore the Waveform Racks folder in AUdit’s Application Support folder from a backup, then reopen the file.")
                }
                renderedCopy
            }
        }
    }

    /// Work on a copy of the rendered samples. Saving this new document
    /// cannot install a rack or carry the dry recording to the recipient.
    static func rendered(_ clip: AudioClip) -> AudioClip {
        var audio = clip
        audio.rack = nil
        return audio
    }

    private var renderedCopy: some View {
        Button("New Rendered Copy") {
            do { try ToolDocuments.open(Self.rendered(editor.clip), name: "Rendered " + editor.displayName) }
            catch { job.outputs = [.init(text: error.localizedDescription)] }
        }
        .accessibilityIdentifier("rack.copy")
        .disabled(editor.isBusy || editor.clip.frameCount == 0)
        .helpTag("Open the current sound without the rack in a new document. Save it to share the audio.")
    }

    private func recover(_ missing: WaveformSession.MissingRack) {
        let panel = NSOpenPanel()
        panel.title = "Locate Original"
        panel.message = "Choose the original used before applying the rack to \(missing.name)."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1, defaults: editor.defaults) { job in
                job.activity = "Rebuilding rack…"
                let recovered = try await missing.recovering(from: url)
                try Task.checkCancellation()
                try ToolDocuments.open(recovered, name: "Recovered " + missing.name)
            }
        }
    }
}
