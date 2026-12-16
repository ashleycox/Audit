import AppKit

@MainActor
final class UndoHistoryWindows: NSObject, NSWindowDelegate {
    static let scope = "Undo History"
    private static let shared = UndoHistoryWindows()
    private var windows: [ObjectIdentifier: (window: NSWindow, browser: UndoHistoryBrowserModel)] = [:]
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("history.edits", "Edits", "Focus"),
        ("history.search", "Search Edits", "Focus"),
        ("history.showCurrent", "Show Current", "Activate"),
        ("history.playSelected", "Play Selected", "Activate"),
        ("history.playCurrent", "Play Current", "Activate"),
        ("history.stop", "Stop Preview", "Activate"),
        ("history.openCopy", "Open Copy", "Activate"),
        ("history.restore", "Restore Version", "Activate"),
        ("history.previewStart", "Preview Start", "Focus"),
        ("history.previewStart", "Preview Start", "Increase"),
        ("history.previewStart", "Preview Start", "Decrease")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: $0.2, label: $0.1) })

    // Commands from the auxiliary history browser resolve to its original document.
    static func target(in window: NSWindow?) -> NSDocument? {
        browser(in: window)?.document ?? window?.windowController?.document as? NSDocument
    }

    static func browser(in window: NSWindow?) -> UndoHistoryBrowserModel? {
        guard let window else { return nil }
        return shared.windows.values.first { $0.window === window }?.browser
    }

    static func canShow(_ document: NSDocument?) -> Bool {
        guard let document, document.documentUndoHistory?.currentID != nil, NSApp.modalWindow == nil else { return false }
        return document.windowControllers.allSatisfy { $0.window?.attachedSheet == nil }
    }

    static func show(_ document: NSDocument?) -> Bool {
        guard let document, canShow(document), let history = document.documentUndoHistory else { return false }
        history.prepareForPresentation()
        let id = ObjectIdentifier(document)
        if let item = shared.windows[id] {
            if item.window.isMiniaturized { item.window.deminiaturize(nil) }
            item.window.makeKeyAndOrderFront(nil)
            return true
        }
        let browser = UndoHistoryBrowserModel(document: document, history: history)
        let window = makeWindow(browser)
        window.delegate = shared
        shared.windows[id] = (window, browser)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    static func makeWindow(_ browser: UndoHistoryBrowserModel) -> NSWindow {
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(UndoHistoryBrowser(model: browser), sizing: []))
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.identifier = .init("AUdit.Surface." + scope)
        window.isReleasedWhenClosed = false
        window.title = scope + (browser.document.map { " · " + $0.displayName } ?? "")
        RelatedDocumentWindows.shared.attach(window, to: browser.document, title: scope)
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = .init(width: 740, height: 540)
        window.setContentSize(.init(width: 920, height: 640))
        return window
    }

    static func close(_ document: NSDocument) {
        shared.windows[ObjectIdentifier(document)]?.window.close()
    }

    static func stopAuditions(except owner: HistoryPreview? = nil) {
        for (_, browser) in shared.windows.values where browser.preview !== owner && browser.preview.side != nil {
            browser.stopPreview()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        Self.browser(in: notification.object as? NSWindow)?.stopPreview()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = windows.first(where: { $0.value.window === window })?.key else { return }
        windows.removeValue(forKey: id)?.browser.stopPreview()
    }
}
