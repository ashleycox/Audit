import AppKit

extension EditorCommand {
    var managesRelatedWindows: Bool {
        self == .bringRelatedWindows || self == .returnToDocument || self == .arrangeRelatedWindows
    }
}

/// Detached windows keep their own controllers and delegates. An entry
/// is a weak association with a document, never an inference based on the
/// wording of a title or whichever editor happened to be active last.
@MainActor final class RelatedDocumentWindows: NSObject {
    static let shared = RelatedDocumentWindows()

    private struct Tool {
        weak var window: NSWindow?
        weak var document: NSDocument?
        let title: String
        let subtitle: Bool
        let nameObservation: NSKeyValueObservation
    }

    private var tools: [Tool] = []
    private let hosts = NSHashTable<HostedEditorWindow>.weakObjects()

    func register(_ host: HostedEditorWindow) { hosts.add(host) }

    func hosted(by document: NSDocument) -> [HostedEditorWindow] {
        hosts.allObjects.filter { $0.document === document && $0.instance != nil }
            .sorted { ($0.instance?.uuidString ?? "") < ($1.instance?.uuidString ?? "") }
    }

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(closing(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshTitles), name: NSWindow.didBecomeKeyNotification, object: nil)
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didDeminiaturizeNotification] {
            center.addObserver(self, selector: #selector(screenChanged), name: name, object: nil)
        }
    }

    func attach(_ window: NSWindow, to document: NSDocument?, title: String, subtitle: Bool = false) {
        tools.removeAll { $0.document == nil || $0.window == nil || $0.window === window }
        guard let document else {
            if subtitle { window.subtitle = "" } else { window.title = title }
            return
        }
        // Tool titles can change when a duplicate filename opens or a
        // document is renamed. Its shortcut scope must never change.
        if window.identifier == nil { window.identifier = .init("AUdit.Surface." + title) }
        if window is NSPanel && window.collectionBehavior.intersection([.fullScreenPrimary, .fullScreenNone]).isEmpty {
            window.collectionBehavior.insert(.fullScreenAuxiliary)
        }
        let observation = document.observe(\.displayName, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshTitles() }
        }
        tools.append(.init(window: window, document: document, title: title, subtitle: subtitle, nameObservation: observation))
        refreshTitles()
    }

    func document(for window: NSWindow?) -> NSDocument? {
        guard let window else { return nil }
        if let parent = window.sheetParent { return document(for: parent) }
        if let editor = window as? DocumentWindow { return editor.windowController?.document as? NSDocument }
        return tools.first { $0.window === window }?.document
    }

    private func editor(for document: NSDocument) -> DocumentWindow? {
        let editors = document.windowControllers.compactMap { $0.window as? DocumentWindow }
        return editors.first(where: \.isKeyWindow) ?? editors.first
    }

    func related(to document: NSDocument) -> [NSWindow] {
        tools.compactMap { $0.document === document ? $0.window : nil }
    }

    func canPerform(_ command: EditorCommand, from window: NSWindow?) -> Bool {
        guard let window, window.sheetParent == nil, window.attachedSheet == nil, NSApp.modalWindow == nil,
              let document = document(for: window), let owner = editor(for: document) else { return false }
        switch command {
        case .returnToDocument: return owner !== window
        case .bringRelatedWindows: return !related(to: document).isEmpty || !hosted(by: document).isEmpty
        case .arrangeRelatedWindows:
            return !owner.styleMask.contains(.fullScreen) || !hosted(by: document).isEmpty || related(to: document).contains { !$0.styleMask.contains(.fullScreen) }
        default: return false
        }
    }

    @discardableResult func perform(_ command: EditorCommand, from window: NSWindow?) -> Bool {
        guard canPerform(command, from: window), let window, let document = document(for: window),
              let owner = editor(for: document) else { return false }
        show(command, document: document, owner: owner, invoking: window, screen: window.screen)
        return true
    }

    func perform(_ command: EditorCommand, from helper: HostedEditorWindow) {
        guard command.managesRelatedWindows, let document = helper.document, let owner = editor(for: document),
              NSApp.modalWindow == nil, hosts.contains(helper), helper.instance != nil else { return }
        let point = NSPoint(x: helper.frame.midX, y: helper.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
        // Return is the only operation that transfers keyboard focus out
        // of the helper. The helper explicitly yields activation for it.
        if command == .returnToDocument { NSApp.activate() }
        show(command, document: document, owner: owner, invoking: nil, screen: screen)
    }

    private func show(_ command: EditorCommand, document: NSDocument, owner: DocumentWindow,
                      invoking window: NSWindow?, screen: NSScreen?) {
        if owner.isMiniaturized { owner.deminiaturize(nil) }
        if command == .returnToDocument {
            // Reuse the existing responder, including a field editor with
            // unsaved text. An attached sheet still belongs to its document.
            (owner.attachedSheet ?? owner).makeKeyAndOrderFront(nil)
            return
        }
        let windows = [owner] + related(to: document)
        let helpers = hosted(by: document)
        for member in windows where member.isMiniaturized { member.deminiaturize(nil) }
        if command == .arrangeRelatedWindows, let screen = screen ?? owner.screen ?? NSScreen.main {
            arrange(windows, hosted: helpers, within: screen.visibleFrame)
        } else {
            for helper in helpers { helper.present(front: true) }
        }
        // Keep the invoking window key throughout. When invoked by a helper,
        // the editor and its tools must also rise above other applications.
        for member in windows where member !== window {
            if window == nil { member.orderFrontRegardless() }
            else { member.orderFront(nil) }
        }
        window?.orderFront(nil)
    }

    /// Tile on a single display when each window can fit. Preserve native
    /// minimums, non-resizable tools and tab groups. The shared arrangement
    /// policy uses a cascade when the minimums cannot be tiled.
    func arrange(_ windows: [NSWindow], hosted: [HostedEditorWindow] = [], within area: NSRect) {
        let movable = windows.filter { !$0.styleMask.contains(.fullScreen) && $0.sheetParent == nil }
        let specifications = movable.map { window in
            let minimum = (window.tabbedWindows ?? [window]).reduce(NSSize.zero) { size, tab in
                let frame = tab.frameRect(forContentRect: NSRect(origin: .zero, size: tab.contentMinSize))
                return NSSize(width: max(size.width, frame.width, tab.minSize.width),
                              height: max(size.height, frame.height, tab.minSize.height))
            }
            let resizes = window.styleMask.contains(.resizable)
            return DocumentWindowArrangement.Window(size: window.frame.size, minimum: resizes ? minimum : window.frame.size)
        }
        // Vendor views can be fixed-size. Move the host frame without
        // changing the dimensions negotiated with its plug-in controller.
        let fixed = hosted.map { DocumentWindowArrangement.Window(size: $0.frame.size, minimum: $0.frame.size) }
        let frames = DocumentWindowArrangement.frames(.vertical, windows: specifications + fixed, within: area)
        for (helper, frame) in zip(hosted, frames.dropFirst(movable.count)) {
            var proposed = helper.frame
            proposed.origin = .init(x: frame.minX, y: frame.maxY - proposed.height)
            helper.present(at: Self.recovered(proposed, within: area).origin, front: true)
        }
        for (member, frame) in zip(movable, frames) {
            var proposed = frame
            if !member.styleMask.contains(.resizable) {
                proposed.size = member.frame.size
                proposed.origin.y = frame.maxY - proposed.height
            }
            member.setFrame(Self.recovered(proposed, within: area), display: member.isVisible)
        }
    }

    /// Account for secondary displays above or to the left of the main
    /// screen. Pin the title bar to the visible top edge if a tool's fixed
    /// minimum is larger than the remaining display.
    static func recovered(_ frame: NSRect, within area: NSRect) -> NSRect {
        let x = max(area.minX, min(frame.minX, area.maxX - frame.width))
        let y = min(area.maxY - frame.height, max(frame.minY, area.minY))
        return .init(origin: .init(x: x, y: y), size: frame.size)
    }

    @objc private func screenChanged() {
        // Wait for AppKit to finish reassigning windows to displays after
        // exiting full screen or removing a screen. Never activate a tool.
        Task { @MainActor [weak self] in self?.recoverWindows() }
    }

    private func recoverWindows() {
        let screens = NSScreen.screens
        for helper in hosts.allObjects where helper.instance != nil {
            guard let document = helper.document, let screen = editor(for: document)?.screen ?? NSScreen.main,
                  !screens.contains(where: { $0.visibleFrame.contains(helper.frame) }) else { continue }
            helper.present(at: Self.recovered(helper.frame, within: screen.visibleFrame).origin, front: false)
        }
        for tool in tools {
            guard let window = tool.window, let document = tool.document, let owner = editor(for: document),
                  !window.styleMask.contains(.fullScreen), !window.isMiniaturized,
                  let screen = owner.screen ?? window.screen ?? NSScreen.main else { continue }
            let frame = window.frame
            guard !screens.contains(where: { $0.visibleFrame.contains(frame) }) else { continue }
            let area = screen.visibleFrame
            var proposed = frame
            if window.styleMask.contains(.resizable) {
                proposed.size.width = min(area.width, frame.width)
                proposed.size.height = min(area.height, frame.height)
            }
            window.setFrame(Self.recovered(proposed, within: area), display: window.isVisible)
        }
    }

    @objc private func closing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let document = window.windowController?.document as? NSDocument, window is DocumentWindow {
            // Give each tool its normal close callback. A reused floating
            // transport may already have attached to a different document.
            guard !document.windowControllers.contains(where: {
                $0.window is DocumentWindow && $0.window !== window
            }) else { return }
            for helper in hosted(by: document) { helper.close() }
            let attached = related(to: document)
            tools.removeAll { $0.document === document }
            for member in attached where !(member.windowController is FloatingTransport) { member.close() }
        } else {
            // AppKit may choose another document after a floating tool
            // closes. Only a key tool may return to its owner. Honour a
            // newer key window, modal dialog, minimisation or app switch.
            if window.isKeyWindow, let document = document(for: window), let owner = editor(for: document) {
                Task { @MainActor [weak owner, weak document, weak window] in
                    guard let owner, let document, owner.windowController?.document === document,
                          NSApp.isActive, NSApp.modalWindow == nil, owner.isVisible, !owner.isMiniaturized,
                          NSApp.keyWindow == nil || NSApp.keyWindow === window || NSApp.keyWindow === owner else { return }
                    (owner.attachedSheet ?? owner).makeKey()
                    if owner.firstResponder === owner { _ = owner.focusAudioEditor() }
                }
            }
            tools.removeAll { $0.window == nil || $0.window === window || $0.document == nil }
        }
        updateLabels(excluding: window)
    }

    @objc private func refreshTitles() { updateLabels(excluding: nil) }

    private var documents: [NSDocument] {
        var documents = NSDocumentController.shared.documents
        for document in tools.compactMap(\.document) + hosts.allObjects.compactMap(\.document)
            where !documents.contains(where: { $0 === document }) {
            documents.append(document)
        }
        return documents
    }

    func label(for document: NSDocument) -> String { Self.label(for: document, among: documents) }

    private func updateLabels(excluding window: NSWindow?) {
        guard !tools.isEmpty else { return }
        var documents = self.documents
        documents.removeAll { document in window != nil && editor(for: document) === window }
        for tool in tools {
            guard let document = tool.document, let window = tool.window else { continue }
            let label = Self.label(for: document, among: documents)
            if tool.subtitle {
                if window.subtitle != label { window.subtitle = label }
            } else {
                let title = tool.title + " · " + label
                if window.title != title { window.title = title }
            }
        }
    }

    /// Show a folder only for duplicate names, and only if that one
    /// component disambiguates them. Never expose a full path or home name.
    static func label(for document: NSDocument, among documents: [NSDocument]) -> String {
        let name = document.displayName ?? "Untitled"
        let matching = documents.filter { $0.displayName?.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard matching.count > 1 else { return name }
        func folder(_ document: NSDocument) -> String? {
            guard let url = document.fileURL?.deletingLastPathComponent().standardizedFileURL,
                  url != FileManager.default.homeDirectoryForCurrentUser, url.pathComponents.count > 1,
                  url.deletingLastPathComponent().path != "/Users" else { return nil }
            return url.lastPathComponent
        }
        if let parent = folder(document),
           !matching.contains(where: { $0 !== document && folder($0)?.localizedCaseInsensitiveCompare(parent) == .orderedSame }) {
            return name + " (" + parent + ")"
        }
        let index = matching.firstIndex { $0 === document } ?? 0
        return name + " (" + String(index + 1) + ")"
    }
}
