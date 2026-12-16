import SwiftUI

struct NamedRangesView: View {
    let session: any NamedRangeEditing
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var order = AudioListOrder.position
    @State private var selectedID: UUID?
    @State private var editing: TimelineNamedRange?
    @State private var adjusting: TimelineNamedRange?
    @State private var exporting: MultipleExportOptions?
    @State private var returnsToResults = false
    @FocusState private var focus: Focus?
    @AccessibilityFocusState private var accessibilityFocus: Focus?

    private enum Focus: Hashable { case search, results, row(UUID) }
    static let scope = "Named Ranges"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("namedRanges.sort", "Sort by", "Activate"), ("namedRanges.reveal", "Reveal", "Activate"),
        ("namedRanges.clear", "Clear Search", "Activate"),
        ("namedRanges.search", "Search Named Ranges", "Focus"), ("namedRanges.results", "Named Range Results", "Focus"),
        ("namedRanges.recall", "Recall Range", "Activate"), ("namedRanges.audition", "Audition Range", "Activate"),
        ("namedRanges.loop", "Loop Range", "Activate"), ("namedRanges.stop", "Stop Audition", "Activate"),
        ("namedRanges.rename", "Rename Range…", "Activate"), ("namedRanges.export", "Export Range…", "Activate"),
        ("namedRanges.bounds", "Set Range Bounds…", "Activate"), ("namedRanges.exportMultiple", "Export Named Ranges…", "Activate"),
        ("namedRanges.delete", "Delete Range", "Activate"), ("namedRanges.close", "Close", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    private var rows: [TimelineNamedRange] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return session.namedRanges.filter { range in
            guard !terms.isEmpty else { return true }
            let start = range.frames.lowerBound, finish = range.frames.upperBound
            let text = "\(range.name) \(time(start)) \(time(finish)) \(start) \(finish)"
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }.sorted { left, right in
            if order == .name, let first = order.precedes(left.name, right.name) { return first }
            if order == .duration, left.frames.count != right.frames.count { return left.frames.count < right.frames.count }
            let first = left.frames.lowerBound == right.frames.lowerBound ? left.frames.upperBound < right.frames.upperBound :
                left.frames.lowerBound < right.frames.lowerBound
            return order == .reverse ? (!first && left.frames != right.frames) : first
        }
    }

    var body: some View {
        if let editing {
            NamedRangeNameSheet(frames: editing.frames, rate: session.rate, renaming: true,
                                apply: { session.renameNamedRange(editing, to: $0) }, close: {
                returnsToResults = true
                self.editing = nil
            }, name: editing.name)
        } else if let adjusting {
            NavigationFields(rate: session.rate, frameCount: session.namedRangeFrameCount,
                             origin: session is TimelineSession ? "Project" : "Waveform",
                             clock: (session as? TimelineSession)?.project.programmeClock ?? (session as? EditorSession)?.programmeClock,
                             entry: .namedRange(adjusting.frames) { session.resizeNamedRange(adjusting, to: $0) },
                             onClose: {
                returnsToResults = true
                self.adjusting = nil
            })
        } else if let exporting {
            MultipleExportView(options: exporting) {
                returnsToResults = true
                self.exporting = nil
            }.frame(width: 660, height: 560).onDisappear { exporting.close() }
        } else {
            browser
        }
    }

    private var browser: some View {
        let rows = rows
        let selected = selectedID.flatMap { id in rows.first { $0.id == id } }
        // A visible row can still be unavailable while the document is busy or its range is
        // no longer usable. Recheck at activation for destructive work.
        let available = selected.map(session.canUseNamedRange) == true
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
                Button("Reveal") { if let selected { session.revealNamedRange(selected) } }
                    .helpTag("Fit this range in the view without moving the brackets or playhead.")
                    .accessibilityIdentifier("namedRanges.reveal").disabled(!available)
                Spacer()
                AudioListOrder.picker($order, choices: [.position, .name, .duration, .reverse], identifier: "namedRanges.sort")
            }
            HStack {
                TextField("Search Named Ranges", text: $query).accessibilityIdentifier("namedRanges.search")
                    .focused($focus, equals: .search).accessibilityFocused($accessibilityFocus, equals: .search)
                    .onSubmit { if !rows.isEmpty { focusResults(rows) } }
                if !rows.isEmpty || query.isEmpty {
                    ClearListFilter(identifier: "namedRanges.clear") { query = ""; focusSearch() }
                        .disabled(query.isEmpty)
                }
            }
            if rows.isEmpty {
                if query.isEmpty {
                    Text("This document has no named ranges.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptySearchResults(message: "No matching ranges.", identifier: "namedRanges.clear", scope: Self.scope) {
                        query = ""
                        focusSearch()
                    }
                }
            } else {
                List(rows, selection: $selectedID) { range in row(range).tag(range.id) }
                    .listStyle(.inset).accessibilityLabel("Named Range Results").accessibilityIdentifier("namedRanges.results")
                    .focused($focus, equals: .results).accessibilityFocused($accessibilityFocus, equals: .results)
            }
            HStack {
                Button("Recall Range") { if let selected { session.recallNamedRange(selected) } }
                    .accessibilityIdentifier("namedRanges.recall").disabled(!available)
                Button("Audition Range") { if let selected { session.auditionNamedRange(selected, looping: false) } }
                    .accessibilityIdentifier("namedRanges.audition").disabled(!available)
                Button("Loop Range") { if let selected { session.auditionNamedRange(selected, looping: true) } }
                    .accessibilityIdentifier("namedRanges.loop").disabled(!available)
                Button("Stop Audition") { session.stopNamedRangeAudition() }
                    .accessibilityIdentifier("namedRanges.stop").disabled(!session.auditioningNamedRange)
            }
            HStack {
                Button("Rename Range…") { editing = selected }.accessibilityIdentifier("namedRanges.rename").disabled(!available)
                Button("Set Range Bounds…") { adjusting = selected }.accessibilityIdentifier("namedRanges.bounds").disabled(!available)
                Button("Export Range…") { if let selected { exporting = session.exportNamedRange(selected) } }
                    .accessibilityIdentifier("namedRanges.export").disabled(!available)
            }
            HStack {
                Button("Export Named Ranges…") { exporting = session.exportNamedRanges() }
                    .accessibilityIdentifier("namedRanges.exportMultiple").disabled(!session.canExportNamedRanges)
                Button("Delete Range", role: .destructive) {
                    guard let selected, session.canUseNamedRange(selected) else { return }
                    session.deleteNamedRange(selected)
                    let remaining = rows.filter { $0.id != selected.id }
                    let index = rows.firstIndex { $0.id == selected.id } ?? 0
                    selectedID = remaining.indices.contains(index) ? remaining[index].id : remaining.last?.id
                    if remaining.isEmpty { focusSearch() } else { focusResults(remaining) }
                }.accessibilityIdentifier("namedRanges.delete").disabled(!available)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("namedRanges.close")
            }
        }
        .padding(20).frame(width: 520, height: 380).shortcutScope(Self.scope)
        .task {
            if !rows.contains(where: { $0.id == selectedID }) { selectedID = rows.first?.id }
            if returnsToResults, !rows.isEmpty { focusResults(rows) } else { focusSearch() }
        }
        .onChange(of: selectedID) { session.stopNamedRangeAudition() }
        .onDisappear { session.stopNamedRangeAudition() }
        .onChange(of: rows.map(\.id)) { _, ids in
            if let selectedID, ids.contains(selectedID) { return }
            selectedID = ids.first
        }
        // Moving VoiceOver to another row also changes the selected range used by the
        // buttons.
        .onChange(of: accessibilityFocus) { _, focus in
            if case .row(let id) = focus { selectedID = id }
        }
    }

    private func row(_ range: TimelineNamedRange) -> some View {
        let start = range.frames.lowerBound, finish = range.frames.upperBound
        return HStack {
            Text(range.name).lineLimit(1)
            Spacer(minLength: 8)
            Text("\(time(start)) – \(time(finish))").monospacedDigit()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore).accessibilityLabel(range.name)
        .accessibilityValue("Start \(EditorTime.spoken(start, rate: session.rate, units: "seconds")), frame \(start.formatted()). Finish \(EditorTime.spoken(finish, rate: session.rate, units: "seconds")), frame \(finish.formatted()). Length \(EditorTime.spoken(range.frames.count, rate: session.rate, units: "seconds")).")
        .accessibilityFocused($accessibilityFocus, equals: .row(range.id))
    }

    private func focusSearch() {
        focus = .search
        accessibilityFocus = .search
    }

    // Resolve a current result before transferring keyboard and VoiceOver focus. Editing can
    // move or remove an item from the filtered list.
    private func focusResults(_ rows: [TimelineNamedRange]) {
        focus = .results
        if let id = selectedID ?? rows.first?.id {
            selectedID = id
            accessibilityFocus = .row(id)
        } else { accessibilityFocus = .results }
    }

    private func time(_ frame: Int) -> String { EditorTime.string(frame: frame, rate: session.rate) }
}
