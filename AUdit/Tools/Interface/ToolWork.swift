import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class ToolWork {
    struct Output: Identifiable {
        var id = UUID()
        var text: String
        var file: URL?
    }
    weak var document: NSDocument?
    var title = "Audio Tool"
    var category = DocumentActivity.Kind.tool
    var running = false
    var completed = 0 { didSet { entry?.update(completed: completed) } }
    var total = 0 { didSet { entry?.update(total: total) } }
    var activity = "" { didSet { entry?.update(activity) } }
    @ObservationIgnored private var entry: DocumentActivity?
    @ObservationIgnored private var reviewMessage: String?
    var outputs: [Output] = []
    @ObservationIgnored private(set) var operation: Task<Void, Never>?

    func needsReview(_ message: String) {
        guard running else { return }
        // Keep the earliest warning. A later export summary must not hide
        // the point where file verification was interrupted.
        if reviewMessage == nil { reviewMessage = message }
    }

    /// Some tools have a separate results table and can publish a subset
    /// of their work. Accept their final report, including any committed
    /// destinations, without inventing another list of tool controls.
    func reportResult(_ state: DocumentActivity.State, message: String, outputs: [URL], recovery: String,
                      retryTitle: String = "Retry", retry: (() -> Bool)? = nil) {
        guard running, !state.active else { return }
        entry?.finish(state, message, outputs: outputs, recovery: recovery, retryTitle: retryTitle, retry: retry)
    }

    func run(count: Int, defaults: UserDefaults = .standard, destination: URL? = nil,
             recovery: String = "Return to the tool to check its inputs before trying again.",
             retryTitle: String = "Retry", retry: (() -> Bool)? = nil, operation work: @escaping @MainActor (ToolWork) async throws -> Void) {
        // A tool model owns one operation and one progress stream. Keep overlapping requests from
        // resetting another job's output.
        guard !running else { return }
        outputs = []
        completed = 0
        total = count
        running = true
        reviewMessage = nil
        let row = ActivityLedger.shared.begin(category, title, document: document, destination: destination,
                                              total: count > 1 ? count : 0, cancel: { [weak self] in self?.operation?.cancel() })
        entry = row
        operation = WorkingFolders.task(in: defaults) { [self] in
            defer { entry = nil; running = false; activity = ""; operation = nil }
            do {
                try await work(self)
                guard row.state.active else { return }
                // Verification may be stopped after all writes committed.
                // Keep these files available and distinguish that case from
                // a cancelled render that never reached the destination.
                let files = outputs.compactMap(\.file)
                if let reviewMessage {
                    row.finish(.attention, reviewMessage, outputs: files, recovery: recovery,
                               retryTitle: retryTitle, retry: retry)
                } else if Task.isCancelled && files.isEmpty {
                    row.failed(CancellationError(), recovery: recovery, retryTitle: retryTitle, retry: retry)
                } else {
                    let saved = files.count == 1 ? "1 file saved." : "\(files.count) files saved."
                    row.finish(.completed, files.isEmpty ? "Finished." : saved, outputs: files)
                }
            } catch {
                // A late Stop must not conceal a real disk or verification
                // error. The worker reports whether publication succeeded.
                let files = outputs.compactMap(\.file)
                let issue = row.failureDetails(error, published: files.count, suggestion: recovery)
                outputs.append(.init(text: issue.cancelled && files.isEmpty ? "Cancelled" : issue.explanation))
                row.failed(error, outputs: files, recovery: recovery, retryTitle: retryTitle, retry: retry)
            }
        }
    }

    func cancel() {
        if let entry { entry.cancel() }
        else { operation?.cancel() }
    }
}

struct ToolResults: View {
    let job: ToolWork
    var offersSharing = false

    var body: some View {
        if job.running {
            HStack {
                if job.total > 1 { ProgressView(value: Double(job.completed), total: Double(job.total)).accessibilityLabel("Files processed") }
                else { ProgressView().controlSize(.small) }
                Text(job.activity).lineLimit(1)
                Button("Cancel") { job.cancel() }
            }
        }
        if !job.outputs.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(job.outputs) { item in
                        if let url = item.file {
                            HStack(spacing: 8) {
                                Button(item.text) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                    .buttonStyle(.link).helpTag("Show in Finder")
                                if offersSharing {
                                    FileShareButton(url: url, accessibilityTitle: "Share " + url.lastPathComponent).fixedSize()
                                }
                            }
                        } else { Text(item.text).textSelection(.enabled) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 100)
        }
    }
}

@MainActor enum ToolPanels {
    static func audioFiles(multiple: Bool, directory: URL? = nil, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = multiple
        panel.directoryURL = directory
        panel.begin { if $0 == .OK { completion(panel.urls) } }
    }

    static func folder(_ completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.begin { if $0 == .OK, let url = panel.url { completion(url) } }
    }
}
