import SwiftUI

/// Shared by the batch and macro reviews. Keep the actual operation order
/// visible and readable even for very long recipes or long parameter lists.
struct ProcessingOrder: View {
    let operations: [String]

    var body: some View {
        GroupBox("Processing order") {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(operations.indices, id: \.self) { index in
                        Text("\(index + 1). " + operations[index]).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(minHeight: 52, maxHeight: 95)
        }
    }
}

@MainActor @Observable final class BatchRun: Identifiable {
    weak var document: NSDocument?
    var review: BatchReview
    var selected: UUID?
    private(set) var stage = ""
    private(set) var progress = 0
    private(set) var total = 0
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    var running: Bool { !stage.isEmpty }
    var current: BatchReview.Item? { review.items.first { $0.id == selected } }
    var remaining: Int { review.items.count(where: \.pending) }
    var ready: Int { review.items.count(where: \.ready) }
    var failures: Bool { review.items.contains { $0.state == .failed || $0.state == .cancelled || $0.state == .waiting } }
    var summary: String {
        let items = review.items
        return "\(items.count) inputs · \(ready) ready · \(items.count { $0.state == .written }) written · \(items.count { $0.state == .skipped }) skipped · \(remaining - ready) to check"
    }

    init(review: BatchReview) {
        self.review = review
        selected = review.items.first?.id
    }

    enum Stage: String { case prepare = "Checking", rehearse = "Rehearsing", deliver = "Writing" }

    func start(_ work: Stage) {
        guard !running else { return }
        let indices = review.items.indices.filter { index in
            let item = review.items[index]
            switch work {
            case .prepare: return item.pending && !item.ready
            case .rehearse: return item.id == selected && item.ready
            case .deliver: return item.ready
            }
        }
        guard !indices.isEmpty else { return }
        progress = 0
        total = indices.count
        stage = work.rawValue
        let row = ActivityLedger.shared.begin(.batch, "Batch Processing", document: document, destination: review.directory,
                                              total: total, cancel: { [weak self] in self?.stop() })
        row.update(stage)
        task = Task { [self] in
            defer { stage = ""; task = nil }
            // Retain successful and previously reviewed names when retrying
            // only failures. A concurrent name collision never overwrites.
            var reserved = Set(review.items.filter { !$0.pending || $0.ready }.compactMap { $0.destination?.lastPathComponent.lowercased() })
            for index in indices {
                if Task.isCancelled { break }
                let item = review.items[index]
                stage = work.rawValue + " " + item.input.url.lastPathComponent
                row.update(stage)
                let result: BatchReview.Item
                if work == .prepare {
                    do { result = try await review.prepare(item, reserved: reserved) }
                    catch {
                        var interrupted = item
                        interrupted.finish(.cancelled, "Check stopped before writing.")
                        review.items[index] = interrupted
                        break
                    }
                    if let name = result.destination?.lastPathComponent { reserved.insert(name.lowercased()) }
                } else {
                    result = await review.process(item, rehearse: work == .rehearse)
                }
                // Record a successful exclusive rename even if cancellation
                // arrives immediately after the filesystem publishes it.
                review.items[index] = result
                progress += 1
                row.update(completed: progress)
            }
            let published = review.items.filter { $0.state == .written }.compactMap(\.destination)
            let issue = indices.first { review.items[$0].state == .failed || review.items[$0].state == .cancelled }
            if issue != nil || progress < indices.count {
                let interrupted = Task.isCancelled || indices.contains { review.items[$0].state == .cancelled }
                let details = issue.flatMap { review.items[$0].history.last }
                row.finish(interrupted ? .cancelled : .attention, [summary, details].compactMap { $0 }.joined(separator: ". "),
                           outputs: published,
                           recovery: "Check remaining inputs. Written files keep their names and are excluded from the next pass.",
                           retryTitle: "Check Remaining") { [weak owner = self] in
                    guard let self = owner, !self.running, self.remaining > self.ready else { return false }
                    self.start(.prepare)
                    return true
                }
            } else {
                row.finish(.completed, summary, outputs: published)
            }
        }
    }

    func stop() { task?.cancel() }

    func results() -> [ToolWork.Output] {
        review.items.map { item in
            if item.state == .written, let file = item.destination { return .init(text: file.lastPathComponent, file: file) }
            return .init(text: item.input.url.lastPathComponent + " · " + (item.history.last ?? "Not started"))
        }
    }
}

struct BatchReviewView: View {
    static let scope = "Review Batch"
    static let targets = Set([
        ("items", "Input files", "Focus"), ("check", "Check Remaining", "Activate"), ("rehearse", "Rehearse Selected", "Activate"),
        ("write", "Write Ready Files", "Activate"), ("stop", "Stop", "Activate"), ("done", "Done", "Activate")
    ].map { ShortcutTarget(kind: "control", context: scope, name: "batchReview." + $0.0, action: $0.2, label: $0.1) })
    @Bindable var run: BatchRun
    let job: ToolWork
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.title2.bold())
            Text(run.summary).monospacedDigit()
            Text("Source files stay in place. Rehearsal encodes and reopens a temporary copy.")
            ProcessingOrder(operations: run.review.operations)
            HStack(alignment: .top) {
                List(run.review.items, selection: $run.selected) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.input.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(item.state.rawValue + (item.renamed ? " · Numbered" : "")).font(.callout)
                    }.accessibilityElement(children: .combine).tag(item.id)
                }.listStyle(.bordered).accessibilityLabel("Input files").accessibilityIdentifier("batchReview.items")
                    .frame(minWidth: 200, idealWidth: 240, maxWidth: 280)
                ScrollView {
                    if let item = run.current {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Source").font(.headline)
                            Text(item.input.url.path(percentEncoded: false))
                            if !item.conversion.isEmpty { Text(item.conversion).monospacedDigit() }
                            if let destination = item.destination {
                                Text("Destination").font(.headline)
                                Text(destination.path(percentEncoded: false))
                            }
                            Divider()
                            Text("Log").font(.headline)
                            ForEach(item.history.indices, id: \.self) { i in Text(item.history[i]) }
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }.id(run.selected)
            }.frame(minHeight: 180)
            HStack {
                if run.running {
                    ProgressView(value: Double(run.progress), total: Double(run.total)).frame(maxWidth: 155)
                    Text(run.stage).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Stop") { run.stop() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("batchReview.stop")
                } else {
                    Button("Rehearse Selected") { run.start(.rehearse) }.disabled(run.current?.ready != true)
                        .accessibilityIdentifier("batchReview.rehearse")
                    Button("Check Remaining") { run.start(.prepare) }.disabled(!run.failures)
                        .accessibilityIdentifier("batchReview.check")
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("batchReview.done")
                    Button("Write Ready Files (\(run.ready))") { run.start(.deliver) }.disabled(run.ready == 0)
                        .accessibilityIdentifier("batchReview.write")
                }
            }
        }.padding(20).frame(minWidth: 720, minHeight: 525)
            .shortcutScope(Self.scope).interactiveDismissDisabled(run.running)
            .onAppear { run.document = job.document; run.start(.prepare) }
            .onDisappear { run.stop(); job.outputs = run.results() }
    }
}
