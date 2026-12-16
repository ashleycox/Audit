import AppKit
import SwiftUI

@MainActor final class ActivityWindow: NSWindowController, NSWindowDelegate {
    static let scope = "Activity"
    private static var panel: ActivityWindow?

    @discardableResult static func show(document: NSDocument?) -> Bool {
        if let existing = panel, let window = existing.window {
            existing.filter.focus(document)
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            return true
        }
        let filter = ActivityFilter()
        filter.focus(document)
        let host = ShortcutSurface.hosting(ActivityView(ledger: .shared, filter: filter))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = scope
        window.identifier = .init("AUdit.Surface." + scope)
        window.contentMinSize = .init(width: 650, height: 470)
        window.setContentSize(.init(width: 730, height: 550))
        window.isReleasedWhenClosed = false
        let controller = ActivityWindow(window: window, filter: filter)
        window.delegate = controller
        panel = controller
        window.center()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private let filter: ActivityFilter
    private init(window: NSWindow, filter: ActivityFilter) {
        self.filter = filter
        super.init(window: window)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func windowWillClose(_ notification: Notification) { Self.panel = nil }
}

@MainActor @Observable final class ActivityFilter {
    enum Scope: Hashable { case all, app, document(ObjectIdentifier) }
    enum Results: String, CaseIterable { case all = "All", running = "In Progress", issues = "Needs Attention" }
    var scope = Scope.all
    var results = Results.all
    weak var origin: NSDocument?
    var selection: UUID?
    func focus(_ document: NSDocument?) {
        origin = document
        scope = document.map { .document(ObjectIdentifier($0)) } ?? .all
        results = .all
        selection = nil
    }
    func visible(_ ledger: ActivityLedger) -> [DocumentActivity] {
        ledger.entries.filter { row in
            switch scope {
            case .document(let id):
                guard let owner = row.document, ObjectIdentifier(owner) == id else { return false }
            case .app: guard !row.scoped else { return false }
            case .all: break
            }
            switch results {
            case .running: return row.state.active
            case .issues: return [.cancelled, .failed, .attention].contains(row.state)
            case .all: return true
            }
        }
    }
}

/// Freeze the visible, finished rows before asking for a decision. A
/// task that completes while the question is open must not be cleared.
@MainActor struct FinishedActivities {
    let rows: [DocumentActivity]
    let needsReview: Bool

    init(_ visible: [DocumentActivity]) {
        rows = visible.filter { !$0.state.active }
        needsReview = rows.contains {
            $0.canRetry || !$0.recovery.isEmpty || $0.state == .failed || $0.state == .attention
        }
    }
}

struct ActivityView: View {
    let ledger: ActivityLedger
    @Bindable var filter: ActivityFilter
    @State private var privateDetailsFor: UUID?
    @State private var message = ""
    @State private var output = 0
    @State private var pendingClear: FinishedActivities?
    @FocusState private var listFocused: Bool
    @FocusState private var filterFocused: Bool

    private var choices: [NSDocument] {
        var seen: Set<ObjectIdentifier> = []
        return ([filter.origin].compactMap { $0 } + ledger.entries.compactMap(\.document))
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    var body: some View {
        let rows = filter.visible(ledger)
        let documents = choices
        let finished = FinishedActivities(rows)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Document", selection: $filter.scope) {
                    Text("All documents and tasks").tag(ActivityFilter.Scope.all)
                    Text("Application tasks").tag(ActivityFilter.Scope.app)
                    ForEach(documents, id: \.self) { document in
                        Text(documentTitle(document, amongst: documents))
                            .tag(ActivityFilter.Scope.document(ObjectIdentifier(document)))
                    }
                }.accessibilityIdentifier("activity.document").focused($filterFocused)
                Picker("Show", selection: $filter.results) {
                    ForEach(ActivityFilter.Results.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("activity.show")
                Button(finished.needsReview ? "Clear Finished…" : "Clear Finished") {
                    if finished.needsReview { pendingClear = finished }
                    else { ledger.clear(finished.rows) }
                }.disabled(finished.rows.isEmpty).accessibilityIdentifier("activity.clear")
                    .help("Remove finished tasks from this list. Files on disk stay in place.")
            }
            if rows.isEmpty {
                ContentUnavailableView("No matching tasks", systemImage: "clock",
                                       description: Text("Choose All documents and tasks and show All to see work in other windows."))
            } else {
                List(rows, selection: $filter.selection) { row in
                    HStack {
                        Image(systemName: row.state.symbol).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.title).fontWeight(.medium).lineLimit(1)
                            Text(row.owner + " · " + row.started.formatted(date: .omitted, time: .standard))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if row.state.active {
                            if row.total > 0 {
                                ProgressView(value: Double(row.completed), total: Double(row.total))
                                    .frame(width: 95).accessibilityLabel("Progress")
                            } else { ProgressView().controlSize(.small) }
                        }
                        if !row.count.isEmpty { Text(row.count).monospacedDigit() }
                        Text(row.state.rawValue)
                    }.accessibilityElement(children: .combine).tag(row.id)
                }
                .accessibilityLabel("Tasks").accessibilityIdentifier("activity.list")
                .focused($listFocused)
                .border(.separator).frame(minHeight: 145)
                if let selected = rows.first(where: { $0.id == filter.selection }) ?? rows.first {
                    details(selected)
                }
            }
        }
        .padding(16).frame(minWidth: 650, minHeight: 470)
        .onChange(of: rows.map(\.id), initial: true) { old, ids in
            guard !ids.contains(where: { $0 == filter.selection }) else { return }
            let index = filter.selection.flatMap { old.firstIndex(of: $0) } ?? 0
            filter.selection = ids.isEmpty ? nil : ids[min(index, ids.count - 1)]
            if ids.isEmpty && listFocused { filterFocused = true }
        }
        .onAppear {
            if rows.isEmpty { filterFocused = true }
            else { listFocused = true }
        }
        .onChange(of: filter.selection) { privateDetailsFor = nil; message = ""; output = 0 }
        .onChange(of: documents.map(ObjectIdentifier.init)) { _, ids in
            // A document can close while the activity window stays open.
            if case .document(let id) = filter.scope, !ids.contains(id) { filter.focus(nil) }
        }
        .confirmationDialog("Clear tasks that need attention?", isPresented: Binding(
            get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }
        ), titleVisibility: .visible, presenting: pendingClear) { request in
            Button("Clear Finished", role: .destructive) { ledger.clear(request.rows) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Clearing this list removes error details and retry options. Running tasks and saved files are unaffected.")
        }
        .shortcutScope(ActivityWindow.scope)
    }

    private func documentTitle(_ document: NSDocument, amongst documents: [NSDocument]) -> String {
        RelatedDocumentWindows.label(for: document, among: documents)
    }

    @ViewBuilder private func details(_ row: DocumentActivity) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                // The selected row already names the task and document.
                // Keep the available height for the cause and recovery.
                if !row.stage.isEmpty, row.stage != row.title, row.stage != row.message {
                    Text(row.stage).font(.headline)
                }
                if let destination = row.destination {
                    Text("Destination · " + destination.path(percentEncoded: false))
                }
                if !row.message.isEmpty { Text(row.message) }
                if !row.recovery.isEmpty { Text(row.recovery) }
                if row.state == .stopping { Text("Waiting for the current operation to stop…") }
                else if row.state == .completed && row.stopRequested { Text("The task finished before it could be stopped.") }
            }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        .id(row.id)
        .frame(minHeight: 80, idealHeight: 115, maxHeight: 125)
        if !row.outputs.isEmpty {
            HStack {
                Picker("Saved files (\(row.outputs.count))", selection: $output) {
                    ForEach(row.outputs.indices, id: \.self) { index in Text(row.outputs[index].lastPathComponent).tag(index) }
                }.accessibilityIdentifier("activity.output")
                Button("Show in Finder") {
                    guard row.outputs.indices.contains(output) else { return }
                    NSWorkspace.shared.activateFileViewerSelecting([row.outputs[output]])
                }.accessibilityIdentifier("activity.reveal")
            }
        }
        HStack {
            Button("Cancel Task") { row.cancel() }.disabled(!row.canCancel).accessibilityIdentifier("activity.cancel")
            Button(row.retryTitle) { row.retry() }.disabled(!row.canRetry).accessibilityIdentifier("activity.retry")
            Spacer()
            Button("Copy Diagnostic") {
                let board = NSPasteboard.general
                board.clearContents()
                let written = board.setString(row.diagnostic(includingDetails: privateDetailsFor == row.id), forType: .string)
                message = written ? "Copied." : "Copy failed."
            }.accessibilityIdentifier("activity.copy")
        }
        HStack {
            Toggle("Include private names, paths and messages", isOn: Binding(
                get: { privateDetailsFor == row.id }, set: { privateDetailsFor = $0 ? row.id : nil }
            )).accessibilityIdentifier("activity.private")
            Spacer()
            if !message.isEmpty { Text(message).font(.callout) }
        }
    }

    static let targets: Set<ShortcutTarget> = Set([
        ("document", "Document"), ("show", "Show"), ("clear", "Clear Finished…"), ("list", "Tasks"),
        ("output", "Saved files"), ("reveal", "Show in Finder"), ("cancel", "Cancel Task"),
        ("retry", "Retry or review task"), ("copy", "Copy Diagnostic"), ("private", "Include private names, paths and messages")
    ].map { ShortcutTarget(kind: "control", context: ActivityWindow.scope, name: "activity." + $0.0,
                           action: $0.0 == "list" ? "Focus" : "Activate", label: $0.1) })
}
