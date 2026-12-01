import SwiftUI

struct BatchSplitPreviewView: View {
    @Bindable var setup: BatchSplitSetup
    @State private var movingCut: BatchSplitSetup.CutAdjustment?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Batch Preview").font(.headline).accessibilityAddTraits(.isHeader)
            if let preview = setup.preview {
                Text(summary)
                HStack(alignment: .top, spacing: 12) {
                    files(preview.entries, cleared: Set(preview.clearedAdjustments)).frame(maxWidth: .infinity)
                    cuts.frame(minWidth: 160, idealWidth: 174, maxWidth: 224)
                }
                HStack(spacing: 8) {
                    Button("Listen to Cut") { setup.listenToCut() }
                        .disabled(!setup.canListen)
                        .accessibilityIdentifier("batchSplit.listen")
                    Button("Stop Listening") { setup.stopListening() }
                        .disabled(!setup.listening)
                        .accessibilityIdentifier("batchSplit.stopListening")
                    Button("Move Cut…") {
                        // Only offer the move sheet when setup can provide an editable cut and its
                        // allowed interval.
                        guard let adjustment = setup.cutAdjustment else { return }
                        setup.stopListening()
                        movingCut = adjustment
                    }
                    .disabled(setup.cutAdjustment == nil)
                    .accessibilityIdentifier("batchSplit.moveCut")
                    Spacer(minLength: 0)
                }
                if setup.isPreparingAudio {
                    ProgressView("Preparing cut audio…").controlSize(.small)
                } else if setup.listening {
                    Text("Playing cut preview").foregroundStyle(.secondary)
                } else if let message = setup.listeningError {
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Toggle("Move originals to the Trash", isOn: $setup.trashOriginals)
                    .accessibilityIdentifier("batchSplit.trash")
                    .disabled(!preview.entries.contains(where: \.trashEligible))
            } else if setup.job.running {
                if let progress = setup.progress {
                    Text(progress.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: Double(progress.fileNumber - 1), total: Double(progress.fileCount)) {
                        Text("Checking file \(progress.fileNumber.formatted()) of \(progress.fileCount.formatted())")
                    }
                } else {
                    ProgressView("Checking files…")
                }
                Spacer()
            } else {
                Text(setup.job.outputs.last?.text ?? "The preview is unavailable.")
                Spacer()
            }
        }
        .sheet(item: $movingCut) { cut in
            BatchSplitMoveCutView(cut: cut, cancel: { movingCut = nil }) { frame in
                try setup.moveCut(cut, to: frame)
                movingCut = nil
            }
        }
    }

    private var summary: String {
        let summary = setup.previewSummary
        guard let bytes = setup.estimatedOutputBytes else { return summary }
        return summary + " Estimated output " + bytes.formatted(.byteCount(style: .file)) + "."
    }

    private func files(_ entries: [BatchSplit.Preview.Entry], cleared: Set<URL>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Files").font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
            List(entries, id: \.file, selection: $setup.selectedPreviewFile) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.file.lastPathComponent).lineLimit(3).truncationMode(.middle)
                    Text(details(entry)).font(.callout).foregroundStyle(.secondary)
                    if cleared.contains(entry.file) {
                        Text("Manual cut adjustments cleared").font(.callout).foregroundStyle(.secondary)
                    }
                    Text(entry.trashEligible ? "Eligible for Trash" : (entry.trashIneligibility ?? "Original stays in place"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .helpTag(entry.file.path(percentEncoded: false))
                .accessibilityElement(children: .combine)
                .accessibilityHint(entry.file.path(percentEncoded: false))
                .tag(entry.file)
            }
            .accessibilityLabel("Preview files")
            .accessibilityIdentifier("batchSplit.previewFiles")
            .background {
                BatchSplitControlAccess(id: "batchSplit.previewFiles", label: "Preview files", control: .list)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func details(_ entry: BatchSplit.Preview.Entry) -> String {
        if let problem = entry.problem { return problem }
        guard let plan = entry.plan else { return "Preview unavailable." }
        let parts = "\(plan.count.formatted()) pieces"
        guard let bytes = entry.estimatedBytes else { return parts }
        return parts + " · about " + bytes.formatted(.byteCount(style: .file))
    }

    private var cuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cuts").font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
            if let entry = setup.selectedPreviewEntry, let plan = entry.plan, let rate = entry.sampleRate {
                List(1..<plan.count, id: \.self, selection: $setup.selectedCut) { number in
                    let frame = plan[number - 1].upperBound
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cut \(number.formatted())").accessibilityLabel("Cut \(number.formatted())")
                        Text(EditorTime.string(frame: frame, rate: rate)).monospacedDigit()
                            .accessibilityLabel("\(EditorTime.spoken(frame, rate: rate, units: "seconds")), sample frame \(frame.formatted())")
                        if let name = entry.cutName(at: number), !name.isEmpty {
                            Text(name).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .tag(number)
                }
                .accessibilityLabel("Proposed cuts")
                .accessibilityIdentifier("batchSplit.previewCuts")
                .background {
                    BatchSplitControlAccess(id: "batchSplit.previewCuts", label: "Proposed cuts", control: .list)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            } else {
                Text("No cuts for the selected file.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
