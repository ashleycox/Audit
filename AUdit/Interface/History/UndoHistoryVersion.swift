import SwiftUI

struct UndoHistoryVersion: View {
    let title: String
    let name: String
    let id: UUID
    let snapshot: DocumentUndoHistory.AudioSnapshot
    let duration: Double
    let passage: Range<Double>
    let playbackTime: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                // Report this version's own duration in the heading. The plots use a shared
                // scale so their passages line up.
                Text(Duration.seconds(snapshot.historyDuration), format: .time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Duration")
                    .accessibilityValue(EditorTime.spoken(snapshot.historyFrameCount, rate: snapshot.historySampleRate, units: "seconds"))
            }

            HistoryPreviewPlot(id: id, snapshot: snapshot, comparisonDuration: duration, audition: passage, playbackTime: playbackTime)
                .frame(minHeight: 76, maxHeight: .infinity)
        }
    }
}
