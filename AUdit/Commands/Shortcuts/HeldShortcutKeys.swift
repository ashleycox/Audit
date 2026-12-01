import AppKit
import AVFAudio

@MainActor protocol HeldShortcutSession: AnyObject {
    func startHeldPlayback(_ command: EditorCommand, event: NSEvent) -> Bool
    func releaseSlowPlayback(at hostTime: UInt64?)
}

extension EditorSession: HeldShortcutSession {}

extension TimelineSession: HeldShortcutSession {
    func startHeldPlayback(_ command: EditorCommand, event: NSEvent) -> Bool {
        perform(command, at: AVAudioTime.hostTime(forSeconds: event.timestamp), inputEvent: event, holdingSlowPlayback: true)
    }
}

@MainActor protocol EditorKeyTarget: AnyObject where Self: NSResponder {
    associatedtype Session: HeldShortcutSession
    var session: Session? { get }
    var heldShortcutKeys: HeldShortcutKeys { get }
}

/// Retain the physical key codes for release even when the layout or modifier flags change.
@MainActor final class HeldShortcutKeys {
    private struct Prefix {
        let key: String
        let event: NSEvent
        var used = false

        func press(at timestamp: TimeInterval) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                timestamp: timestamp, windowNumber: event.windowNumber, context: nil, characters: event.characters ?? "",
                charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "", isARepeat: false, keyCode: event.keyCode) ?? event
        }
    }

    private var prefix: Prefix?
    private var activeKeyCode: UInt16?
    private weak var activeSession: (any HeldShortcutSession)?

    func handle(_ event: NSEvent, store: ShortcutStore, session: (any HeldShortcutSession)?,
                dispatchSingle: (NSEvent) -> Void) -> Bool {
        // Release against the original physical key codes. The glyph for a key-up can differ
        // if the user releases a modifier or changes the input source while holding it.
        if event.type == .keyUp {
            if let prefix, prefix.event.keyCode == event.keyCode {
                self.prefix = nil
                finish(at: event)
                if !prefix.used {
                    dispatchSingle(prefix.press(at: event.timestamp))
                    return false
                }
                return true
            }
            if activeKeyCode == event.keyCode {
                finish(at: event)
                return true
            }
            return false
        }

        if let prefix, prefix.event.keyCode == event.keyCode { return true }
        if activeKeyCode == event.keyCode { return true }
        guard let session, let chord = ShortcutChord(event: event) else { return false }
        if let prefix, let command = store.heldCommand(for: chord, event: event, heldKey: prefix.key) {
            guard !event.isARepeat else { return true }
            // Once the second key matches a held binding, suppress the prefix's ordinary
            // command even if the current editor cannot start playback.
            self.prefix?.used = true
            if session.startHeldPlayback(command, event: event) {
                activeKeyCode = event.keyCode
                activeSession = session
            }
            return true
        }
        guard !event.isARepeat else { return false }
        // Dispatch a pending single key before an unrelated key so ordinary shortcuts keep their order.
        if let prefix, !prefix.used {
            self.prefix = nil
            dispatchSingle(prefix.press(at: event.timestamp))
            return false
        }
        guard prefix == nil, store.isHeldKey(chord) else { return false }
        prefix = Prefix(key: chord.key, event: event)
        return true
    }

    func cancel() {
        prefix = nil
        finish(at: nil)
    }

    private func finish(at event: NSEvent?) {
        let session = activeSession
        activeSession = nil
        activeKeyCode = nil
        session?.releaseSlowPlayback(at: event.map { AVAudioTime.hostTime(forSeconds: $0.timestamp) })
    }
}
