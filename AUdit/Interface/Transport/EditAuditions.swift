import Observation

/// Comparison and review auditions share the document transport's listening space.
@MainActor @Observable final class EditAuditions {
    static let shared = EditAuditions()
    @ObservationIgnored private weak var player: AuditionPlayback?
    private var owner: ObjectIdentifier?

    func isActive(for editor: AnyObject) -> Bool {
        owner == ObjectIdentifier(editor) && player != nil
    }

    func start(_ audio: AudioClip, with player: AuditionPlayback, for editor: AnyObject, continuingAt time: Double? = nil,
               context: AuditionContext? = nil) throws {
        AnalysisWindows.stopAuditions()
        UndoHistoryWindows.stopAuditions()
        if self.player !== player { stop() }
        try player.start(audio, continuing: time != nil, loop: context?.loop ?? false, fallbackTime: time,
                         pause: context?.pause ?? 0)
        self.player = player
        owner = ObjectIdentifier(editor)
    }

    func stop() {
        player?.player.stop()
        player = nil
        owner = nil
    }

    // A late cleanup from one editor must only stop the audition it owns. Ownership can
    // change when another comparison starts.
    func stop(for editor: AnyObject) {
        if isActive(for: editor) { stop() }
    }

    func stop(using player: AuditionPlayback) {
        if self.player === player { stop() }
    }
}
