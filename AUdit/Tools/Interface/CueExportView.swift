import SwiftUI

struct CueExportView: View {
    let job: ToolWork
    @State private var draft: AudioSequence
    @State private var editing = false

    init(clip: AudioClip, cues: [Int], name: String, job: ToolWork) {
        self.job = job
        _draft = State(initialValue: AudioSequence(clip: clip, cues: cues, name: name, use: .split, settings: .defaults(for: .wave)))
    }

    var body: some View {
        let review = draft.review
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.title).font(.headline)
            SequenceOrderList(review: review, selected: .constant(nil)).frame(minHeight: 80)
            ExportEncodingPicker(settings: $draft.settings).disabled(job.running)
            ToolResults(job: job)
            HStack {
                Button("Review Sequence…") { editing = true }
                    .accessibilityIdentifier("sequence.edit").disabled(job.running)
                Spacer()
                Button("Export Sections to Folder…") { chooseDestination(review: review) }
                    .keyboardShortcut(.defaultAction).disabled(job.running || !review.valid || draft.tracks.count < 2)
            }
        }.padding(16).frame(minWidth: 402, minHeight: 280)
            .sheet(isPresented: $editing) {
                SequenceEditor(draft: draft, job: job) { draft = $0 }
            }
    }

    private func chooseDestination(review: SequenceReview) {
        // Freeze both the order and the numbered names while the picker
        // is open. The writer claims any new suffix exclusively.
        let snapshot = draft
        ToolPanels.folder { folder in
            job.run(count: review.entries.count) { progress in
                for (index, row) in review.entries.enumerated() {
                    try Task.checkCancellation()
                    progress.activity = row.output
                    let url = try await snapshot.writeSection(index, output: row.output, folder: folder)
                    progress.outputs.append(.init(text: url.lastPathComponent, file: url))
                    progress.completed += 1
                }
            }
        }
    }
}
