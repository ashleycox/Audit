import AppKit

/// Only AppKit's untitled-document request may start a launch action. That
/// request can precede didFinishLaunching, which tells us whether this was
/// a regular launch or (for example) a request to restore an autosave.
@MainActor
final class DocumentLaunch: NSObject, NSWindowDelegate {
    private let documents: AudioDocumentController
    private let shortcuts: ShortcutStore
    private let perform: @MainActor (EditorCommand) -> Bool
    private let present: @MainActor (NSWindow) -> Void
    private enum Phase { case launching, requested, suppressed, ready }
    private var phase = Phase.launching
    private(set) var chooser: NSWindow?

    init(documents: AudioDocumentController, shortcuts: ShortcutStore = .shared,
         perform: @escaping @MainActor (EditorCommand) -> Bool = ApplicationActions.run,
         present: @escaping @MainActor (NSWindow) -> Void = { $0.makeKeyAndOrderFront(nil) }) {
        self.documents = documents
        self.shortcuts = shortcuts
        self.perform = perform
        self.present = present
        super.init()
        documents.launch = self
    }

    var shouldOpenUntitled: Bool {
        phase != .suppressed && !documents.hasOpenOrOpeningDocuments && DocumentLaunchAction(in: shortcuts.defaults) != .none
    }

    func finishLaunching(defaultLaunch: Bool) {
        let requested = phase == .requested
        phase = defaultLaunch ? .ready : .suppressed
        if requested { openUntitled() }
    }

    /// A Dock reopen is a fresh user request even if a service or a file
    /// association originally launched the application in the background.
    func allowReopen() {
        if phase == .suppressed { phase = .ready }
    }

    func openUntitled() {
        guard shouldOpenUntitled else { return }
        if phase != .ready {
            phase = .requested
            return
        }

        // A second click on the Dock icon must not create another chooser.
        // If the preference has changed, it applies the next time we start.
        if let chooser {
            present(chooser)
            return
        }
        switch DocumentLaunchAction(in: shortcuts.defaults) {
        case .none: break
        case .sound: _ = perform(.newSound)
        case .project: _ = perform(.newProject)
        case .open: _ = perform(.openDocument)
        case .choice:
            let window = NewDocumentView.window(shortcuts: shortcuts, perform: perform) { [weak self] in
                self?.dismissChooser()
            }
            window.delegate = self
            window.center()
            chooser = window
            present(window)
        }
    }

    func dismissChooser() {
        if phase == .requested { phase = .launching }
        chooser?.close()
    }

    func windowWillClose(_ notification: Notification) {
        chooser = nil
    }
}
