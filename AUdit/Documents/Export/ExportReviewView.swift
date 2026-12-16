import SwiftUI

struct ExportReviewView: View {
    @Bindable var options: MultipleExportOptions
    let correct: (AudioEncoding, ExportCorrection) -> Void
    @State private var selected: Int?
    @State private var query = ""
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Output review").font(.headline)
                Spacer()
                Button("Read Export Summary") { options.readSummary() }
                    .accessibilityIdentifier("export.readSummary")
                Button(options.review?.completed == true ? "New Review" : "Refresh") { options.refreshReview() }
                    .disabled(options.job.running).accessibilityIdentifier("export.refreshReview")
            }
            Text(options.reviewMessage).font(.callout).textSelection(.enabled).lineLimit(2)
                .helpTag(options.reviewMessage).accessibilityIdentifier("export.summary")
            if let review = options.review, case .success(let plan) = options.plan {
                let rows = matching(review, plan: plan)
                HStack {
                    TextField("Search outputs", text: $query)
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("export.delivery.search")
                    Text("\(rows.count) of \(review.rows.count)").monospacedDigit().foregroundStyle(.secondary)
                }
                List(rows, selection: $selected) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.relativePath).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(row.outcome?.status ?? row.status.rawValue).font(.callout).lineLimit(1)
                        }
                        Text(row.issue ?? summary(row, plan: plan)).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                    }.padding(.vertical, 3).tag(row.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(row.url.path(percentEncoded: false))
                        .accessibilityValue(details(row, plan: plan))
                        .accessibilityIdentifier("export.output.\(row.id)")
                }
                .listStyle(.bordered).focused($listFocused).accessibilityLabel("Output files")
                .frame(minHeight: 70)
                .onAppear { selected = rows.first?.id; listFocused = true }
                .onChange(of: query) {
                    if !rows.contains(where: { $0.id == selected }) { selected = rows.first?.id }
                }
                if let selected, let row = rows.first(where: { $0.id == selected }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            let codec = row.file.settings.encoding
                            Text(row.url.path(percentEncoded: false)).fontWeight(.medium)
                            Text(details(row, plan: plan))
                            if let issue = row.issue { Text(issue).fontWeight(.medium) }
                            if let report = row.outcome?.report {
                                ForEach(report.findings.indices, id: \.self) { index in
                                    Text(report.findings[index].message)
                                }
                            }
                            ForEach(corrections(row, plan: plan), id: \.self) { target in
                                Button("Edit " + target.rawValue) { correct(codec, target) }
                                    .accessibilityIdentifier("export.fix." + target.field)
                                    .disabled(options.job.running)
                            }
                        }.font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 90, idealHeight: 138, maxHeight: 166)
                } else if rows.isEmpty {
                    Text("No matching outputs. Clear the search to see the full list.").foregroundStyle(.secondary)
                }
            } else {
                Button("Choose Folder…") { ToolPanels.folder { options.folder = $0 } }
                    .accessibilityIdentifier("export.reviewChooseFolder").disabled(options.job.running)
                Spacer()
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func matching(_ review: ExportReview, plan: ExportPlan) -> [ExportReview.Row] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return review.rows }
        return review.rows.filter { row in
            let parts = [row.url.path(percentEncoded: false), details(row, plan: plan), row.issue ?? "",
                         row.outcome?.report?.findings.map(\.message).joined(separator: " ") ?? ""]
            let text = parts.joined(separator: " ")
            return terms.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }

    private func summary(_ row: ExportReview.Row, plan: ExportPlan) -> String {
        let item = plan.items[row.file.itemIndex]
        let frames = row.outcome?.output.verification?.source.frames ?? item.range
        let scope = frames.map { "Frames \($0.lowerBound)–\($0.upperBound) (end excluded)" }
            ?? (item.track == nil ? "Frames 0–\(plan.source.duration) (end excluded)" : "Whole track including tails")
        return [item.name, item.cueName, scope].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func details(_ row: ExportReview.Row, plan: ExportPlan) -> String {
        let target = row.target(in: options.deliverySpecifications, verify: options.verifyExportedFiles)
        let status = row.outcome?.status ?? ""
        return [summary(row, plan: plan), plan.settingsDescription(for: row.file), row.status.rawValue, target, status]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func corrections(_ row: ExportReview.Row, plan: ExportPlan) -> [ExportCorrection] {
        if let report = row.outcome?.report, !report.findings.isEmpty {
            let targets = Set(report.findings.map(\.correction))
            return ExportCorrection.allCases.filter(targets.contains)
        }
        if row.status == .blocked || row.status == .skipped { return [.names] }
        if let problem = plan.encoderProblem(for: row.file) { return [problem.correction] }
        return [.format]
    }
}
