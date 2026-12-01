import SwiftUI

struct UndoHistoryRow: View {
    let entry: DocumentUndoHistory.Entry
    let state: String
    let isSaved: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // The icon is decorative because the combined row already exposes its state and
            // save status as text.
            Image(systemName: symbol)
                .frame(width: 16)
                .foregroundStyle(state == "Current" ? .primary : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name)
                    .fontWeight(state == "Current" ? .semibold : .regular)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if !state.isEmpty { Text(state).fontWeight(.medium) }
                    if isSaved { Text("Saved") }
                    if let date = entry.date {
                        Text(date, format: .dateTime.hour().minute().second())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch state {
        case "Current": "checkmark.circle.fill"
        case "Redo": "arrow.uturn.forward"
        default: "clock"
        }
    }
}
