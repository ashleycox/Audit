import AppKit
import AudioToolbox
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor enum ToolDocuments {
    static func open(_ clip: AudioClip, name: String) throws {
        let controller = NSDocumentController.shared
        let type = "com.microsoft.waveform-audio"
        // Go through the document controller so the generated sound gets an ordinary document
        // lifecycle and window.
        guard let document = try controller.makeUntitledDocument(ofType: type) as? SoundDocument else {
            throw CocoaError(.fileWriteUnknown)
        }
        document.fileType = type
        document.displayName = name
        controller.addDocument(document)
        document.makeWindowControllers()
        document.session?.change(to: clip, playhead: 0, selected: 0..<clip.frameCount, name: name)
        document.showWindows()
    }

    struct Detail: Identifiable {
        let label: String
        let value: String
        var id: String { label }
        init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }

    static func details(for document: NSDocument) -> [Detail] {
        var rows = [Detail("Name", document.displayName), Detail("Location", document.fileURL?.path ?? "Unsaved document")]
        if let editor = (document as? SoundDocument)?.session {
            let clip = editor.clip
            rows += [.init("Channels", clip.channelCount.formatted()), .init("Sample rate", "\(clip.sampleRate.formatted()) Hz"),
                     .init("Frames", clip.frameCount.formatted()), .init("Duration", EditorTime.string(frame: clip.frameCount, rate: clip.sampleRate)),
                     .init("Markers", clip.cuePoints.count.formatted())]
            if let source = clip.sourceFormat {
                rows.append(.init("Container", source.fileExtension.uppercased()))
                let bytes = (0..<4).map { UInt8(truncatingIfNeeded: source.formatID >> ((3 - $0) * 8)) }
                if let codec = String(bytes: bytes, encoding: .ascii) { rows.append(.init("Codec", codec)) }
                if source.bits > 0 { rows.append(.init("Source sample format", "\(source.bits)-bit " + (source.floatingPoint ? "floating point" : "integer"))) }
                rows += source.metadata.filter { $0.value.utf8.count <= 4096 && !["metadata_block_picture", "coverart"].contains($0.key.lowercased()) }
                    .sorted { $0.key < $1.key }.map { Detail("Source tag · " + $0.key, $0.value) }
            }
        } else if let project = document.activeTimeline?.project {
            rows += [.init("Tracks", project.tracks.count.formatted()), .init("Regions", project.tracks.reduce(0) { $0 + $1.regions.count }.formatted()),
                     .init("Sample rate", "\(project.sampleRate.formatted()) Hz"), .init("Duration", EditorTime.string(frame: project.duration, rate: project.sampleRate)),
                     .init("Media files", project.assets.count.formatted())]
        }
        return rows
    }
}

struct DocumentInformationView: View {
    private let document: NSDocument
    let job: ToolWork
    @State private var original: EmbeddedSoundInfo.Values
    @State private var draft: EmbeddedSoundInfo.Values

    private let dismiss: (() -> Void)?

    init(document: NSDocument, job: ToolWork, dismiss: (() -> Void)? = nil) {
        self.dismiss = dismiss
        self.document = document
        self.job = job
        let values = (document as? SoundDocument)?.session?.clip.sourceFormat?.fileInformation?.values ?? .init()
        _original = State(initialValue: values)
        _draft = State(initialValue: values)
    }

    private var editor: EditorSession? { (document as? SoundDocument)?.session }

    var body: some View {
        VStack(alignment: .leading) {
            Form {
                if let document = document as? SoundDocument, let editor {
                    WaveformRackInformation(document: document, editor: editor, job: job)
                    Section("Text tags") {
                        ForEach(EmbeddedSoundInfo.fields, id: \.0) { key, label in
                            TextField(label, text: Binding(get: { (draft.text[key] ?? []).joined(separator: "\n") }, set: { value in
                                draft.text[key] = value.isEmpty ? nil : key == "COMMENT" ? [value] : value.components(separatedBy: .newlines)
                            }), axis: .vertical).accessibilityIdentifier("fileInfo." + key)
                        }
                    }
                    Section("Cover artwork") {
                        if let artwork = draft.artwork {
                            CoverArtworkPreview(data: artwork)
                            Text(artwork.count.formatted(.byteCount(style: .file)))
                        }
                        HStack {
                            Button("Choose Artwork…") { chooseImage() }
                            Button("Remove Artwork") { draft.artwork = nil; draft.mime = nil }.disabled(draft.artwork == nil)
                        }
                    }
                }
                Section("File details") {
                    ForEach(ToolDocuments.details(for: document)) { row in
                        LabeledContent(row.label, value: row.value).textSelection(.enabled)
                    }
                }
            }.formStyle(.grouped).disabled(job.running)
            ToolResults(job: job)
            HStack {
                Spacer()
                if let dismiss {
                    Button(draft == original ? "Done" : "Cancel", action: dismiss)
                        .accessibilityIdentifier("fileInfo.dismiss")
                        .keyboardShortcut(.cancelAction)
                }
                if let editor {
                    Button("Apply Information") { apply(to: editor) }
                        .keyboardShortcut(.defaultAction).disabled(draft == original || job.running || editor.isBusy)
                }
            }.padding([.bottom, .horizontal], 16)
        }.frame(minWidth: 360, minHeight: 320)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            job.run(count: 1) { _ in
                let (data, mime) = try await EmbeddedSoundInfo.artwork(from: url)
                try Task.checkCancellation()
                draft.artwork = data
                draft.mime = mime
            }
        }
    }

    private func apply(to editor: EditorSession) {
        guard NSDocumentController.shared.documents.contains(document) else {
            job.outputs = [.init(text: "The document has closed.")]; return
        }
        var clip = editor.clip
        var format = clip.sourceFormat ?? .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24,
                                                floatingPoint: false, metadata: [:], channelLayout: nil)
        var info = format.fileInformation ?? .init()
        guard info.values == original else {
            original = info.values; draft = info.values
            job.outputs = [.init(text: "File information changed in another window. Its latest values have been loaded.")]
            return
        }
        info.update(draft)
        format.fileInformation = info
        clip.sourceFormat = format
        editor.change(to: clip, playhead: editor.position, selected: editor.selection, name: "Edit File Information")
        original = draft
        dismiss?()
        job.outputs = [.init(text: "Information updated. Save the document to write it to the file.")]
    }
}

private struct CoverArtworkPreview: View {
    let data: Data
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 96) }
        }.accessibilityHidden(true).task(id: data) {
            let result = await Self.thumbnail(data)
            if !Task.isCancelled { image = result }
        }
    }
    @concurrent private static func thumbnail(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                             kCGImageSourceThumbnailMaxPixelSize: 192] as CFDictionary)
    }
}

struct RecentSoundsView: View {
    let urls: [URL]
    @State private var selected: URL?
    let job: ToolWork
    var body: some View {
        VStack(alignment: .leading) {
            List(urls, id: \.self, selection: $selected) { url in
                VStack(alignment: .leading) {
                    Text(url.lastPathComponent)
                    Text(url.deletingLastPathComponent().path).foregroundStyle(.secondary).font(.caption)
                }.accessibilityElement(children: .combine).tag(url)
            }.accessibilityLabel("Recent documents")
            ToolResults(job: job)
            HStack { Spacer()
                Button("Open") {
                    guard let selected else { return }
                    job.run(count: 1) { _ in
                        _ = try await NSDocumentController.shared.openDocument(withContentsOf: selected, display: true)
                    }
                }.keyboardShortcut(.defaultAction).disabled(selected == nil || job.running)
            }
        }.padding(16).frame(minWidth: 320, minHeight: 220)
    }
}

enum RemoteSound {
    static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    @concurrent static func download(_ url: URL, configuration: URLSessionConfiguration = .ephemeral) async throws -> (AudioClip, String) {
        let directory = WorkingFolders.scratch()
        let temporary = directory.appending(path: UUID().uuidString)
        let response = try await ScratchDownload.receive(url, into: temporary, configuration: configuration)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suggested = URL(filePath: response.suggestedFilename ?? url.lastPathComponent)
        let handle = try FileHandle(forReadingFrom: temporary)
        let signature = try handle.read(upToCount: 4)
        try handle.close()
        let suffix: String?
        if signature == Data("OggS".utf8) { suffix = "ogg" }
        else if signature == Data("fLaC".utf8) { suffix = "flac" }
        else if let type = UTType(mimeType: response.mimeType ?? ""), type.conforms(to: .audio) { suffix = type.preferredFilenameExtension }
        else { suffix = suggested.pathExtension.isEmpty ? nil : suggested.pathExtension }
        let stage = temporary.appendingPathExtension(suffix ?? "audio")
        try FileManager.default.moveItem(at: temporary, to: stage)
        defer { try? FileManager.default.removeItem(at: stage) }
        try Task.checkCancellation()
        return (try AudioFiles.read(stage), suggested.deletingPathExtension().lastPathComponent)
    }
}

struct OpenSoundURLView: View {
    let job: ToolWork
    @State private var address = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Audio file URL", text: $address, prompt: Text("https://")).disabled(job.running)
            ToolResults(job: job)
            HStack { Spacer()
                Button("Open Sound") {
                    guard let url = RemoteSound.address(address) else { return }
                    job.run(count: 1) { work in
                        work.activity = "Downloading audio"
                        let (clip, name) = try await RemoteSound.download(url)
                        try Task.checkCancellation()
                        try ToolDocuments.open(clip, name: name.isEmpty ? "Downloaded Sound" : name)
                    }
                }.keyboardShortcut(.defaultAction).disabled(RemoteSound.address(address) == nil || job.running)
            }
        }.padding(16).frame(minWidth: 320)
    }
}

/// NSDocument handles conflicts, confirmations and untitled save panels. Sequence
/// those panels and skip projects with unresolved media, including when the
/// document list or its eligibility changes while another panel is open.
@MainActor final class DocumentSaveQueue: NSObject {
    private var remaining = [NSDocument]()
    private var saving = false
    var canSave: Bool { !saving && NSDocumentController.shared.documents.contains { eligible($0) } }

    private func eligible(_ document: NSDocument) -> Bool {
        document.isDocumentEdited && document.canSaveAudioDocument
    }

    func begin() {
        guard canSave else { return }
        saving = true
        remaining = NSDocumentController.shared.documents.filter { eligible($0) }
        advance()
    }

    private func advance() {
        while !remaining.isEmpty {
            let next = remaining.removeFirst()
            guard NSDocumentController.shared.documents.contains(next), eligible(next) else { continue }
            next.save(withDelegate: self, didSave: #selector(didSave(_:success:context:)), contextInfo: nil)
            return
        }
        saving = false
    }

    @objc private func didSave(_ document: NSDocument, success: Bool, context: UnsafeMutableRawPointer?) {
        if !success { remaining = [] }
        advance()
    }
}
