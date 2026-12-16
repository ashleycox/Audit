import SwiftUI
import UniformTypeIdentifiers

/// File Merger, Split at Markers and chaptered audio all edit a private
/// sequence. The document and its markers are never rearranged by this view.
struct SequenceEditor: View {
    nonisolated static let scope = "Review Sequence"
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AudioSequence
    @State private var selected: UUID?
    @State private var seconds = 2.0
    @State private var player: AuditionPlayback
    let job: ToolWork
    var apply: ((AudioSequence) -> Void)?

    init(draft: AudioSequence, job: ToolWork, player: AuditionPlayback = .init(), apply: ((AudioSequence) -> Void)? = nil) {
        _draft = State(initialValue: draft)
        _selected = State(initialValue: draft.tracks.first?.id)
        _player = State(initialValue: player)
        self.job = job
        self.apply = apply
    }

    var body: some View {
        let review = draft.review
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.use == .split ? "Section order" : "Playback order").font(.headline)
            SequenceOrderList(review: review, selected: $selected)
                .accessibilityIdentifier("sequence.order").accessibilityLabel("Playback order")
                .frame(minHeight: 96)
                .disabled(job.running)
            if let index = draft.tracks.firstIndex(where: { $0.id == selected }) {
                controls(index: index, row: review.entries[index]).disabled(job.running)
            }
            if draft.use != .split {
                HStack {
                    Text("Output name")
                    TextField("Output name", text: $draft.title).accessibilityIdentifier("sequence.name")
                }.disabled(job.running)
            }
            if draft.use == .merge {
                ExportEncodingPicker(settings: $draft.settings).disabled(job.running)
                Toggle("Add a marker at the start of each file", isOn: $draft.addStarts)
                    .accessibilityIdentifier("sequence.mark").disabled(job.running)
                if !draft.settings.includeCues || [.opus, .vorbis].contains(draft.settings.encoding) {
                    Text("This output omits markers.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if let error = review.errors.first { Text(error).font(.callout).foregroundStyle(.red) }
            ToolResults(job: job)
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("sequence.close").disabled(job.running)
                Spacer()
                if let apply {
                    Button("Use Sequence") {
                        apply(draft)
                        dismiss()
                    }.accessibilityIdentifier("sequence.apply").keyboardShortcut(.defaultAction).disabled(!review.valid || job.running)
                } else {
                    Button(draft.use == .merge ? "Save Merged File…" : "Save Chaptered File…") { chooseOutput() }
                        .accessibilityIdentifier("sequence.save").keyboardShortcut(.defaultAction)
                        .disabled(!review.valid || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || job.running)
                }
            }
        }
        .padding(16).frame(minWidth: 556, idealWidth: 620, minHeight: 462, idealHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor)).shortcutScope(Self.scope)
        .interactiveDismissDisabled(job.running).onDisappear { stop() }
    }

    @ViewBuilder private func controls(index: Int, row: SequenceReview.Entry) -> some View {
        let track = draft.tracks[index]
        HStack {
            Text("Title")
            TextField("Title", text: field(track, \.title)).accessibilityIdentifier("sequence.title")
            Button("Move Up") { move(index, -1) }.disabled(index == 0).accessibilityIdentifier("sequence.up")
            Button("Move Down") { move(index, 1) }.disabled(index + 1 == draft.tracks.count).accessibilityIdentifier("sequence.down")
        }
        HStack {
            Text("Gap after (frames)")
            TextField("Gap after (frames)", value: field(track, \.gap), format: .number.grouping(.never))
                .accessibilityIdentifier("sequence.gap")
            if draft.use == .split {
                Text("Output name")
                TextField("Automatic", text: field(track, \.filename))
                    .accessibilityLabel("Output name")
                    .helpTag("Leave empty to use the numbered filename. AUdit adds the extension.")
                    .accessibilityIdentifier("sequence.name")
            }
        }
        if let part = draft.parts[track.id] {
            let source = part.url?.lastPathComponent ?? "Source frames \(track.range.lowerBound)–\(track.range.upperBound)"
            let conversion = part.raw.sampleRate == draft.rate ? "" : " · From \(part.raw.sampleRate.formatted()) Hz"
            Text(source + " · " + draft.rate.formatted() + " Hz" + conversion)
                .lineLimit(2).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
        HStack {
            Button("Play Next Join") { audition(index) }.disabled(index + 1 == draft.tracks.count || !(0.1...30).contains(seconds))
                .accessibilityIdentifier("sequence.join")
            Button("Stop") { stop() }.accessibilityIdentifier("sequence.stop")
            Spacer()
            Text("Context (s)")
            TextField("Context in seconds", value: $seconds, format: .number)
                .accessibilityIdentifier("sequence.context").frame(width: 66)
        }
        if !row.notes.isEmpty {
            Text(row.notes.joined(separator: " ")).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field<T>(_ track: AlbumSequence.Track, _ key: WritableKeyPath<AlbumSequence.Track, T>) -> Binding<T> {
        Binding(get: { draft.tracks.first { $0.id == track.id }?[keyPath: key] ?? track[keyPath: key] }, set: { value in
            guard let index = draft.tracks.firstIndex(where: { $0.id == track.id }) else { return }
            stop()
            draft.tracks[index][keyPath: key] = value
        })
    }

    private func stop() { EditAuditions.shared.stop(using: player) }

    private func move(_ index: Int, _ offset: Int) {
        stop()
        let snapshot = draft
        job.run(count: 1) { work in
            work.activity = "Updating the sequence"
            let changed = try await snapshot.moving(index, by: offset)
            try Task.checkCancellation()
            draft = changed
        }
    }

    private func audition(_ index: Int) {
        stop()
        let snapshot = draft, context = seconds
        job.run(count: 1) { work in
            work.activity = "Preparing the join"
            let audio = try await snapshot.preview(after: index, seconds: context)
            try Task.checkCancellation()
            try EditAuditions.shared.start(audio, with: player, for: job)
        }
    }

    private func chooseOutput() {
        stop()
        let snapshot = draft
        let suffix = snapshot.settings.encoding.fileExtension
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .data]
        panel.nameFieldStringValue = ExportPlan.clean(snapshot.title) + "." + suffix
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1) { work in
                work.activity = "Writing " + url.lastPathComponent
                try await snapshot.save(url)
                work.outputs = [.init(text: url.lastPathComponent, file: url)]
                work.completed = 1
            }
        }
    }
}

extension SequenceEditor {
    nonisolated static var targets: Set<ShortcutTarget> {
        let actions = ["apply": "Use Sequence", "save": "Save Sequence", "mark": "Add a marker at the start of each file",
                       "up": "Move Up", "down": "Move Down", "join": "Play Next Join", "stop": "Stop", "close": "Close"]
        let fields = ["order": "Playback order", "gap": "Gap after (frames)", "title": "Title", "name": "Output name",
                      "context": "Context in seconds"]
        return Set(actions.map { ShortcutTarget(kind: "control", context: scope, name: "sequence." + $0.key, action: "Activate", label: $0.value) })
            .union(fields.map { ShortcutTarget(kind: "control", context: scope, name: "sequence." + $0.key, action: "Focus", label: $0.value) })
            .union([
                .init(kind: "control", context: "File Merger", name: "Save Merged File…", action: "Activate", label: "Review Joins…"),
                .init(kind: "control", context: "Split at Markers", name: "sequence.edit", action: "Activate", label: "Review Sequence…"),
                .init(kind: "control", context: "Export Audio", name: "sequence.chapters", action: "Activate", label: "Review Chapters…"),
                .init(kind: "control", context: scope, name: "Output encoding", action: "Activate"),
                .init(kind: "control", context: scope, name: "Encoder Settings…", action: "Activate")
            ])
    }
}
