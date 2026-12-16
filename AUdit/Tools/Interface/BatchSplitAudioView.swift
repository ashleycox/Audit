import AppKit
import SwiftUI

struct BatchSplitAudioView: View {
    private struct PendingSplit: Identifiable {
        let id = UUID()
        let folder: URL
        let options: BatchSplitPreset.Options
        let preview: BatchSplit.Preview?
    }

    @Environment(\.locale) private var locale
    @State private var setup: BatchSplitSetup
    @State private var pendingSplit: PendingSplit?
    @State private var editingNames = false
    private let chooseOutputFolder: @MainActor (@escaping (URL) -> Void) -> Void

    init(job: ToolWork, setup: BatchSplitSetup? = nil,
         chooseOutputFolder: @MainActor @escaping (@escaping (URL) -> Void) -> Void = ToolPanels.folder) {
        _setup = State(initialValue: setup ?? BatchSplitSetup(job: job))
        self.chooseOutputFolder = chooseOutputFolder
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The batch keeps one setup model across the form, preview and results. Switch the
            // active content without creating another model.
            if setup.showingResults {
                jobStatus
            } else if setup.showingPreview {
                BatchSplitPreviewView(setup: setup)
            } else {
                configuration
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(minWidth: 480, minHeight: 500)
        .shortcutScope(BatchSplitShortcuts.scope)
        .sheet(item: $pendingSplit) { split in
            BatchSplitTrashConfirmation(cancel: { pendingSplit = nil }) {
                pendingSplit = nil
                setup.start(in: split.folder, options: split.options, trash: true, preview: split.preview)
            }
        }
        .sheet(isPresented: $editingNames) {
            BatchSplitNamesView(naming: setup.naming) {
                setup.naming = $0
                editingNames = false
            }
        }
    }

    private var configuration: some View {
        @Bindable var setup = setup
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Input files").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(setup.inputCount).foregroundStyle(.secondary)
                }
                List(setup.inputs, id: \.self, selection: $setup.selectedInput) { file in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.lastPathComponent)
                        Text(file.deletingLastPathComponent().path(percentEncoded: false))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .helpTag(file.path(percentEncoded: false))
                    .accessibilityElement(children: .combine)
                    .tag(file)
                }
                .overlay {
                    if setup.inputs.isEmpty {
                        Text("Add audio files or a folder to split.").foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Input files")
                .accessibilityIdentifier("batchSplit.inputs")
                .background {
                    BatchSplitControlAccess(id: "batchSplit.inputs", label: "Input files", control: .list)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .frame(minHeight: 96)
                HStack(spacing: 8) {
                    Button("Add Files…") { ToolPanels.audioFiles(multiple: true) { setup.addFiles($0) } }
                        .accessibilityIdentifier("batchSplit.addFiles")
                    Button("Add Folder…") { ToolPanels.folder { setup.addFolder($0) } }
                        .accessibilityIdentifier("batchSplit.addFolder")
                    Button("Remove") { setup.removeSelectedInput() }
                        .accessibilityIdentifier("batchSplit.remove")
                        .disabled(setup.selectedInput == nil)
                    Spacer()
                    Toggle("Include subfolders", isOn: $setup.includeSubfolders)
                        .accessibilityIdentifier("batchSplit.subfolders")
                }
            }
            Divider()
            splitOptions
            HStack(spacing: 8) {
                Button("Output Names…") { editingNames = true }
                    .accessibilityIdentifier("batchSplit.names")
                BatchSplitPresetControls(options: setup.options(locale: locale), isBusy: setup.job.running) {
                    setup.apply($0, locale: locale)
                }
            }
            Toggle("Move originals to the Trash", isOn: $setup.trashOriginals)
                .accessibilityIdentifier("batchSplit.trash")
            Text("Preserves PCM WAV, PCM AIFF, FLAC and Apple Lossless. Other audio is saved as WAV.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .disabled(setup.job.running)
    }

    private var splitOptions: some View {
        @Bindable var setup = setup
        return VStack(alignment: .leading, spacing: 8) {
            Picker("Split by", selection: $setup.mode) {
                Text("Number of pieces").accessibilityIdentifier("batchSplit.byCount").tag(BatchSplitSetup.Mode.count)
                Text("Fixed duration").accessibilityIdentifier("batchSplit.byDuration").tag(BatchSplitSetup.Mode.duration)
                Text("Existing markers").accessibilityIdentifier("batchSplit.byCues").tag(BatchSplitSetup.Mode.cues)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            if setup.mode == .count {
                numberField("Pieces per file", text: $setup.count, id: "batchSplit.count")
                if setup.criterion(locale: locale) == nil {
                    Text("Enter a whole number of at least 2.").font(.callout).foregroundStyle(.secondary)
                }
            } else if setup.mode == .duration {
                numberField("Seconds per piece", text: $setup.duration, id: "batchSplit.duration")
                if setup.criterion(locale: locale) == nil {
                    Text("Enter a duration greater than zero.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if setup.mode == .cues {
                Text("Uses markers saved inside each recording.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 12) {
                    Toggle("Snap cuts to silence", isOn: $setup.snapToSilence)
                        .helpTag("Keeps a planned cut in place when there is no quiet gap within range.")
                        .accessibilityIdentifier("batchSplit.snap")
                    if setup.snapToSilence {
                        numberField("Maximum shift (seconds)", text: $setup.searchSeconds, id: "batchSplit.searchSeconds")
                    }
                }
                if setup.snapToSilence {
                    Text("Quiet threshold \(setup.detection.threshold.formatted()) dBFS · Minimum \(setup.detection.minimum.formatted()) s · \(setup.detection.channels.rawValue)")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if setup.snapToSilence && setup.criterion(locale: locale) != nil && setup.options(locale: locale) == nil {
                    Text("Enter a maximum shift greater than zero.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func numberField(_ title: String, text: Binding<String>, id: String) -> some View {
        HStack(spacing: 8) {
            Text(title).accessibilityHidden(true)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 96)
                .accessibilityIdentifier(id)
                .background {
                    BatchSplitControlAccess(id: id, label: title, control: .textField)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        }
    }

    @ViewBuilder private var jobStatus: some View {
        if setup.report != nil {
            reportView
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(setup.progress?.isMovingOriginals == true ? "Moving originals to the Trash" : "Splitting audio")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if let progress = setup.progress {
                    Text(progress.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: Double(progress.fileNumber - 1), total: Double(progress.fileCount)) {
                        Text("File \(progress.fileNumber.formatted()) of \(progress.fileCount.formatted())")
                    }
                    if progress.pieceCount > 0 && !progress.isMovingOriginals {
                        ProgressView(value: Double(progress.piecesWritten), total: Double(progress.pieceCount)) {
                            Text("\(progress.piecesWritten.formatted()) of \(progress.pieceCount.formatted()) pieces saved")
                        }
                    }
                } else {
                    ProgressView("Preparing files…")
                }
                Spacer()
            }
        }
    }

    private var reportView: some View {
        @Bindable var setup = setup
        return VStack(alignment: .leading, spacing: 8) {
            Text("Results").font(.headline).accessibilityAddTraits(.isHeader)
            Text(setup.summary)
            List(setup.results, selection: $setup.selectedResult) { result in
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.file.lastPathComponent)
                    Text(result.details).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .helpTag(result.file.path(percentEncoded: false))
                .accessibilityElement(children: .combine)
                .accessibilityHint(result.file.path(percentEncoded: false))
                .tag(result.file)
            }
            .accessibilityLabel("Results")
            .accessibilityIdentifier("batchSplit.results")
            .background {
                BatchSplitControlAccess(id: "batchSplit.results", label: "Results", control: .list)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !setup.showingResults, !setup.showingPreview, setup.job.running {
                ProgressView("Finding audio files…").controlSize(.small)
            } else if !setup.showingResults, !setup.showingPreview, let message = setup.job.outputs.last?.text {
                Text(message).foregroundStyle(.secondary).lineLimit(2).helpTag(message)
            }
            Spacer()
            if setup.job.running {
                Button("Cancel") { setup.job.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.cancel")
            } else if setup.showingResults {
                Button("Retry Failed Files") { setup.retryFailedFiles(locale: locale) }
                    .disabled(!setup.canRetryFailedFiles)
                    .accessibilityIdentifier("batchSplit.retryFailed")
                Button("Show Parts in Finder") {
                    if let folder = setup.selectedOutput { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
                .disabled(setup.selectedOutput == nil)
                .accessibilityIdentifier("batchSplit.reveal")
                Button("Back to Setup") { setup.backToSetup() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("batchSplit.back")
            } else {
                splitActions
            }
        }
    }

    private var splitActions: some View {
        let options = setup.showingPreview ? setup.previewOptions : setup.options(locale: locale)
        let preview = setup.preview
        return HStack(spacing: 8) {
            if setup.showingPreview {
                Button("Back to Setup") { setup.backToSetup() }.accessibilityIdentifier("batchSplit.back")
            } else {
                Button("Preview Batch") {
                    if let options { setup.previewBatch(options) }
                }
                .disabled(setup.inputs.isEmpty || options == nil)
                .accessibilityIdentifier("batchSplit.preview")
            }
            Button("Split to Folder…") {
                guard let options else { return }
                setup.stopListening()
                let trash = setup.trashOriginals
                chooseOutputFolder { folder in
                    if trash {
                        pendingSplit = PendingSplit(folder: folder, options: options, preview: preview)
                    } else {
                        setup.start(in: folder, options: options, trash: false, preview: preview)
                    }
                }
            }
            .disabled(setup.inputs.isEmpty || options == nil ||
                      (setup.showingPreview && preview?.entries.contains { $0.plan != nil } != true))
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("batchSplit.start")
        }
    }
}
