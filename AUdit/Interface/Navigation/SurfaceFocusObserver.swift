import AppKit

/// Watch only the application's hosted controls. System panels and plug-in
/// editors keep their own key loops. Each sheet's parent has a separate
/// bookmark so nested confirmations return to the right field.
@MainActor final class SurfaceFocusObserver: NSObject {
    static let shared = SurfaceFocusObserver()
    private let hosts = NSHashTable<NSViewController>.weakObjects()
    private let origins = NSMapTable<NSWindow, WindowFocus>.weakToStrongObjects()

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(enter), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(begin), name: NSWindow.willBeginSheetNotification, object: nil)
        center.addObserver(self, selector: #selector(end), name: NSWindow.didEndSheetNotification, object: nil)
    }

    func register(_ controller: NSViewController) { hosts.add(controller) }

    private func surface(_ note: Notification) -> NSWindow? {
        guard let window = note.object as? NSWindow, !(window is DocumentWindow),
              window.identifier?.rawValue.hasPrefix("AUdit.Surface.") == true ||
              window.contentViewController.map(hosts.contains) == true else { return nil }
        return window
    }

    @objc private func enter(_ note: Notification) {
        guard let window = surface(note) else { return }
        Task { @MainActor [weak window] in
            guard let window, window.isKeyWindow, window.isVisible else { return }
            WindowFocus.focusFirstControl(in: window)
        }
    }

    @objc private func begin(_ note: Notification) {
        guard let window = surface(note) else { return }
        origins.setObject(WindowFocus(window), forKey: window)
    }

    @objc private func end(_ note: Notification) {
        guard let window = surface(note), let origin = origins.object(forKey: window) else { return }
        origins.removeObject(forKey: window)
        let previous = window.firstResponder
        Task { @MainActor [weak window, weak previous] in
            guard let window, window.isKeyWindow, window.attachedSheet == nil,
                  window.firstResponder === previous || window.firstResponder === window else { return }
            if !origin.restore(in: window) { WindowFocus.focusFirstControl(in: window) }
        }
    }
}
