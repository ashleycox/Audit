import AppKit
import Testing
@testable import AUdit

@MainActor struct ClipCommandGuidanceTests {
    @Test(arguments: [EditorCommand.effectsRack, .alignRecording, .restoreSpeed])
    func lockedFocusedTrackAndGapsGiveActionableAdvice(_ command: EditorCommand) throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        let document = TimelineDocument()
        defer { document.close() }
        document.attach(session)
        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 500),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: window))
        let id = UUID()
        let audio = try AudioClip(samples: [[0, 0.2, 0.5, 0.1]], sampleRate: 48_000)
        let clip = TimelineRegion(asset: id, name: "Clip", start: 2, source: 0..<4)
        let first = TimelineTrack(name: "Dialogue", regions: [clip])
        let locked = TimelineTrack(name: "Music", locked: true)
        session.load(.init(tracks: [first, locked], assets: [id: audio]))
        session.selectTrack(first.id)
        let menus = ApplicationMenus(shortcuts: ShortcutStore(defaults: defaults), keyWindow: { window })
        session.keyboardFocusTrack = locked.id
        #expect(!session.canPerform(command))
        #expect(menus.unavailableReason(command, in: window) == CommandGuidance.unlock(locked))
        session.keyboardFocusTrack = first.id
        #expect(menus.unavailableReason(command, in: window)?.contains("inside a clip on Dialogue") == true)
        session.seek(2, announce: false)
        #expect(session.canPerform(command))
        #expect(menus.unavailableReason(command, in: window) == nil)
        #expect(!session.canPerform(command, at: 6))
    }
}
