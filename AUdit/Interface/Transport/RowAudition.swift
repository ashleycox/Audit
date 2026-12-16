import Foundation
import Observation

/// Browsing a match, marker or saved range never assigns a new playhead
/// or selection. A separate player also keeps comparison and loop state
/// out of the document's ordinary transport.
@MainActor @Observable final class RowAudition {
    private let player: any WaveformPlayback
    private var completion: Task<Void, Never>?
    private(set) var playing = false
    private(set) var message: String?

    init(defaults: UserDefaults, player: (any WaveformPlayback)? = nil) {
        self.player = player ?? AudioTransport(defaults: defaults)
    }

    func play(_ clip: AudioClip, range: Range<Int>, channels: IndexSet? = nil, sequence: PlaybackSequence? = nil) {
        stop()
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= clip.frameCount else { return }
        do {
            try player.start(clip, at: range.lowerBound, rate: 1, until: range.upperBound,
                             selectedChannels: channels, sequence: sequence)
            playing = true
            completion = Task { [weak self, player] in
                while player.isRunning {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                let interrupted = player.interrupted
                self?.stop()
                if interrupted { self?.message = "Playback was interrupted." }
            }
        } catch {
            player.stop()
            message = error.localizedDescription
        }
    }

    func stop() {
        completion?.cancel()
        completion = nil
        if playing { player.stop() }
        playing = false
        message = nil
    }
}
