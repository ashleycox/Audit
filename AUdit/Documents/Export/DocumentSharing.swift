import AppKit
import SwiftUI

enum DocumentShareSource: Sendable {
    case audio(ExportSource, ExportScope, ExportInterval)
    case project(TimelineProject)

    @concurrent func prepare(name: String, settings: EncoderSettings, in location: URL? = nil) async throws -> URL {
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
            case .project(let project):
                let base = ExportPlan.clean(name)
                var prefix = base[...]
                while prefix.utf8.count > 230 { prefix = prefix.dropLast() }
                let package = folder.appending(path: prefix + ".auditproject", directoryHint: .isDirectory)
                output = folder.appending(path: prefix + ".zip")
                defer { try? manager.removeItem(at: package) }
                try TimelineArchive.write(project, to: package, remembersArchive: false)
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
        panel.contentViewController = ShortcutSurface.hosting(PrepareShareView(source: source, name: name, job: job) { [weak panel] in
            if let panel { panel.sheetParent?.endSheet(panel) }
        })
        panel.contentMinSize = .init(width: 400, height: 140)
        panel.setContentSize(.init(width: 460, height: 164))
        parent.beginSheet(panel) { _ in job.cancel() }
        return true
    }
}
