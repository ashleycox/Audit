import AppKit
import Observation

/// The entry belongs to the operation, not whichever document currently
/// has focus. A completed entry holds neither a document nor a task alive.
@MainActor @Observable final class DocumentActivity: Identifiable {
    enum Kind: String {
        case analysis = "Analysis", render = "Render", export = "Export", save = "Save"
        case batch = "Batch", tool = "Tool", interchange = "Interchange", scan = "Plug-in scan"
        case open = "Open"
    }

    enum State: String {
        case running = "In progress", stopping = "Stopping", completed = "Completed"
        case cancelled = "Cancelled", failed = "Failed", attention = "Needs review"

        var active: Bool { self == .running || self == .stopping }
        var symbol: String {
            switch self {
            case .running: "clock"
            case .stopping: "pause.circle"
            case .completed: "checkmark.circle"
            case .cancelled: "stop.circle"
            case .failed: "xmark.octagon"
            case .attention: "exclamationmark.triangle"
            }
        }
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let started: Date
    weak var document: NSDocument?
    let owner: String
    let scoped: Bool
    private(set) var state = State.running
    private(set) var stage: String
    private(set) var completed = 0
    private(set) var total: Int
    private(set) var destination: URL?
    private(set) var outputs: [URL] = []
    private(set) var message = ""
    private(set) var recovery = ""
    private(set) var finished: Date?
    private(set) var stopRequested = false
    private var errorCode: Int?
    private var stop: (() -> Void)?
    private var repeatWork: (() -> Bool)?
    private(set) var retryTitle = "Retry"

    init(_ kind: Kind, _ title: String, document: NSDocument?, destination: URL?, total: Int,
         stop: (() -> Void)?, started: Date = .now) {
        self.kind = kind
        self.title = title
        self.document = document
        owner = document?.displayName ?? "AUdit"
        scoped = document != nil
        self.destination = destination
        self.total = max(0, total)
        self.stage = title
        self.stop = stop
        self.started = started
    }

    var canCancel: Bool { state == .running && stop != nil }
    var canRetry: Bool { !state.active && repeatWork != nil && (!scoped || document != nil) }
    var count: String { total > 0 ? "\(completed) of \(total)" : "" }

    func update(_ label: String? = nil, completed: Int? = nil, total: Int? = nil, destination: URL? = nil) {
        guard state.active else { return }
        if let label, !label.isEmpty { stage = label }
        if let total { self.total = max(0, total) }
        if let completed { self.completed = max(0, completed) }
        if self.total > 0 { self.completed = min(self.completed, self.total) }
        if let destination { self.destination = destination }
    }

    func cancel() {
        guard canCancel else { return }
        // A request can race the final publish. The worker alone reports
        // whether the file was written, rolled back or never created.
        state = .stopping
        stopRequested = true
        stop?()
    }

    func finish(_ result: State, _ message: String = "", outputs: [URL] = [], recovery: String = "",
                error: Error? = nil, retryTitle: String = "Retry", retry: (() -> Bool)? = nil) {
        guard state.active, !result.active else { return }
        state = result
        finished = .now
        stop = nil
        self.message = message
        self.outputs = outputs
        self.recovery = recovery
        self.retryTitle = retryTitle
        errorCode = (error as NSError?)?.code
        repeatWork = result == .completed ? nil : retry
        if result == .completed, total > 0 { completed = total }
    }

    func failed(_ error: Error, outputs: [URL] = [], recovery: String = "", retryTitle: String = "Retry",
                retry: (() -> Bool)? = nil) {
        let issue = failureDetails(error, published: outputs.count, suggestion: recovery)
        finish(issue.cancelled ? .cancelled : .failed, issue.message, outputs: outputs, recovery: issue.recovery,
               error: error, retryTitle: retryTitle, retry: retry)
    }

    func failureDetails(_ error: Error, published: Int, suggestion: String) -> OperationIssue {
        let context: OperationIssue.Context = switch kind {
        case .save: .save
        case .export: .export
        case .open: .importing
        default: .general
        }
        return OperationIssue(error, context: context, published: published, suggestion: suggestion)
    }

    func retry() {
        guard canRetry else { return }
        if repeatWork?() == true { repeatWork = nil }
        else { recovery = "The original task is no longer available. Return to the document or tool to start again." }
    }

    /// Only fixed categories, outcomes and numbers are safe by default.
    /// A path can occur in an error, a plug-in name, a title or even a
    /// progress string. Redacting just the destination would miss those.
    func diagnostic(includingDetails: Bool = false) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        var lines = ["AUdit " + version, kind.rawValue + " · " + state.rawValue]
        if !count.isEmpty { lines.append("Progress " + count) }
        if stopRequested { lines.append("Cancellation requested") }
        if let errorCode { lines.append("Error code \(errorCode)") }
        lines.append("Published outputs \(outputs.count)")
        if includingDetails {
            lines += [owner, title, stage, message, recovery, destination?.path ?? ""]
            lines += outputs.map(\.path)
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// One in-memory ledger lets AUdit show background work that has no
/// document (for example, a plug-in scan) alongside a document’s tasks.
/// Never discard active tasks to make room for completed rows.
@MainActor @Observable final class ActivityLedger {
    static let shared = ActivityLedger()
    private(set) var entries: [DocumentActivity] = []

    func begin(_ kind: DocumentActivity.Kind, _ title: String, document: NSDocument? = nil,
               destination: URL? = nil, total: Int = 0, cancel: (() -> Void)? = nil) -> DocumentActivity {
        let row = DocumentActivity(kind, title, document: document, destination: destination, total: total, stop: cancel)
        entries.insert(row, at: 0)
        if entries.count > 100 {
            var completed = 0
            entries.removeAll { entry in
                guard !entry.state.active else { return false }
                completed += 1
                return completed > 99
            }
        }
        return row
    }

    func entries(for document: NSDocument?) -> [DocumentActivity] {
        guard let document else { return entries.filter { !$0.scoped } }
        return entries.filter { $0.document === document }
    }

    func clear(_ rows: [DocumentActivity]) {
        let ids = Set(rows.map(\.id))
        entries.removeAll { !$0.state.active && ids.contains($0.id) }
    }
}

extension ActivityLedger {
    /// Report an explicit save only once, at AppKit's completion boundary.
    /// The system can still fail after AUdit finishes encoding a replacement.
    /// Autosave and recovery snapshots are intentionally absent.
    func saving(_ document: NSDocument, to url: URL, operation: NSDocument.SaveOperationType,
                completion: @escaping (Error?) -> Void) -> (Error?) -> Void {
        guard [.saveOperation, .saveAsOperation, .saveToOperation].contains(operation) else { return completion }
        let row = begin(.save, "Save Document", document: document, destination: url)
        return { [weak document] error in
            if let error {
                let published = (error as? RackSaveIssue).map { [$0.audio] } ?? []
                row.failed(error, outputs: published, recovery: "Check the destination or save under another name.",
                           retryTitle: EditorCommand.saveAs.title(in: document)) { [weak document] in
                    guard let document, document.canSaveAudioDocument, let window = document.windowForSheet,
                          window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
                    document.saveAs(nil)
                    return true
                }
            } else {
                row.finish(.completed, "Saved.", outputs: [url])
            }
            completion(error)
        }
    }
}
