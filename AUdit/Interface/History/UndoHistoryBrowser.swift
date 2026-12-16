import SwiftUI

struct UndoHistoryBrowser: View {
    @Bindable var model: UndoHistoryBrowserModel

    var body: some View {
        HStack(spacing: 0) {
            UndoHistorySidebar(model: model)
                .frame(width: 252)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            details
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: model.history.currentID) { oldID, _ in model.historyChanged(from: oldID) }
        .onChange(of: model.history.entries.map(\.id)) { model.entriesChanged() }
        .onChange(of: model.documentReady) { if !model.documentReady { model.stopPreview() } }
        .onChange(of: model.preview.error) { if let error = model.preview.error { model.announce(error) } }
    }

    @ViewBuilder
    // The current version is the reference. Add a second preview only when the selected
    // entry differs from it.
    private var details: some View {
        if let selected = model.selected, let snapshot = model.selectedSnapshot {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    UndoHistoryVersion(title: model.isComparing ? "Selected Version" : "Current Version", name: selected.name,
                                       id: selected.id, snapshot: snapshot, duration: model.comparisonDuration,
                                       passage: model.passage, playbackTime: model.preview.playbackTime)
                    if model.isComparing, let current = model.current, let snapshot = model.currentSnapshot {
                        UndoHistoryVersion(title: "Current Version", name: current.name, id: current.id, snapshot: snapshot,
                                           duration: model.comparisonDuration, passage: model.passage,
                                           playbackTime: model.preview.playbackTime)
                    }
                    HistoryChangeSummary(model: model)
                    UndoHistoryPreviewControls(model: model)
                }
                .padding(20)

                Divider()
                HStack(alignment: .center, spacing: 12) {
                    Text(model.message ?? restoreStatus)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Open Copy", action: model.openCopy)
                        .disabled(!model.canOpenCopy)
                        .helpTag("Open the selected version as an unsaved document. Keep the current version and its history.")
                        .accessibilityIdentifier("history.openCopy")
                    Button("Restore Version", action: model.restoreSelected)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canRestore)
                        .accessibilityIdentifier("history.restore")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        } else {
            ContentUnavailableView("No Version Selected", systemImage: "clock.arrow.circlepath",
                                   description: Text(model.search.isEmpty ? "Select an edit to see its version."
                                                      : "Change the search or choose Show Current."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var restoreStatus: String {
        if model.document?.activeTimeline?.project.missingMedia.isEmpty == false {
            return "Relink the missing media in the editor to preview or restore a version."
        }
        if !model.documentReady { return "Preview and restore are unavailable while the editor is busy." }
        if model.isComparing && !model.history.canRestore { return "Restore will be available when the current edit finishes." }
        return model.restoreHint
    }
}

/// Keep document comparisons independent of the playback display clock.
/// Only a change to the versions themselves needs to recompare clips.
private struct HistoryChangeSummary: View {
    let model: UndoHistoryBrowserModel

    var body: some View {
        if let difference = model.difference {
            let summary = difference.summary
            Text(summary).font(.callout.monospacedDigit())
                .accessibilityLabel("Change from current to selected version")
                .accessibilityValue(summary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
