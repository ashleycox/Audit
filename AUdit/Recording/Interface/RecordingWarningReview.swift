import SwiftUI

struct RecordingWarningReview {
    struct Warning: Identifiable {
        let event: RecordingHistory.Entry
        let position: Int?
        var id: UUID { event.id }
    }

    let sampleRate: Double
    let warnings: [Warning]
    let take: RecoverableTake?

    init?(history: RecordingHistory, position: (RecordingHistory.Entry) -> Int?) {
        sampleRate = history.sampleRate
        take = history.take
        warnings = history.entries.filter { $0.kind == .warning }.map { Warning(event: $0, position: position($0)) }
        if warnings.isEmpty { return nil }
    }

    static func position(for entry: RecordingHistory.Entry, origin: Int, advance: Int,
                         in bounds: Range<Int>, sourceRate: Double, destinationRate: Double) -> Int? {
        guard sourceRate.isFinite, sourceRate > 0, destinationRate.isFinite, destinationRate > 0,
              let frame = Int(exactly: (Double(entry.range.lowerBound) * destinationRate / sourceRate).rounded()) else { return nil }
        let (offset, overflowedOffset) = origin.subtractingReportingOverflow(advance)
        // Position the warning only if both timing conversions fit and the result falls inside the
        // installed edit. The warning text can remain available without a jump target.
        let (position, overflowedPosition) = offset.addingReportingOverflow(frame)
        guard !overflowedOffset, !overflowedPosition, bounds.contains(position) else { return nil }
        return position
    }
}

extension EditorSession {
    func storeRecordingWarnings(_ history: RecordingHistory?, at origin: Int, advance: Int, in bounds: Range<Int>) {
        recentRecordingWarnings = history.flatMap { history in
            RecordingWarningReview(history: history) { entry in
                RecordingWarningReview.position(for: entry, origin: origin, advance: advance, in: bounds,
                                                sourceRate: history.sampleRate, destinationRate: clip.sampleRate)
            }.map { ($0, waveformRevision) }
        }
    }
}

struct ReviewRecordingWarningsButton: View {
    let review: RecordingWarningReview
    let canGo: Bool
    let go: (Int) -> Void
    @State private var presented = false

    var body: some View {
        Button("Review Recording Warnings", systemImage: "exclamationmark.triangle") { presented = true }
            .accessibilityIdentifier("recording.reviewWarnings")
            .helpTag("Review warnings from the latest take and go to their position in the editor.")
            .sheet(isPresented: $presented) {
                RecordingWarningReviewSheet(review: review, canGo: canGo, dismiss: { presented = false }) { frame in
                    presented = false
                    go(frame)
                }
            }
    }
}

struct RecordingWarningReviewSheet: View {
    let review: RecordingWarningReview
    let canGo: Bool
    let dismiss: () -> Void
    let go: (Int) -> Void
    @State private var selection: UUID?
    @State private var reviewTake = false

    private var position: Int? {
        guard canGo else { return nil }
        return review.warnings.first { $0.id == selection }?.position
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recording Warnings").font(.title2.bold())
            List(review.warnings, selection: $selection) { warning in
                VStack(alignment: .leading, spacing: 4) {
                    Text(warning.event.text)
                    Text(EditorTime.string(frame: warning.event.range.lowerBound, rate: review.sampleRate) + " · " + warning.event.source)
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                .tag(warning.id)
            }
            .accessibilityLabel("Warnings from the latest take")
            .helpTag("Select a warning to read its recorded time and input channel.")
            if !canGo {
                Text("The audio changed after this take. Its original times are shown above.").foregroundStyle(.secondary)
            } else if selection != nil, position == nil {
                Text("This frame is outside the audio placed in the editor.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Go to Warning") { if let position { go(position) } }
                    .disabled(position == nil).keyboardShortcut(.defaultAction).accessibilityIdentifier("recording.goToWarning")
                    .helpTag("Close this sheet and move the playhead to the selected warning.")
                if let take = review.take {
                    Button("Review Take…") { reviewTake = true }.accessibilityIdentifier("recording.reviewTake")
                        .sheet(isPresented: $reviewTake) { RecordingHistorySheet(take: take, filter: .warning, event: selection) }
                }
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.cancelAction).accessibilityIdentifier("recording.warningReviewDone")
                    .helpTag("Close the recording warnings.")
            }
        }.padding(16).frame(minWidth: 440, minHeight: 300)
            .shortcutScope("Recording Warnings")
            .onAppear { selection = review.warnings.first?.id }
    }
}
