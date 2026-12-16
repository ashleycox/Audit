import SwiftUI

/// Pair a check with the exact rows, language and settings it examined.
/// Play, locate and save all verify that the editor still owns these rows.
struct CaptionCheck: Identifiable {
    let id = UUID()
    let rows: [AudioLandmark]
    let rate: Double
    let language: CaptionFile.Language
    let format: CaptionFile.Format?
    let delivery: CaptionDelivery
    let issues: [CaptionDelivery.Issue]
}

struct CaptionCheckView: View {
    let check: CaptionCheck
    let current: Bool
    let play: (AudioLandmark) -> Void
    let locate: (UUID) -> Void
    let export: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var filter: CaptionDelivery.Rule?

    private var issues: [CaptionDelivery.Issue] {
        guard let filter else { return check.issues }
        return check.issues.filter { $0.rule == filter }
    }

    private var index: Int? { issues.firstIndex { $0.id == selection } }
    private var selected: AudioLandmark? {
        guard let index else { return nil }
        let id = issues[index].row
        return check.rows.first { $0.id == id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Caption Delivery").font(.title2.bold())
                Spacer()
                Picker("Show", selection: $filter) {
                    Text("All issues (\(check.issues.count))").tag(CaptionDelivery.Rule?.none)
                    ForEach(CaptionDelivery.Rule.allCases, id: \.self) { rule in
                        let count = check.issues.count { $0.rule == rule }
                        if count > 0 { Text("\(rule.rawValue) (\(count))").tag(Optional(rule)) }
                    }
                }.fixedSize().accessibilityIdentifier("captionCheck.filter")
            }
            Text("\(check.rows.count) captions · \(check.delivery.clock.rawValue) · \(check.delivery.characters) characters per line · \(check.delivery.speed.formatted()) characters/s")
                .foregroundStyle(.secondary)
            ScrollViewReader { reader in
                List(issues, selection: $selection) { issue in
                    HStack(alignment: .firstTextBaseline) {
                        Text(EditorTime.string(frame: issue.frame, rate: check.rate))
                            .monospacedDigit().foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(issue.rule.rawValue).fontWeight(.medium)
                            Text(issue.detail).foregroundStyle(.secondary)
                        }
                    }.accessibilityElement(children: .combine).tag(issue.id)
                }.border(.separator).accessibilityLabel("Caption issues").accessibilityIdentifier("captionCheck.issues")
                    .onChange(of: selection) { _, id in if let id { reader.scrollTo(id) } }
            }
            if let row = selected {
                Text((try? CaptionFile.render(row, language: check.language, speakers: check.delivery.speakers)) ?? row.text)
                    .lineLimit(3).textSelection(.enabled)
            }
            HStack {
                Button("Previous") { if let index, index > 0 { selection = issues[index - 1].id } }
                    .disabled((index ?? 0) == 0).accessibilityIdentifier("captionCheck.previous")
                Text(index.map { "\($0 + 1) of \(issues.count)" } ?? "No selection").monospacedDigit()
                Button("Next") { if let index, index + 1 < issues.count { selection = issues[index + 1].id } }
                    .disabled(index == nil || index == issues.count - 1).accessibilityIdentifier("captionCheck.next")
                Spacer()
                Button("Audition") { if let selected { play(selected) } }
                    .disabled(!current || selected == nil).accessibilityIdentifier("captionCheck.play")
                Button("Show Caption") { if let selected { locate(selected.id) } }
                    .disabled(!current || selected == nil).accessibilityIdentifier("captionCheck.show")
            }
            Divider()
            if !current {
                Text("The captions changed. Close this window and check them again.")
            } else if check.format != nil {
                Text("Export Anyway keeps the wording and timing. Missing translations must be supplied before export.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("captionCheck.close")
                if let format = check.format {
                    Button("Export Anyway (.\(format.rawValue))…", action: export)
                        .disabled(!current || check.issues.contains { $0.rule == .empty })
                        .accessibilityIdentifier("captionCheck.export")
                }
            }
        }
        .padding(20).frame(minWidth: 550, idealWidth: 590, minHeight: 430, idealHeight: 480)
        .onChange(of: filter, initial: true) { _, _ in selection = issues.first?.id }
        .shortcutScope("Caption Delivery")
    }
}

extension CaptionCheckView {
    static let targets: Set<ShortcutTarget> = Set([
        ("issues", "Caption issues"), ("filter", "Show"), ("previous", "Previous"), ("next", "Next"),
        ("play", "Audition"), ("show", "Show Caption"), ("close", "Close"), ("export", "Export Anyway…")
    ].map { ShortcutTarget(kind: "control", context: "Caption Delivery", name: "captionCheck." + $0.0,
                           action: $0.0 == "issues" ? "Focus" : "Activate", label: $0.1) })
}
