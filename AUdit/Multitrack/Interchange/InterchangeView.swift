import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class InterchangeWindow {
    let project: TimelineProject?
    var format = ProjectInterchange.Format.finalCut
    var render = ProjectInterchange.Render.clips
    var fullSources = false
    var includeMetadata = false
    var outputRate = 0
    var handleText = "2"
    private(set) var lastValidHandles = 2.0

    var trimsClips: Bool { project != nil && render == .clips && !fullSources }
    var handleFrames: Int? {
        guard trimsClips, let project, let duration = parsedHandles else { return nil }
        return try? ExchangeTimeline.frames(duration * project.sampleRate)
    }
    private var parsedHandles: Double? {
        var text = handleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if Locale.current.decimalSeparator == "," { text = text.replacingOccurrences(of: ",", with: ".") }
        guard let duration = Double(text), duration.isFinite, duration >= 0 else { return nil }
        return duration
    }
    var handleError: String? {
        trimsClips && handleFrames == nil ? "Enter a finite, non-negative handle length within the project’s frame limit." : nil
    }
    func editHandles(_ text: String) {
        handleText = text
        if handleFrames != nil, let seconds = parsedHandles { lastValidHandles = seconds }
    }
    var review: ProjectInterchange.Review? {
        guard let project, handleError == nil else { return nil }
        return ProjectInterchange.review(project, render: render, handles: handleFrames, rate: outputRate)
    }
    var canExport: Bool { project != nil && task == nil && handleError == nil && review?.issue == nil }

    var rate = 48000
    var file: URL?
    var timeline: ExchangeTimeline?
    var reviewMedia: MediaReview?
    var checkingMedia = false
    var canOpen: Bool { task == nil && !checkingMedia && timeline != nil && reviewMedia?.ready == true }
    var message = ""
    var output: URL?
    var task: Task<Void, Never>?
    private weak var panel: NSPanel?
    private weak var document: NSDocument?
    var title: String { project == nil ? "Import Timeline" : "Export Timeline" }

    private let defaults: UserDefaults

    init(_ project: TimelineProject? = nil, defaults: UserDefaults = .standard) {
        self.project = project
        self.defaults = defaults
        format = ProjectInterchange.Format(rawValue: defaults.string(forKey: "exchange.format") ?? "") ?? .finalCut
        render = ProjectInterchange.Render(rawValue: defaults.string(forKey: "exchange.render") ?? "") ?? .clips
        let preferred = defaults.integer(forKey: "exchange.rate")
        if ProjectInterchange.rates.contains(preferred) { rate = preferred; outputRate = preferred }
        let seconds = defaults.object(forKey: "exchange.handles") as? Double ?? 2
        if seconds.isFinite, seconds >= 0, seconds * (project?.sampleRate ?? 48000) <= 1e14 {
            lastValidHandles = seconds
            handleText = String(seconds)
        }
    }

    func show(in parent: NSWindow?) {
        document = parent?.windowController?.document as? NSDocument
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 548),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        self.panel = panel
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.contentViewController = ShortcutSurface.hosting(InterchangeView(model: self).shortcutScope(title), sizing: [])
        panel.contentMinSize = .init(width: 760, height: 548)
        panel.setContentSize(panel.contentMinSize)
        if let parent { parent.beginSheet(panel) }
        else {
            panel.center()
            NSApp.runModal(for: panel)
            panel.orderOut(nil)
        }
    }

    func close() {
        task?.cancel()
        if let panel, let owner = panel.sheetParent { owner.endSheet(panel) }
        else if panel != nil { NSApp.stopModal() }
    }

    private enum Step: String {
        case inspect = "Checking timeline media", open = "Opening timeline", export = "Exporting timeline"
    }

    private func run(_ step: Step, destination: URL? = nil, _ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        message = ""
        let row = ActivityLedger.shared.begin(.interchange, step.rawValue, document: document, destination: destination) {
            [weak self] in self?.task?.cancel()
        }
        task = WorkingFolders.task(in: defaults) { [self] in
            defer { task = nil }
            do {
                try await operation()
                if step == .inspect, reviewMedia?.ready == false {
                    row.finish(.attention, "Some media needs to be located before opening the project.",
                               recovery: "Review the media list in Import Timeline.")
                } else {
                    row.finish(.completed, output?.lastPathComponent ?? "Finished.", outputs: output.map { [$0] } ?? [])
                }
            } catch {
                message = error is CancellationError ? "Cancelled." : error.localizedDescription
                row.failed(error, recovery: "Check the source media and destination before trying again.",
                           retryTitle: step == .export ? "Choose Folder…" : "Retry") { [weak self] in
                    guard let self, self.task == nil, self.panel?.isVisible == true else { return false }
                    switch step {
                    case .inspect: self.inspect()
                    case .open: guard self.canOpen else { return false }; self.open()
                    case .export: guard self.canExport else { return false }; self.export()
                    }
                    return true
                }
            }
        }
    }

    func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = ProjectInterchange.Format.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }
        picker.title = "Choose an interchange file"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        file = url
        inspect()
    }

    func inspect() {
        timeline = nil
        reviewMedia = nil
        guard let file else { return }
        run(.inspect) { [self] in
            let list = try await ProjectInterchange.read(file, rate: rate)
            try Task.checkCancellation()
            guard list.lanes.contains(where: { !$0.clips.isEmpty }) else { throw TimelineFailure.invalid("No supported audio tracks were found.") }
            let review = try await MediaReview(list).checking(beside: file)
            try Task.checkCancellation()
            reviewMedia = review
            timeline = list
        }
    }

    func open() {
        guard canOpen, let file, let timeline, let reviewMedia else { return }
        run(.open) { [self] in
            let project = try await timeline.project(beside: file, using: reviewMedia)
            try Task.checkCancellation()
            let document = TimelineDocument()
            document.fileType = SoundDocument.projectType
            document.displayName = file.deletingPathExtension().lastPathComponent
            document.makeWindowControllers()
            guard let session = document.session else {
                document.close()
                throw TimelineFailure.invalid("The new project window could not be created.")
            }
            session.load(project)
            session.onChange?()
            document.updateChangeCount(.changeDone)
            NSDocumentController.shared.addDocument(document)
            close()
            document.showWindows()
        }
    }

    func export() {
        guard let project, canExport else { return }
        let frames = handleFrames
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.prompt = "Export Here"
        picker.message = "AUdit creates a new folder here with the timeline and its Media folder."
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        run(.export, destination: folder) { [self] in
            let base = "Timeline " + format.title
            var destination = folder.appending(path: base, directoryHint: .isDirectory)
            var number = 1
            while FileManager.default.fileExists(atPath: destination.path) {
                number += 1
                destination = folder.appending(path: base + " " + String(number), directoryHint: .isDirectory)
            }
            output = try await ProjectInterchange.export(project, to: destination, format: format, render: render, handles: frames, outputRate: outputRate, includeMetadata: render == .clips && includeMetadata)
        }
    }
}

struct InterchangeView: View {
    @Bindable var model: InterchangeWindow
    @FocusState private var editingHandles: Bool
    @FocusState private var editingFormat: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.title).font(.title2.bold())
            VStack(alignment: .leading, spacing: 12) {
                if let project = model.project {
                    exportOptions(project)
                } else {
                    HStack {
                        Button("Choose Timeline…") { model.choose() }.accessibilityIdentifier("mediaReview.choose")
                        Text(model.file?.lastPathComponent ?? "FCPXML, AAF or OTIO").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Picker("Project rate", selection: $model.rate) {
                            ForEach([32000, 44100, 48000, 88200, 96000, 176400, 192000], id: \.self) { Text("\($0) Hz") }
                        }.fixedSize().accessibilityIdentifier("mediaReview.rate").onChange(of: model.rate) { model.inspect() }
                    }.disabled(model.checkingMedia)
                    if let list = model.timeline {
                        let count = list.lanes.reduce(0) { $0 + $1.clips.count }
                        Text([quantity(list.lanes.count, "track"), quantity(count, "clip"), quantity(list.markers.count, "marker")].joined(separator: " · "))
                        if let review = Binding($model.reviewMedia) {
                            MediaReviewView(review: review, checking: $model.checkingMedia, file: model.file,
                                            warnings: list.warnings + list.lanes.map { $0.name + " · " + quantity($0.clips.count, "clip") })
                        }
                    } else {
                        Text("Open an audio timeline as a new project. Keep the referenced recordings with the interchange file.")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }.disabled(model.task != nil || model.output != nil)
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red).textSelection(.enabled) }
            if let file = model.output {
                Text(file.path(percentEncoded: false)).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            Divider()
            HStack {
                if model.task != nil { ProgressView().controlSize(.small) }
                Spacer()
                if let file = model.output {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    Button("Done") { model.close() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier(model.project == nil ? "mediaReview.cancel" : "Cancel")
                    if model.project == nil {
                        Button("Open Project") { model.open() }.disabled(!model.canOpen).accessibilityIdentifier("mediaReview.open")
                    } else {
                        Button("Export…") { model.export() }.disabled(!model.canExport)
                    }
                }
            }
        }.padding(20)
    }

    @ViewBuilder private func exportOptions(_ project: TimelineProject) -> some View {
        Picker("Format", selection: $model.format) {
            ForEach(ProjectInterchange.Format.allCases) { Text($0.title) }
        }.pickerStyle(.segmented).focused($editingFormat)
            .background { ShortcutFocus(name: "Format", focused: $editingFormat) }
        HStack {
            Picker("Audio", selection: $model.render) {
                ForEach(ProjectInterchange.Render.allCases) { Text($0.rawValue) }
            }.accessibilityIdentifier("Audio")
            Picker("Output rate", selection: $model.outputRate) {
                Text("Project (\(Int(project.sampleRate)) Hz)").tag(0)
                ForEach(ProjectInterchange.rates, id: \.self) { Text("\($0) Hz") }
            }.accessibilityIdentifier("Output rate")
        }
        if model.render == .clips {
            HStack {
                Toggle("Include complete sources", isOn: $model.fullSources)
                Toggle("Include source metadata", isOn: $model.includeMetadata)
                Spacer()
                if model.trimsClips {
                    Text("Handles (seconds)")
                    TextField("Handles (seconds)", text: Binding(get: { model.handleText }, set: model.editHandles))
                        .frame(width: 100).focused($editingHandles).shortcutField("Handles (seconds)")
                        .onSubmit { if model.handleError != nil { editingHandles = true } }
                }
            }
            if let error = model.handleError {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Restore Last Value") { model.editHandles(String(model.lastValidHandles)); editingHandles = true }
                }.onAppear { editingHandles = true }
            } else {
                Text(model.fullSources ? "Whole recordings can include speech cut from the project." :
                     "Handles keep audio before and after each clip where available. Use zero for just the clip.")
            }
        }
        if let review = model.review {
            HStack {
                Text(review.summary).font(.headline)
                if review.containsPrivateAudio {
                    Label("Includes audio outside the mix", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Use Mix") { model.render = .mix }
                    if model.render == .clips {
                        Button("Trim to Clips") { model.fullSources = false; model.editHandles("0") }
                    }
                }
            }
            if let issue = review.issue { Text(issue) }
            let formatInfo = model.format == .aaf ? "AAF uses linked 24-bit WAV files. Render to keep clip gain." :
                model.format == .otio ? "OTIO stores fades and clip gain in AUdit metadata." :
                "Final Cut Pro uses audio roles for track names."
            let tags = model.render == .clips && model.includeMetadata ? "Source tags and markers included." : "Source tags and markers omitted."
            report(review.lines + [tags + " Timeline names, project markers and media timing can travel with the export.", formatInfo])
        } else { Spacer() }
    }

    private func quantity(_ n: Int, _ noun: String) -> String {
        n.formatted() + " " + noun + (n == 1 ? "" : "s")
    }

    private func report(_ lines: [String]) -> some View {
        GroupBox("Transfer details") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i]).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }.frame(minHeight: 70)
        }
    }
}
