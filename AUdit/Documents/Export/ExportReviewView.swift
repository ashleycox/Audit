import SwiftUI

struct ExportReviewView: View {
    @Bindable var options: MultipleExportOptions
    @State private var selected: Int?
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Output review").font(.headline)
                Spacer()
                Button("Read Export Summary") { options.readSummary() }
                    .accessibilityIdentifier("export.readSummary")
                Button("Refresh") { options.refreshReview() }
                    .disabled(options.job.running).accessibilityIdentifier("export.refreshReview")
            }
            Text(options.reviewMessage)
                .font(.callout).textSelection(.enabled).accessibilityIdentifier("export.summary")
            if let review = options.review, case .success(let plan) = options.plan {
                List(review.rows, selection: $selected) { row in
                    // Put any per-file issue beside the effective encoder configuration so it is
                    // available when reviewing the row.
                    let settings = [row.issue, plan.settingsDescription(for: row.file)].compactMap { $0 }.joined(separator: " ")
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.relativePath).fontWeight(.medium)
                            Spacer()
                            Text(row.status.rawValue).font(.callout)
                        }
                        Text(settings).font(.callout).foregroundStyle(.secondary)
                    }.padding(.vertical, 3).tag(row.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(row.url.path(percentEncoded: false))
                        .accessibilityValue(row.status.rawValue + ". " + settings)
                        .accessibilityIdentifier("export.output.\(row.id)")
                }
                .listStyle(.bordered).focused($listFocused).accessibilityLabel("Output files")
                .onAppear { selected = review.rows.first?.id; listFocused = true }
                if let selected, let row = review.rows.first(where: { $0.id == selected }) {
                    Text(row.url.path(percentEncoded: false)).font(.callout).textSelection(.enabled)
                        .lineLimit(3)
                }
            } else {
                Button("Choose Folder…") { ToolPanels.folder { options.folder = $0 } }
                    .accessibilityIdentifier("export.reviewChooseFolder")
                Spacer()
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
