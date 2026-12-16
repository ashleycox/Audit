import SwiftUI
import UniformTypeIdentifiers

/// Keep the requirements on the left and the candidates for the selected
/// source on the right. Changing folders never moves the list selection.
struct MediaReviewView: View {
    @Binding var review: MediaReview
    @Binding var checking: Bool
    var file: URL?
    var warnings: [String] = []
    static var targets: Set<ShortcutTarget> {
        var targets = Set<ShortcutTarget>()
        func add(_ scope: String, _ id: String, _ label: String, _ action: String = "Activate") {
            targets.insert(ShortcutTarget(kind: "control", context: scope, name: "mediaReview." + id, action: action, label: label))
        }
        for scope in ["Import Timeline", "Locate Project Media"] {
            add(scope, "folder", "Locate Folder…")
            add(scope, "check", "Check Media")
            add(scope, "sources", "Required media", "Focus")
            add(scope, "file", "Locate File…")
            add(scope, "use", "Use file")
            add(scope, "cancel", "Cancel")
        }
        add("Locate Project Media", "relink", "Relink Matched Files")
        add("Multitrack", "show", "Locate Project Media…")
        add("Import Timeline", "open", "Open Project")
        add("Import Timeline", "choose", "Choose Timeline…")
        add("Import Timeline", "rate", "Project rate")
        return targets
    }

    @State private var selection: URL?
    @State private var task: Task<Void, Never>?
    @State private var message = ""

    private var selectedIndex: Int? {
        review.sources.firstIndex { $0.id == selection } ?? review.sources.indices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                let total = review.sources.count == 1 ? "1 source" : "\(review.sources.count) sources"
                Text("\(total) · \(review.unresolved) unresolved").font(.headline)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button("Locate Folder…") { locate(nil) }.accessibilityIdentifier("mediaReview.folder")
                Button("Check Media") { check() }.accessibilityIdentifier("mediaReview.check")
            }
            Text("Timing uses \(review.rate.formatted()) Hz. AUdit converts recordings at other rates and keeps the originals.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty { Text(message).foregroundStyle(.red).textSelection(.enabled) }
            HStack(alignment: .top, spacing: 12) {
                List(review.sources, selection: $selection) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.clips.joined(separator: ", ")).lineLimit(2)
                        Text(row.id.lastPathComponent).truncationMode(.middle).lineLimit(1).font(.callout)
                        Label(row.status, systemImage: row.selected == nil ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.callout)
                    }.accessibilityElement(children: .combine).tag(row.id)
                }.listStyle(.bordered).frame(minWidth: 230, idealWidth: 255, maxWidth: 280)
                    .accessibilityLabel("Required media").accessibilityIdentifier("mediaReview.sources")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let index = selectedIndex { details(review.sources[index], at: index) }
                        if !warnings.isEmpty {
                            Divider()
                            Text("Timeline details").font(.headline)
                            ForEach(warnings.indices, id: \.self) { Text(warnings[$0]) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.id(selection)
            }
        }
        .disabled(checking)
        .onAppear { selection = review.sources.first(where: { $0.selected == nil })?.id ?? review.sources.first?.id }
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private func details(_ row: MediaReview.Source, at index: Int) -> some View {
        HStack {
            Text(row.clips.joined(separator: ", ")).font(.headline)
            Spacer()
            Button("Locate File…") { locate(row.id) }.accessibilityIdentifier("mediaReview.file")
        }
        Text(row.asset == nil ? row.id.path(percentEncoded: false) : "Media/" + row.id.lastPathComponent).font(.callout)
        let channels = row.channels.sorted().map(String.init).joined(separator: ", ")
        Text("Needs \(row.minimum.formatted()) frames" + (channels.isEmpty ? "" : " · \(channels) ch"))
        if let length = row.length { Text("Listed length \(length.formatted()) frames").font(.callout) }
        if row.needsDry { Text("Include the adjacent .dry.caf file for the effects rack.") }
        if row.candidates.isEmpty {
            Text("Locate the recording or search a folder and its subfolders.").foregroundStyle(.secondary)
        }
        // A single picker binds the command to this source. Repeating a
        // Use button with one shortcut would choose the first file silently.
        if row.candidates.contains(where: { $0.issue == nil }) {
            Picker("Use file", selection: Binding(get: { row.chosen }, set: { choice in
                if let choice { review.sources[index].choose(choice) }
            })) {
                if row.chosen == nil { Text("Choose a file").tag(URL?.none) }
                ForEach(row.candidates.filter { $0.issue == nil }) { candidate in
                    Text(candidate.url.path(percentEncoded: false)).tag(Optional(candidate.url))
                }
            }.accessibilityIdentifier("mediaReview.use")
        }
        ForEach(row.candidates) { candidate in
            Divider()
            Text(candidate.url.path(percentEncoded: false)).font(.callout)
            if !candidate.detail.isEmpty { Text(candidate.detail).monospacedDigit() }
            if let issue = candidate.issue { Text(issue).foregroundStyle(.red) }
            else if candidate.url == row.chosen { Label("Using this file", systemImage: "checkmark.circle") }
            else {
                if let length = row.length, candidate.frames != length { Text("Different length. Check the source before using it.") }
            }
        }
    }

    private func locate(_ source: URL?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = source == nil
        panel.canChooseFiles = source != nil
        panel.prompt = source == nil ? "Search" : "Check File"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let source { check(replacement: (source, url)) }
        else { check(folder: url) }
    }

    private func check(folder: URL? = nil, replacement: (URL, URL)? = nil) {
        guard !checking else { return }
        checking = true
        message = ""
        task = Task {
            defer { checking = false }
            do {
                let result = try await review.checking(beside: file, folder: folder, replacement: replacement)
                try Task.checkCancellation()
                review = result
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
}

struct RelinkMediaSheet: View {
    let session: TimelineSession
    @State private var review: MediaReview
    @State private var checking = false
    @Environment(\.dismiss) private var dismiss

    init(session: TimelineSession) {
        self.session = session
        _review = State(initialValue: MediaReview(session.project))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Locate Project Media").font(.title2.bold())
            MediaReviewView(review: $review, checking: $checking).disabled(session.busy)
            if let error = session.relinkIssue { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("Cancel") {
                    session.operation?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction).accessibilityIdentifier("mediaReview.cancel")
                Button("Relink Matched Files") {
                    session.relink(review) { dismiss() }
                }.disabled(checking || session.busy || review.sources.count == review.unresolved)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("mediaReview.relink")
            }
        }.padding(20).frame(minWidth: 760, minHeight: 490).shortcutScope("Locate Project Media")
    }
}
