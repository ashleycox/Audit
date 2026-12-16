import SwiftUI

struct PrepareShareView: View {
    static let scope = "Share"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("share.redacted", "Create a redacted project"), ("share.settings", "Include project settings"),
        ("share.history", "Include edit list and saved versions"), ("share.analysis", "Include saved analysis and transcript"),
        ("share.preview", "Include listening preview"), ("share.prepare", "Prepare"), ("share.file", "Share…"), ("share.close", "Close")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1) })

    let source: DocumentShareSource
    let name: String
    let job: ToolWork
    let close: () -> Void

    @State private var sharing = ProjectSharingOptions()
    @State private var settings = EncoderSettings.defaults(for: .wave)
    private var readyFile: URL? { job.outputs.first?.file }

    private func quantity(_ count: Int, _ item: String) -> String {
        "\(count) " + item + (count == 1 ? "" : "s")
    }

    private func contents(_ project: TimelineProject, mix: Bool = false) -> some View {
        let lines: [String]
        if sharing.redacted || mix {
            lines = ProjectInterchange.review(project, render: .mix, handles: nil).lines
        } else {
            let draft = sharing.copy(of: project)
            let audible = Set(draft.audibleTracks.map(\.id))
            let active = Set(draft.tracks.flatMap { $0.regions.map(\.asset) })
            var details = draft.tracks.map { track in
                let state = track.muted ? "muted" : audible.contains(track.id) ? "audible" : "outside solo"
                return "\(track.name) (\(state)) · \(quantity(track.regions.count, "clip")) · \(quantity(track.duration, "frame")) · processing settings included"
            }
            for id in draft.referencedMedia.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard let audio = draft.assets[id] else { continue }
                let names = draft.tracks.flatMap(\.regions).filter { $0.asset == id }.map(\.name)
                let label = active.contains(id) ? names.joined(separator: ", ") : "Outside the arrangement"
                details.append("\(label) · \(quantity(audio.frameCount, "frame")) · \(quantity(audio.channelCount, "channel"))" + (audio.rack == nil ? "" : " · rack original included"))
            }
            lines = details
        }
        return GroupBox("Transfer details") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(lines.indices, id: \.self) { Text(lines[$0]).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 86)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .audio = source {
                ExportEncodingPicker(settings: $settings)
                    .disabled(job.running)
            }
            if case .audio(.timeline(let project, _, _), .project, _) = source {
                contents(project, mix: true)
            }
            if case .project(let project) = source {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Archive contents").font(.headline).accessibilityAddTraits(.isHeader)
                    Toggle("Create a redacted project", isOn: $sharing.redacted)
                        .accessibilityIdentifier("share.redacted")
                    if !sharing.redacted {
                        Toggle("Include edit list and saved versions", isOn: $sharing.includeReview)
                            .accessibilityIdentifier("share.history")
                            .disabled(project.review == nil && project.reviewVersions.isEmpty)
                        Toggle("Include saved analysis and transcript", isOn: $sharing.includeAnalysis)
                            .accessibilityIdentifier("share.analysis")
                            .disabled(project.attachedAnalysis == nil)
                        Toggle("Include project settings", isOn: $sharing.includeSettings)
                            .accessibilityIdentifier("share.settings")
                            .disabled(project.preferences == nil)
                    }
                    Toggle("Include listening preview", isOn: $sharing.includePreview)
                        .accessibilityIdentifier("share.preview")
                    Text(sharing.summary(project)).fixedSize(horizontal: false, vertical: true)
                    if !sharing.redacted {
                        Text("Full recordings can contain deleted speech. Names and review titles may quote it. Share a mix for only the audible result.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Listen to the mix before sharing. Any speech still audible in the mix remains in the copy.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    contents(project)
                }.toggleStyle(.checkbox).disabled(job.running)
            }
            if job.running || readyFile == nil { ToolResults(job: job) }
            if let readyFile {
                LabeledContent("Ready to share", value: readyFile.lastPathComponent)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Close", action: close)
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("share.close")
                if let readyFile {
                    FileShareButton(url: readyFile, accessibilityTitle: "Share " + readyFile.lastPathComponent)
                        .fixedSize()
                } else {
                    Button("Prepare") {
                        // Capture the codec settings before starting asynchronous preparation so an
                        // in-flight job has a consistent configuration.
                        let options = settings, inclusion = sharing
                        job.run(count: 1) { work in
                            work.activity = "Preparing file"
                            let url = try await source.prepare(name: name, settings: options, sharing: inclusion)
                            work.outputs = [.init(text: url.lastPathComponent, file: url)]
                        }
                    }.keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("share.prepare")
                        .disabled(job.running)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .shortcutScope(Self.scope)
        .onChange(of: sharing) { _, _ in job.outputs = [] }
        .onChange(of: settings) { _, _ in job.outputs = [] }
    }
}

struct FileShareButton: NSViewRepresentable {
    let url: URL
    let accessibilityTitle: String

    @MainActor final class Coordinator: NSObject {
        var url: URL
        private var picker: NSSharingServicePicker?

        init(url: URL) { self.url = url }

        @objc func choose(_ sender: NSButton) {
            let picker = NSSharingServicePicker(items: [url])
            self.picker = picker
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "Share…", target: context.coordinator, action: #selector(Coordinator.choose(_:)))
        button.identifier = .init("share.file")
        button.setAccessibilityIdentifier("share.file")
        button.bezelStyle = .rounded
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.url = url
        button.setAccessibilityLabel(accessibilityTitle)
    }
}
