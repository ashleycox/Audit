import AppKit
import SwiftUI

@MainActor
final class FloatingTransport: NSWindowController {
    private weak var waveformWindow: NSWindow?
    private weak var editor: EditorSession?

    init() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.identifier = .init("AUdit.Surface.Control")
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        super.init(window: panel)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(activated(_:)), name: NSWindow.didBecomeMainNotification, object: nil)
        center.addObserver(self, selector: #selector(activated(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(closing(_:)), name: NSWindow.willCloseNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present(for owner: NSWindow) {
        let firstPresentation = editor == nil
        guard follow(owner) else { return }
        if firstPresentation { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    @discardableResult func returnToWaveform() -> Bool {
        guard window?.isKeyWindow == true, let waveformWindow else { return false }
        Self.focusWaveform(in: waveformWindow)
        return true
    }

    static func focusWaveform(in window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        func find(_ view: NSView) -> WaveformInput? {
            if let waveform = view as? WaveformInput, !waveform.overview { return waveform }
            for child in view.subviews { if let waveform = find(child) { return waveform } }
            return nil
        }
        if let content = window.contentView, let waveform = find(content) { window.makeFirstResponder(waveform) }
    }

    @objc private func activated(_ note: Notification) {
        guard window?.isVisible == true, let newOwner = note.object as? NSWindow else { return }
        _ = follow(newOwner)
    }

    @objc private func closing(_ note: Notification) {
        guard let closed = note.object as? NSWindow, closed === waveformWindow else { return }
        let alternative = NSApp.orderedWindows.first { $0 !== closed && ($0.windowController?.document as? SoundDocument)?.session != nil }
        if let alternative { _ = follow(alternative) }
        else {
            window?.orderOut(nil)
            window?.contentViewController = nil
            waveformWindow = nil
            editor = nil
        }
    }

    func detach(from owner: NSWindow) {
        guard waveformWindow === owner else { return }
        if let window { RelatedDocumentWindows.shared.attach(window, to: nil, title: "Control") }
        window?.orderOut(nil)
        window?.contentViewController = nil
        waveformWindow = nil
        editor = nil
    }

    // The panel can attach only to a waveform editor with a live session. Other windows may
    // become key without providing a transport target.
    private func follow(_ next: NSWindow) -> Bool {
        guard let doc = next.windowController?.document as? SoundDocument, let session = doc.session, let window else { return false }
        waveformWindow = next
        RelatedDocumentWindows.shared.attach(window, to: doc, title: "Control")
        if editor !== session {
            editor = session
            let host = ShortcutSurface.hosting(TransportControls(session: session).padding())
            window.contentViewController = host
            window.setContentSize(host.view.fittingSize)
        }
        return true
    }
}
