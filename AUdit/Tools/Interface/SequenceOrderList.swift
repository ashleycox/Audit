import SwiftUI

struct SequenceOrderList: View {
    let review: SequenceReview
    @Binding var selected: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(review.total).font(.callout).monospacedDigit()
            List(review.entries, selection: $selected) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if !row.errors.isEmpty { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        Text("\(row.number). " + row.title).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        Text(row.output).font(.callout).lineLimit(1).truncationMode(.middle)
                    }
                    Text(row.timing).font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.number). " + row.title)
                .accessibilityValue(([row.timing, row.output] + row.errors + row.notes).joined(separator: ". "))
                .tag(row.id)
            }.listStyle(.bordered)
        }
    }
}
