import AppKit
import UniformTypeIdentifiers

extension NSDocument {
    @MainActor var activeTimeline: TimelineSession? {
        (self as? TimelineDocument)?.session ?? (self as? SoundDocument)?.timelineSession
    }

    @MainActor var canSaveAudioDocument: Bool {
        if let sound = self as? SoundDocument, sound.savingAudio || sound.savingProjectPackage { return false }
        if let document = self as? TimelineDocument,
           !document.canSaveProject || document.undoHistory.documentIsSaving { return false }
        if let timeline = activeTimeline { return timeline.editingAvailable }
        return (self as? SoundDocument)?.session?.isBusy != true
    }
}

@MainActor enum TimelineFileCommands {
    static func chooseProjectURL(for name: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(importedAs: SoundDocument.projectType)]
        panel.nameFieldStringValue = (name as NSString).deletingPathExtension
        panel.prompt = "Save Project"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFiles(replacing: Bool, then accept: ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = !replacing
        panel.prompt = replacing ? "Replace Track" : "Create Tracks"
        if panel.runModal() == .OK { accept(panel.urls) }
    }

    static func chooseImport(session: TimelineSession, replacing: Bool) {
        let target = session.selectedTrack?.id
        chooseFiles(replacing: replacing) { urls in
            if replacing, let target, let url = urls.first { session.replaceTrack(target, from: url) }
            else if !replacing { session.importFiles(urls) }
        }
    }
}

extension TimelineSession {
    func replaceTrack(_ id: UUID, from url: URL) {
        guard editingAvailable, project.tracks.contains(where: { $0.id == id && !$0.locked }) else { return }
        let original = project, version = revision
        busy = true
        operation = WorkingFolders.task(in: defaults) { [weak self] in
            defer { self?.busy = false }
            do {
                guard let (name, audio) = try await TimelinePCM.importMedia([url], rate: original.sampleRate).first else { return }
                try Task.checkCancellation()
                // A track may have changed while the file was decoded and resampled. Apply the
                // replacement only against the revision that requested it.
                guard let self, revision == version, let index = original.tracks.firstIndex(where: { $0.id == id }) else { return }
                let asset = UUID()
                var next = original
                next.assets[asset] = audio
                next.tracks[index].regions = [TimelineRegion(asset: asset, name: name, start: 0, source: 0..<audio.frameCount)]
                next.tracks[index].retainedEnd = audio.frameCount
                if commit(next, action: "Import and Replace") {
                    selection = 0..<audio.frameCount
                    position = 0
                    requestTrackFocus(id)
                }
            } catch is CancellationError {} catch { self?.errorMessage = error.localizedDescription }
        }
    }

    func exportSelectedTracksPanel() { showAudioExport(.stems) }

    func showAudioExport(_ scope: ExportScope) {
        guard canPerform(scope == .stems ? .exportTracks : .exportSound) else { return }
        let document = NSDocumentController.shared.documents.first { $0.activeTimeline === self }
        let parent = document?.windowControllers.first(where: { $0.window?.isKeyWindow == true })?.window
            ?? document?.windowControllers.first?.window
        MultipleExportWindow.show(.timeline(project, selectedTracks, selection: selection), initial: scope, document: document, parent: parent)
    }
}
