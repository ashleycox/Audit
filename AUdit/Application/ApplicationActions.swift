import AppKit
import SwiftUI

@MainActor
enum ApplicationActions {
    private static var settings: NSWindowController?
    private static var output: NSWindowController?
    private static var shortcuts: NSWindowController?
    private static var control: FloatingTransport?
    static let closeReview = DocumentCloseReview()
    private static var listening: PlaybackInspector?
    static weak var lastEditorWindow: NSWindow? {
        didSet { refreshListeningTarget() }
    }

    static func refreshListeningTarget() {
        listening?.follow(lastEditorWindow?.windowController?.document as? NSDocument)
    }
    static weak var auxiliaryMenus: ApplicationMenus?
    // Start at the keyboard's window, then try the document behind a floating panel and
    // AppKit's current document.
    static var current: NSDocument? {
        (NSApp.keyWindow?.windowController?.document as? NSDocument) ??
            (NSApp.mainWindow?.windowController?.document as? NSDocument) ?? NSDocumentController.shared.currentDocument
    }

    @discardableResult static func run(_ command: EditorCommand) -> Bool {
        let documents = NSDocumentController.shared
        switch command {
        case .newSound, .newProject:
            do {
                let type = command == .newSound ? "com.microsoft.waveform-audio" : "com.tbmw.audit.project"
                let doc = try documents.makeUntitledDocument(ofType: type)
                doc.fileType = type
                documents.addDocument(doc)
                doc.makeWindowControllers()
                doc.showWindows()
            } catch { NSApp.presentError(error) }
        case .openDocument: documents.openDocument(nil)
        case .saveDocument, .saveAs:
            guard let current, current.canSaveAudioDocument else { return false }
            if command == .saveDocument { current.save(nil) } else { current.saveAs(nil) }
        case .closeDocument: NSApp.keyWindow?.performClose(nil)
        case .closeAllDocuments: return closeReview.begin(documents)
        case .cascadeDocuments: return DocumentWindowArrangement.apply(.cascade)
        case .tileDocumentsHorizontally: return DocumentWindowArrangement.apply(.horizontal)
        case .tileDocumentsVertically: return DocumentWindowArrangement.apply(.vertical)
        case .openHelp: NSApp.showHelp(nil)
        case .quickRecord, .openLatestTake, .showQuickRecording, .manageQuickRecordingPresets:
            return RecordingMenuController.shared.perform(command)
        case .pauseRecording, .stopRecording:
            let quick = RecordingMenuController.shared
            // A focused recording surface gets the first chance to stop or pause its own
            // take. If the timeline can handle the command, leave it to the caller's
            // timeline dispatch.
            if quick.ownsControls(NSApp.keyWindow) { return quick.controlQuickTake(command) }
            if WaveRecordingPanel.handle(command) { return true }
            if let editor = (current as? SoundDocument)?.session, editor.dictation.canPerform(command) {
                editor.dictation.perform(command, in: editor)
                return true
            }
            if current?.activeTimeline?.canPerform(command) == true { return false }
            return quick.controlQuickTake(command)
        case .showControl: showControl()
        case .switchControl: if control?.returnToWaveform() != true { showControl() }
        // Use a stable window ordering when cycling so bringing a window forward does not
        // change the rest of the cycle.
        case .nextSoundWindow:
            let sounds = soundWindows
            guard !sounds.isEmpty else { return true }
            let index = sounds.firstIndex { $0 === NSApp.mainWindow } ?? -1
            FloatingTransport.focusWaveform(in: sounds[(index + 1) % sounds.count])
        case .playbackOutput:
            if output == nil {
                let inspector = PlaybackInspector()
                listening = inspector
                let panel = NSPanel(contentViewController: ShortcutSurface.hosting(PlaybackOutputControls(inspector: inspector)))
                panel.title = "Playback Output"
                panel.isReleasedWhenClosed = false
                panel.styleMask = [.titled, .closable, .utilityWindow, .resizable]
                panel.contentMinSize = .init(width: 480, height: 398)
                panel.setContentSize(.init(width: 520, height: 420))
                panel.center()
                output = NSWindowController(window: panel)
            }
            refreshListeningTarget()
            output?.window?.makeKeyAndOrderFront(nil)
        case .customizeToolbar: NSApp.keyWindow?.toolbar?.runCustomizationPalette(nil)
        case .showShortcuts:
            InterfaceShortcuts.shared.discoverOpenWindows()
            if shortcuts == nil {
                let window = NSWindow(contentViewController: ShortcutSurface.hosting(ShortcutPreferences().frame(minWidth: 500, minHeight: 380)))
                window.title = "Keyboard Shortcuts"
                window.styleMask = [.titled, .closable, .resizable]
                window.isReleasedWhenClosed = false
                window.center()
                shortcuts = NSWindowController(window: window)
            }
            shortcuts?.window?.makeKeyAndOrderFront(nil)
        case .showSettings:
            showSettings()
        default: return auxiliaryMenus?.handle(command) ?? false
        }
        return true
    }

    static func record(in editor: EditorSession) {
        WaveRecordingPanel.show(for: editor)
    }

    static func showSettings(_ pane: SettingsPane? = nil, setting key: String? = nil) {
        if settings == nil { settings = SettingsWindowController() }
        // Reuse the existing Settings window. When a command names a preference, resolve its
        // catalogue entry before showing the pane.
        if let pane, let controller = settings as? SettingsWindowController {
            let entry = key.flatMap { key in SettingEntry.catalogue(in: controller.navigation.defaults).first { $0.key == key } }
            controller.navigation.show(pane, setting: entry)
        }
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    static var soundWindows: [NSWindow] {
        NSDocumentController.shared.documents.compactMap { $0 as? SoundDocument }
            .filter { $0.session != nil }.compactMap { $0.windowControllers.first?.window }.sorted { $0.windowNumber < $1.windowNumber }
    }

    static func didChangeEditor(in document: SoundDocument) {
        if let owner = document.windowControllers.first?.window { control?.detach(from: owner) }
    }

    static func showControl() {
        guard let document = current as? SoundDocument, let owner = document.windowControllers.first?.window else { return }
        if control == nil { control = FloatingTransport() }
        control?.present(for: owner)
    }
}
