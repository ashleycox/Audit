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
        reviewMessage = message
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
                let cancelled = Task.isCancelled || error is CancellationError
                outputs.append(.init(text: cancelled ? "Cancelled" : error.localizedDescription))
                row.failed(cancelled ? CancellationError() : error, outputs: outputs.compactMap(\.file),
                           recovery: recovery, retryTitle: retryTitle, retry: retry)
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
