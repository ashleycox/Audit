import AppKit

@MainActor final class DocumentCloseReview: NSObject {
    private(set) var active = false

    func canClose(_ controller: NSDocumentController) -> Bool {
        guard !active, !controller.documents.isEmpty, NSApp.modalWindow == nil else { return false }
        return controller.documents.allSatisfy { document in
            if let session = document.activeTimeline, session.recording || session.busy { return false }
            if (document as? SoundDocument)?.session?.isBusy == true { return false }
            return document.windowControllers.allSatisfy { $0.window?.attachedSheet == nil }
        }
    }

    func begin(_ controller: NSDocumentController) -> Bool {
        guard canClose(controller) else { return false }
        active = true
        controller.closeAllDocuments(withDelegate: self, didCloseAllSelector: #selector(reviewFinished(_:didClose:context:)), contextInfo: nil)
        return true
    }

    @objc private func reviewFinished(_ controller: NSDocumentController, didClose: Bool, context: UnsafeMutableRawPointer?) {
        active = false
    }
}

enum DocumentWindowArrangement {
    enum Style { case cascade, horizontal, vertical }
    struct Window {
        let size: NSSize
        let minimum: NSSize
    }

    /// Sort by current z-order, keep each tab group intact and arrange windows
    /// independently within each screen's visible frame on the current Space.
    @MainActor static func groups(in candidates: [NSWindow] = NSApp.orderedWindows, includingSingle: Bool = false) -> [[NSWindow]] {
        let windows = candidates.filter { window in
            guard window.isVisible, window.isOnActiveSpace, !window.isMiniaturized, !window.styleMask.contains(.fullScreen),
                  window.sheetParent == nil, window.attachedSheet == nil, window.screen != nil,
                  window.windowController?.document is NSDocument else { return false }
            if let selected = window.tabGroup?.selectedWindow { return selected === window }
            return true
        }
        return NSScreen.screens.compactMap { screen in
            let group = windows.filter { $0.screen == screen }
            return group.count >= (includingSingle ? 1 : 2) ? group : nil
        }
    }

    @MainActor static func apply(_ style: Style, windows: [NSWindow] = NSApp.orderedWindows, includingSingle: Bool = false) -> Bool {
        let groups = groups(in: windows, includingSingle: includingSingle)
        for windows in groups {
            guard let screen = windows.first?.screen else { continue }
            let descriptions = windows.map { window in
                // A tab group has to fit its largest minimum in each dimension. Convert each
                // tab's content minimum into frame coordinates before choosing the group
                // minimum.
                let minimum = (window.tabbedWindows ?? [window]).reduce(NSSize.zero) { size, tab in
                    let frame = tab.frameRect(forContentRect: NSRect(origin: .zero, size: tab.contentMinSize))
                    return NSSize(width: max(size.width, frame.width, tab.minSize.width),
                                  height: max(size.height, frame.height, tab.minSize.height))
                }
                return Window(size: window.frame.size, minimum: minimum)
            }
            let frames = frames(style, windows: descriptions, within: screen.visibleFrame)
            for (window, frame) in zip(windows, frames) { window.setFrame(frame, display: true) }
        }
        return !groups.isEmpty
    }

    static func frames(_ style: Style, windows: [Window], within area: NSRect) -> [NSRect] {
        guard !windows.isEmpty, area.width > 0, area.height > 0 else { return [] }
        let count = windows.count
        if style != .cascade {
            // Try progressively more lanes in the requested direction. Each lane is limited
            // by its largest member, and spare space can be divided only after all minima
            // fit.
            for lanes in 1...count {
                let breadth = (count + lanes - 1) / lanes
                let columns = style == .horizontal ? lanes : breadth, rows = style == .horizontal ? breadth : lanes
                var widths = [CGFloat](repeating: 0, count: columns), heights = [CGFloat](repeating: 0, count: rows)
                func cell(_ i: Int) -> (column: Int, row: Int) {
                    style == .horizontal ? (i / rows, i % rows) : (i % columns, i / columns)
                }
                for (i, window) in windows.enumerated() {
                    let (c, r) = cell(i)
                    widths[c] = max(widths[c], window.minimum.width)
                    heights[r] = max(heights[r], window.minimum.height)
                }
                guard let xs = divisions(widths, extent: area.width), let ys = divisions(heights, extent: area.height) else { continue }
                return windows.indices.map { i in
                    let (c, r) = cell(i)
                    return NSRect(x: area.minX + xs[c], y: area.maxY - ys[r + 1], width: xs[c + 1] - xs[c], height: ys[r + 1] - ys[r])
                }
            }
        }
        // If a screen cannot fit all minimum sizes, overlap the windows with
        // their title bars on screen. Keep the frontmost window last in the cascade.
        let maximumWidth = windows.map(\.minimum.width).max() ?? 0, maximumHeight = windows.map(\.minimum.height).max() ?? 0
        let intervals = CGFloat(max(1, count - 1))
        let step = max(0, min(24, (area.width - maximumWidth) / intervals, (area.height - maximumHeight) / intervals))
        return windows.enumerated().map { i, item in
            let offset = (CGFloat(count - 1 - i) * step).rounded(.down)
            let width = max(item.minimum.width, min(item.size.width, area.width - intervals * step))
            let height = max(item.minimum.height, min(item.size.height, area.height - intervals * step))
            return NSRect(x: area.minX + offset, y: area.maxY - offset - height, width: width, height: height)
        }
    }

    private static func divisions(_ minima: [CGFloat], extent: CGFloat) -> [CGFloat]? {
        let spare = extent - minima.reduce(0, +)
        guard spare >= 0 else { return nil }
        let extra = spare / CGFloat(minima.count)
        var edges: [CGFloat] = [0], position: CGFloat = 0
        for minimum in minima { position += minimum + extra; edges.append(position) }
        edges[edges.count - 1] = extent
        return edges
    }
}


@MainActor final class AutomaticWindowTiling {
    static let preference = "automaticallyTileDocumentWindows"
    static let shared = AutomaticWindowTiling()
    private let enabled: () -> Bool
    private let candidates: () -> [NSWindow]
    private var screens = Set<NSScreen>()
    private(set) var pendingUpdate: Task<Void, Never>?

    init(enabled: @escaping () -> Bool = { UserDefaults.standard.bool(forKey: preference) },
         candidates: @escaping () -> [NSWindow] = { NSApp.orderedWindows }) {
        self.enabled = enabled
        self.candidates = candidates
    }

    func affectedScreen(of window: NSWindow) -> NSScreen? {
        guard enabled(), window.windowController?.document is NSDocument else { return nil }
        let visible = window.tabGroup?.selectedWindow ?? window
        guard visible.isVisible, visible.isOnActiveSpace, !visible.isMiniaturized,
              !visible.styleMask.contains(.fullScreen) else { return nil }
        return visible.screen
    }

    func schedule(on screen: NSScreen?) {
        guard let screen else { return }
        screens.insert(screen)
        guard pendingUpdate == nil else { return }
        // AppKit finishes tab selection and closing before the next main-actor turn.
        pendingUpdate = Task { @MainActor in
            let affected = screens
            screens.removeAll()
            pendingUpdate = nil
            guard enabled() else { return }
            let windows = candidates().filter { $0.screen.map(affected.contains) == true }
            _ = DocumentWindowArrangement.apply(.horizontal, windows: windows, includingSingle: true)
        }
    }
}
