import AppKit
import SwiftUI

/// Sharing choices are local to this sheet. Attaching an analysis to the
/// working project never opts private transcripts into a shared copy.
struct ProjectSharingOptions: Equatable, Sendable {
    var includeReview = true
    var includeAnalysis = false
    var includePreview = false
    var includeSettings = false
    var redacted = false

    /// Construct the redacted copy from a new mix. Starting from the old
    /// manifest could carry a donor, hidden lane or private version with it.
    @concurrent func portableCopy(of original: TimelineProject) async throws -> TimelineProject {
        guard redacted else { return copy(of: original) }
        var audio = try await TimelineMixer.render(original)
        audio.sourceFormat = nil
        audio.cuePoints = []
        audio.rack = nil
        audio.namedRanges = []
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Mix", start: 0, source: 0..<audio.frameCount)
        let track = TimelineTrack(name: "Mix", regions: [region])
        return TimelineProject(sampleRate: audio.sampleRate, tracks: [track], assets: [id: audio])
    }

    func copy(of original: TimelineProject) -> TimelineProject {
        var project = original
        if !includeAnalysis { project.attachedAnalysis = nil }
        if !includeSettings { project.preferences = nil }
        if !includeReview {
            project.keepsEditHistory = false
            project.review = nil
            project.appliedReview = nil
            project.reviewVersions = []
        }
        return project.retainingReferencedMedia()
    }

    func summary(_ original: TimelineProject) -> String {
        if redacted {
            return "Mix.auditproject contains one rendered track. No original recordings, names, markers, history, analysis or project settings."
        }
        let draft = copy(of: original)
        let active = Set(draft.tracks.flatMap { $0.regions.map(\.asset) })
        let hidden = draft.referencedMedia.subtracting(active).count
        let text = draft.attachedAnalysis == nil ? "No analysis attachment." : "Includes the saved analysis and any private transcript."
        let preview = includePreview ? "Includes a listening preview." : "No listening preview."
        let files = draft.referencedMedia.count
        let versions = draft.reviewVersions.count
        let inventory = files == 1 ? "1 full source file" : "\(files) full source files"
        let history = versions == 1 ? "1 saved version." : "\(versions) saved versions."
        return "\(inventory), including \(hidden) outside the active tracks. \(history) \(text) \(preview)"
    }
}

enum DocumentShareSource: Sendable {
    case audio(ExportSource, ExportScope, ExportInterval)
    case project(TimelineProject)

    @concurrent func prepare(name: String, settings: EncoderSettings, sharing: ProjectSharingOptions = .init(), in location: URL? = nil) async throws -> URL {
        let manager = FileManager.default
        let root = try location ?? manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: Bundle.main.bundleIdentifier ?? "AUdit", directoryHint: .isDirectory)
            .appending(path: "Shares", directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        // Share recipients may read the file after the picker closes. Keep recent staging
        // directories available and age out only older UUID-named directories.
        let expiry = Date.now.addingTimeInterval(-24 * 60 * 60)
        for old in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard UUID(uuidString: old.lastPathComponent) != nil,
                  let modified = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < expiry else { continue }
            try? manager.removeItem(at: old)
        }
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let output: URL
            switch self {
            case let .audio(source, scope, interval):
                let plan = try ExportPlan(source: source, scope: scope,
                                          documentName: name, pattern: "{track_name}", settings: [settings], interval: interval)
                guard let file = plan.files.first else { throw ToolFailure.problem("There is no audio to share.") }
                output = folder.appending(path: file.relativePath)
                try await ExportWriter.writeSingle(plan, to: output)
            case .project(let original):
                let project = try await sharing.portableCopy(of: original)
                let preview = sharing.includePreview ? await ProjectListeningPreview.render(project) : nil
                if sharing.includePreview && preview == nil {
                    throw ToolFailure.problem("The listening preview could not be rendered. Check missing media and effects or turn the preview off.")
                }
                let base = sharing.redacted ? "Mix" : ExportPlan.clean(name)
                var prefix = base[...]
                while prefix.utf8.count > 230 { prefix = prefix.dropLast() }
                let package = folder.appending(path: prefix + ".auditproject", directoryHint: .isDirectory)
                output = folder.appending(path: prefix + ".zip")
                defer { try? manager.removeItem(at: package) }
                try TimelineArchive.write(project, to: package, remembersArchive: false, listeningPreview: preview)
                try Task.checkCancellation()
                let archive = Process()
                archive.executableURL = URL(filePath: "/usr/bin/ditto")
                archive.arguments = ["-c", "-k", "--keepParent", package.path, output.path]
                archive.standardOutput = FileHandle.nullDevice
                archive.standardError = FileHandle.nullDevice
                try archive.run()
                await withTaskCancellationHandler {
                    archive.waitUntilExit()
                } onCancel: {
                    if archive.isRunning { archive.terminate() }
                }
                try Task.checkCancellation()
                guard archive.terminationReason == .exit, archive.terminationStatus == 0 else {
                    throw ToolFailure.problem("The project archive could not be created.")
                }
            }
            try Task.checkCancellation()
            return output
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}

@MainActor enum DocumentSharing {
    static let commands: Set<EditorCommand> = [.shareSelection, .shareProjectMix, .shareProjectArchive, .revealDocument]

    private static func source(for command: EditorCommand, document: NSDocument) -> DocumentShareSource? {
        if let timeline = document.activeTimeline {
            guard timeline.editingAvailable, !timeline.captureStarting else { return nil }
            let snapshot = ExportSource.timeline(timeline.project, timeline.selectedTracks, selection: timeline.selection)
            switch command {
            case .shareSelection:
                guard !snapshot.brackets.isEmpty, snapshot.scopes.contains(.selectedMix),
                      snapshot.brackets.lowerBound >= 0, snapshot.brackets.upperBound <= snapshot.duration else { return nil }
                return .audio(snapshot, .selectedMix, ExportInterval(time: .brackets))
            case .shareProjectMix:
                guard snapshot.scopes.contains(.project) else { return nil }
                return .audio(snapshot, .project, .init())
            case .shareProjectArchive:
                return .project(timeline.project)
            default: return nil
            }
        }
        guard command == .shareSelection, let editor = (document as? SoundDocument)?.session,
              !editor.isBusy else { return nil }
        let snapshot = ExportSource.waveform(editor.clip, editor.selection, editor.selectedChannels)
        return snapshot.scopes.contains(.marked) ? .audio(snapshot, .marked, .init()) : nil
    }

    static func canPerform(_ command: EditorCommand, document: NSDocument?, parent: NSWindow?) -> Bool {
        guard let document else { return false }
        if command == .revealDocument { return document.fileURL?.isFileURL == true }
        guard let parent, parent.windowController?.document as? NSDocument === document,
              parent.attachedSheet == nil, parent.sheetParent == nil, NSApp.modalWindow == nil else { return false }
        return source(for: command, document: document) != nil
    }

    @discardableResult static func perform(_ command: EditorCommand, document: NSDocument?, parent: NSWindow?) -> Bool {
        guard let document, canPerform(command, document: document, parent: parent) else { return false }
        if command == .revealDocument, let url = document.fileURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        }
        guard let parent, let source = source(for: command, document: document) else { return false }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        panel.title = command.title.trimmingCharacters(in: CharacterSet(charactersIn: "…"))
        panel.isReleasedWhenClosed = false
        let name = document.fileURL?.deletingPathExtension().lastPathComponent ?? document.displayName ?? "Untitled"
        let job = ToolWork()
        job.document = document
        job.title = "Prepare Share"
        job.category = .export
        panel.contentViewController = ShortcutSurface.hosting(PrepareShareView(source: source, name: name, job: job) { [weak panel] in
            if let panel { panel.sheetParent?.endSheet(panel) }
        })
        if case .project = source {
            panel.contentMinSize = .init(width: 640, height: 516)
            panel.setContentSize(.init(width: 720, height: 590))
        } else if case .audio(.timeline, .project, _) = source {
            panel.contentMinSize = .init(width: 530, height: 315)
            panel.setContentSize(.init(width: 640, height: 400))
        } else {
            panel.contentMinSize = .init(width: 400, height: 140)
            panel.setContentSize(.init(width: 460, height: 164))
        }
        parent.beginSheet(panel) { _ in job.cancel() }
        return true
    }
}
