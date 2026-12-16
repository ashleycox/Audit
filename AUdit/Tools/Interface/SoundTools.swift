import AppKit
import SwiftUI

@MainActor
enum SoundTools {
    private static var actions: SoundToolActions?

    static func canPerform(_ id: SoundToolID, document: NSDocument? = nil) -> Bool {
        actions?.canPerform(id, document: document) == true
    }

    @discardableResult static func perform(_ id: SoundToolID, document: NSDocument? = nil, splitPreset: BatchSplitPreset? = nil,
                 expression: ExpressionPreset? = nil) -> Bool {
        // Check the same registered action provider at dispatch time as in command validation,
        // since the active document may have changed.
        guard let actions, actions.canPerform(id, document: document) else { return false }
        actions.openTool(id, document: document, splitPreset: splitPreset, expression: expression)
        return true
    }

    static func openFinderBatch(_ inputs: FinderBatchInputs) -> Bool {
        guard let actions else { return false }
        actions.openTool(.batch, finderInputs: inputs)
        return true
    }

    static func configure(editor: @escaping () -> EditorSession?) {
        actions = SoundToolActions(editor: editor)
    }
}

enum SoundToolID: String, CaseIterable, Sendable {
    case batch, batchSplit, merge, compare, stats, split, cd, expression, speech, transcribe, openURL, information, saveAll, recent, clearRecent
    case speedMeasurement, album
    var title: String {
        switch self {
        case .expression: "Expression Evaluator"
        case .speedMeasurement: SpeedMeasurementShortcuts.scope
        case .speech: "Speech Converter"
        case .transcribe: "Transcribe Audio"
        case .openURL: "Open URL"
        case .information: "File Information"
        case .saveAll: "Save All"
        case .recent: "Open Recent Document"
        case .clearRecent: "Clear Recent Documents"
        case .batch: "Batch Processing"
        case .batchSplit: BatchSplitShortcuts.scope
        case .merge: "File Merger"
        case .album: AlbumView.scope
        case .compare: "Compare Files"
        case .stats: "Amplitude Statistics"
        case .split: "Split at Markers"
        case .cd: "Read Audio CD Tracks"
        }
    }
}

@MainActor final class SoundToolActions: NSObject, NSMenuItemValidation, NSWindowDelegate {
    private let activeEditor: () -> EditorSession?
    private var windows: [NSWindow: () -> Void] = [:]
    private let saveQueue = DocumentSaveQueue()
    private weak var speedWindow: NSWindow?
    private weak var speedModel: SpeedMeasurementModel?

    init(editor: @escaping () -> EditorSession?) { activeEditor = editor }

    /// The document menu and Run Command supply their original document.
    /// In particular, a project has no waveform, even if another window
    /// has acquired keyboard focus before the command is invoked.
    private func editor(in document: NSDocument?) -> EditorSession? {
        guard let document else { return activeEditor() }
        return (document as? SoundDocument)?.session
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let type = menuItem.identifier.flatMap({ SoundToolID(rawValue: $0.rawValue) }) else { return false }
        return canPerform(type)
    }

    func canPerform(_ type: SoundToolID, document: NSDocument? = nil) -> Bool {
        if type == .information || type == .stats {
            guard (document ?? ApplicationActions.current)?.windowControllers.first?.window?.attachedSheet == nil else { return false }
        }
        switch type {
        case .recent, .clearRecent: return !NSDocumentController.shared.recentDocumentURLs.isEmpty
        case .saveAll: return saveQueue.canSave
        case .information: return document != nil || ApplicationActions.current != nil
        case .album:
            guard let document = document ?? ApplicationActions.current else { return false }
            return AnalysisSource(document: document).ready
        case .transcribe, .stats: return (editor(in: document)?.clip.frameCount ?? 0) > 0
        case .split:
            guard let model = editor(in: document) else { return false }
            return model.cues.contains { $0 > 0 && $0 < model.clip.frameCount }
        default: return true
        }
    }

    @objc func open(_ sender: NSMenuItem) {
        guard let type = sender.identifier.flatMap({ SoundToolID(rawValue: $0.rawValue) }), canPerform(type) else { return }
        openTool(type)
    }

    func openTool(_ type: SoundToolID, document: NSDocument? = nil, finderInputs: FinderBatchInputs? = nil, splitPreset: BatchSplitPreset? = nil,
                 expression: ExpressionPreset? = nil) {
        if type == .speedMeasurement, let speedWindow {
            if NSApp.keyWindow !== speedWindow {
                speedModel?.useProject(document)
                RelatedDocumentWindows.shared.attach(speedWindow, to: document, title: type.title)
            }
            speedWindow.deminiaturize(nil)
            speedWindow.makeKeyAndOrderFront(nil)
            return
        }
        // File details and statistics describe one document snapshot.
        // Keep their lifetime and responder chain with that document.
        if type == .information || type == .stats {
            guard let owner = document ?? ApplicationActions.current,
                  let window = owner.windowControllers.first?.window, window.attachedSheet == nil,
                  let sheet = detailSheet(type, for: owner) else { return }
            window.beginSheet(sheet)
            return
        }
        let job = ToolWork()
        job.document = finderInputs == nil ? document ?? ApplicationActions.current : nil
        job.title = type.title
        if type == .batch || type == .batchSplit { job.category = .batch }
        if type == .transcribe { job.category = .analysis }
        var close = job.cancel
        let contents: NSViewController
        switch type {
        case .saveAll: saveQueue.begin(); return
        case .clearRecent: NSDocumentController.shared.clearRecentDocuments(nil); return
        case .information, .stats: return // Presented by detailSheet above.
        case .recent:
            contents = ShortcutSurface.hosting(RecentSoundsView(urls: NSDocumentController.shared.recentDocumentURLs, job: job))
        case .openURL: contents = ShortcutSurface.hosting(OpenSoundURLView(job: job))
        case .expression: contents = ShortcutSurface.hosting(ExpressionToolView(editor: editor(in: document), job: job, preset: expression))
        case .speedMeasurement:
            let model = SpeedMeasurementModel(document: document)
            speedModel = model
            contents = ShortcutSurface.hosting(SpeedMeasurementView(model: model))
            close = model.close
        case .speech, .transcribe:
            contents = ShortcutSurface.hosting(SpeechToolView(editor: editor(in: document), transcribe: type == .transcribe, job: job))
        case .batch, .merge, .cd:
            contents = ShortcutSurface.hosting(FileProcessingView(merge: type == .merge, disc: type == .cd,
                                                                  profile: type == .batch ? AudioClipboard.shared.reference : nil,
                                                                  job: job, initialFiles: finderInputs?.files ?? []))
            if let finderInputs {
                close = {
                    let operation = job.operation
                    job.cancel()
                    Task {
                        await operation?.value
                        await finderInputs.remove()
                    }
                }
            }
        case .batchSplit:
            let source = (document ?? ApplicationActions.current).map { AnalysisSource(document: $0) }
            let defaults = source?.timeline?.defaults ?? source?.waveform?.defaults ?? .standard
            let setup = BatchSplitSetup(job: job, defaults: defaults)
            if let splitPreset { setup.apply(splitPreset.options, locale: .current) }
            contents = ShortcutSurface.hosting(BatchSplitAudioView(job: job, setup: setup))
            close = setup.close
        case .album:
            guard let document = document ?? ApplicationActions.current else { return }
            let workspace = AlbumWorkspace(document: document, job: job)
            contents = ShortcutSurface.hosting(AlbumView(model: workspace))
            close = workspace.close
        case .compare: contents = ShortcutSurface.hosting(CompareAudioView(job: job))
        case .split:
            guard let sound = editor(in: document) else { return }
            contents = ShortcutSurface.hosting(CueExportView(clip: sound.clip, cues: sound.cues,
                                                                  name: (sound.displayName as NSString).deletingPathExtension, job: job))
        }
        let window = NSWindow(contentViewController: contents)
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.title = type.title
        window.isReleasedWhenClosed = false
        window.delegate = self
        if type == .batchSplit {
            window.identifier = .init("AUdit.Surface." + BatchSplitShortcuts.scope)
            window.contentMinSize = .init(width: 480, height: 500)
        }
        if type == .album {
            window.identifier = .init("AUdit.Surface." + AlbumView.scope)
            window.contentMinSize = .init(width: 570, height: 552)
            window.setContentSize(.init(width: 640, height: 630))
        } else if type == .speedMeasurement {
            speedWindow = window
            window.identifier = .init("AUdit.Surface." + SpeedMeasurementShortcuts.scope)
            window.contentMinSize = .init(width: 560, height: 540)
            window.setContentSize(.init(width: 660, height: 710))
        } else {
            window.setContentSize(NSSize(width: 580, height: type == .batchSplit ? 560 : 520))
        }
        window.center()
        switch type {
        case .album:
            RelatedDocumentWindows.shared.attach(window, to: document ?? ApplicationActions.current, title: type.title)
        case .split, .transcribe, .speech, .expression:
            RelatedDocumentWindows.shared.attach(window, to: editor(in: document)?.analysisDocument, title: type.title)
        case .speedMeasurement:
            RelatedDocumentWindows.shared.attach(window, to: document, title: type.title)
        default: break
        }
        windows[window] = close
        window.makeKeyAndOrderFront(nil)
    }

    func detailSheet(_ type: SoundToolID, for document: NSDocument, job: ToolWork = ToolWork()) -> NSPanel? {
        let sheet = NSPanel()
        sheet.title = type.title
        sheet.styleMask = [.titled, .resizable]
        sheet.identifier = .init("AUdit.Surface." + type.title)
        job.title = type.title
        job.document = document
        let dismiss = { @MainActor [weak sheet] in
            guard let sheet, let parent = sheet.sheetParent else { return }
            job.cancel()
            parent.endSheet(sheet)
        }
        switch type {
        case .information:
            let view = DocumentInformationView(document: document, job: job, dismiss: dismiss)
            sheet.contentViewController = ShortcutSurface.hosting(view)
        case .stats:
            guard let sound = editor(in: document), sound.clip.frameCount > 0 else { return nil }
            let view = AmplitudeStatisticsView(clip: sound.clip, selection: sound.selection, job: job, dismiss: dismiss)
            sheet.contentViewController = ShortcutSurface.hosting(view)
        default: return nil
        }
        sheet.setContentSize(.init(width: 550, height: 470))
        return sheet
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if speedWindow === window { speedWindow = nil; speedModel = nil }
        windows.removeValue(forKey: window)?()
    }
}
