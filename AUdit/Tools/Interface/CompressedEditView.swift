import SwiftUI
import UniformTypeIdentifiers

/// Keep the preview and the exported ranges on the very same plan. Typed
/// fields use strings so an invalid entry cannot export an older valid value.
struct CompressedEditView: View {
    // Use the same published labels the accessibility tree already used for
    // bindings. A saved shortcut must survive upgrading from a discovered row.
    static let scope = "Trim and Join"
    static let targets = Set([
        "Split at End", "Remove Passage", "Chapter at each start", "Close", "Save New File…"
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0, action: "Activate") })
        .union(["Passages in output order", "Start frame", "End (exclusive)", "Chapter title"].map {
            ShortcutTarget(kind: "control", context: scope, name: $0, action: "Focus")
        })
        .union([ShortcutTarget(kind: "control", context: scope, name: "PopUpButton", action: "Activate", label: "Output method")])
    static let openTarget = ShortcutTarget(kind: "control", context: "File Merger", name: "Trim and Join…", action: "Activate")

    struct Entry: Identifiable {
        var source: CompressedEdit.Source
        var id: UUID { source.id }
        var start: String
        var end: String

        init(_ source: CompressedEdit.Source) {
            self.source = source
            start = String(source.start)
            end = String(source.end)
        }

        func edited() throws -> CompressedEdit.Source {
            guard let a = Int(start), let b = Int(end) else {
                throw ToolFailure.problem("Enter whole frame numbers for \(source.url.lastPathComponent).")
            }
            var value = source
            value.start = a
            value.end = b
            return value
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State var entries: [Entry]
    @State var mark: Bool
    @State private var method = CompressedEdit.Method.copy
    @State private var index = 0
    let job: ToolWork

    private var plan: Result<CompressedEdit, Error> {
        Result { try CompressedEdit(entries.map { try $0.edited() }, method: method, mark: mark) }
    }

    var body: some View {
        let plan = self.plan
        let preview = try? plan.get()
        VStack(alignment: .leading, spacing: 12) {
            Text("Trim and Join").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Output method", selection: $method) {
                ForEach(CompressedEdit.Method.allCases, id: \.self) { Text($0.rawValue) }
            }.disabled(job.running)
            .accessibilityLabel("Output method")
            .accessibilityIdentifier("PopUpButton")
            List(Array(entries.enumerated()), id: \.element.id, selection: Binding<Int?>(get: { index }, set: {
                if let value = $0, entries.indices.contains(value) { index = value }
            })) { i, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i + 1). \(item.source.url.lastPathComponent)")
                    if let piece = preview?.pieces[i] {
                        Text(piece.boundaries).monospacedDigit().font(.callout)
                    } else {
                        Text("\(item.start) to \(item.end)").font(.callout)
                    }
                }.accessibilityElement(children: .combine).tag(i)
            }.frame(minHeight: 68).accessibilityLabel("Passages in output order")
            if entries.indices.contains(index) {
                let entry = entries[index]
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(entry.source.frames) frames at \(entry.source.rate.formatted()) Hz").fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Split at End") { split() }
                            .disabled((try? entry.edited()).map { $0.start < 0 || $0.end <= $0.start || $0.end >= $0.frames } ?? true)
                        Button("Remove Passage") {
                            entries.remove(at: index)
                            index = min(index, entries.count - 1)
                        }.disabled(entries.count < 2)
                    }
                    HStack {
                        LabeledContent("Start frame") {
                            TextField("Start frame", text: $entries[index].start).labelsHidden()
                        }
                        LabeledContent("End (exclusive)") {
                            TextField("End (exclusive)", text: $entries[index].end).labelsHidden()
                        }
                    }
                    Toggle("Chapter at each start", isOn: $mark).toggleStyle(.checkbox)
                    if mark {
                        LabeledContent("Chapter title") {
                            TextField("Chapter title", text: $entries[index].source.title).labelsHidden()
                        }
                    }
                }.disabled(job.running)
            }
            switch plan {
            case .failure(let error): Text(error.localizedDescription).foregroundStyle(.red).textSelection(.enabled)
            case .success(let edit):
                let piece = edit.pieces[index]
                Text("Output starts at frame \(piece.outputStart). Total \(edit.frames) frames. \(edit.output.fileExtension.uppercased()), \(edit.cues.count) markers.")
                    .textSelection(.enabled)
                if method == .copy {
                    Text("Separate ranges round inwards. Outer packets may hold sound beyond the audible trim. For private material, use Exact PCM.")
                        .font(.callout)
                }
            }
            Text("Keeps chapters in each range. Other tags and artwork are omitted.").foregroundStyle(.secondary)
            ToolResults(job: job)
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(job.running)
                Spacer()
                Button("Save New File…") {
                    if case .success(let edit) = plan { save(edit) }
                }.keyboardShortcut(.defaultAction).disabled(job.running || preview == nil)
            }
        }
        .padding(16).frame(minWidth: 520, minHeight: 468)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Splitting a source into two ranges also permits removing an interior
    /// section by changing the second start before saving.
    private func split() {
        guard let item = try? entries[index].edited(), item.end < item.frames else { return }
        var next = item
        next.id = UUID()
        next.start = item.end
        next.end = item.frames
        next.title += " (continued)"
        entries.insert(Entry(next), at: index + 1)
        index += 1
    }

    private func save(_ edit: CompressedEdit) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Edited." + edit.output.fileExtension
        if let type = UTType(filenameExtension: edit.output.fileExtension) { panel.allowedContentTypes = [type] }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1) { work in
                work.activity = edit.method.rawValue
                try await edit.save(to: url)
                work.outputs.append(.init(text: edit.method.rawValue + " · " + url.lastPathComponent, file: url))
            }
        }
    }
}
