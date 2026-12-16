import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class ToolWork {
    struct Output: Identifiable {
        var id = UUID()
        var text: String
        var file: URL?
    }
    var running = false
    var completed = 0
    var total = 0
    var activity = ""
    var outputs: [Output] = []
    @ObservationIgnored private(set) var operation: Task<Void, Never>?

    func run(count: Int, defaults: UserDefaults = .standard, operation work: @escaping @MainActor (ToolWork) async throws -> Void) {
        // A tool model owns one operation and one progress stream. Keep overlapping requests from
        // resetting another job's output.
        guard !running else { return }
        outputs = []
        completed = 0
        total = count
        running = true
        operation = WorkingFolders.task(in: defaults) { [self] in
            defer { running = false; activity = ""; operation = nil }
            do { try await work(self) }
            catch where Task.isCancelled || error is CancellationError { outputs.append(.init(text: "Cancelled")) }
            catch { outputs.append(.init(text: error.localizedDescription)) }
        }
    }

    func cancel() { operation?.cancel() }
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
