import AppKit
import AVFAudio

enum PausedWindMode: String, CaseIterable {
    case hold, step, continuous
    static let preference = "pausedWindMode"

    static var selected: Self {
        UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .hold
    }

    var title: String {
        switch self {
        case .hold: "Hold to wind"
        case .step: "Jump one step silently"
        case .continuous: "Keep winding"
        }
    }
}

/// A key release belongs to the physical key that started the wind, even if its modifiers change.
@MainActor
final class PausedWinding: NSObject {
    enum Action {
        case continuous
        case hold(NSEvent, end: Int)
        case audition(to: Int)
        case step(to: Int)
    }

    func action(isPaused: Bool, event: NSEvent?, forward: Bool, frame: Int, end: Int, step: Int) -> Action {
        guard isPaused || isHolding else { return .continuous }
        let limit = forward ? end : 0
        // Clamp the distance before adding or subtracting it. The document endpoint itself is a
        // valid stopped playhead position.
        let next = forward ? frame + min(step, end - frame) : frame - min(step, frame)
        switch PausedWindMode.selected {
        case .continuous: return .continuous
        case .step: return .step(to: next)
        case .hold:
            if frame == limit { return .step(to: frame) }
            if let event { return .hold(event, end: limit) }
            return .audition(to: next)
        }
    }

    private enum Trigger: Equatable {
        case key(UInt16), mouse
    }
    private var trigger: Trigger?
    private var keyMonitor: Any?
    private var onRelease: ((UInt64?) -> Void)?
    var isHolding: Bool { trigger != nil }

    func track(_ event: NSEvent, onRelease: @escaping (UInt64?) -> Void) {
        cancel()
        switch event.type {
        case .keyDown: trigger = .key(event.keyCode)
        case .leftMouseDown: trigger = .mouse
        default: return
        }
        self.onRelease = onRelease
        // AppKit may route a modified key equivalent away from the originating responder.
        if event.type == .keyDown {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] up in
                self?.release(up) == true ? nil : up
            }
        }
        let notices = NotificationCenter.default
        notices.addObserver(self, selector: #selector(focusDidChange(_:)), name: NSApplication.willResignActiveNotification, object: NSApp)
        if let window = event.window ?? NSApp.keyWindow {
            notices.addObserver(self, selector: #selector(focusDidChange(_:)), name: NSWindow.didResignKeyNotification, object: window)
            notices.addObserver(self, selector: #selector(focusDidChange(_:)), name: NSWindow.willCloseNotification, object: window)
        }
    }

    @discardableResult func release(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyUp: guard trigger == .key(event.keyCode) else { return false }
        case .leftMouseUp, .leftMouseDragged: guard trigger == .mouse else { return false }
        default: return false
        }
        finish(at: AVAudioTime.hostTime(forSeconds: event.timestamp))
        return true
    }

    @objc private func focusDidChange(_ notification: Notification) { lostFocus() }

    func lostFocus() { finish(at: nil) }

    private func finish(at hostTime: UInt64?) {
        let action = onRelease
        cancel()
        action?(hostTime)
    }

    isolated deinit { cancel() }

    func cancel() {
        guard trigger != nil else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        NotificationCenter.default.removeObserver(self)
        keyMonitor = nil
        trigger = nil
        onRelease = nil
    }
}
