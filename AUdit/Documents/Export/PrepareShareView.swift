import SwiftUI

struct PrepareShareView: View {
    static let scope = "Share"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("share.prepare", "Prepare"), ("share.file", "Share…"), ("share.close", "Close")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1) })

    let source: DocumentShareSource
    let name: String
    let job: ToolWork
    let close: () -> Void

    @State private var settings = EncoderSettings.defaults(for: .wave)
    private var readyFile: URL? { job.outputs.first?.file }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .audio = source {
                ExportEncodingPicker(settings: $settings)
                    .disabled(job.running)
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
                        let options = settings
                        job.run(count: 1) { work in
                            work.activity = "Preparing file"
                            let url = try await source.prepare(name: name, settings: options)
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
