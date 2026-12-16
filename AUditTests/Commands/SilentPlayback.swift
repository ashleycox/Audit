import Foundation
@testable import AUdit

/// Advance this player by assigning elapsedFrames. Both test hosts can
/// exercise transport commands without opening the Mac’s audio output.
@MainActor
final class SilentPlayback: WaveformPlayback {
    var didStart: (() -> Void)?
    var didStop: (() -> Void)?
    var elapsedFrames = 0
    var eventFrame: Int?
    private(set) var sampledHostTime: UInt64?
    var interrupted = false
    var isRunning = false
    private(set) var start = 0
    private(set) var finish = 0
    private(set) var rate = 1.0
    private(set) var channels: IndexSet?
    private(set) var clip = AudioClip.empty
    private(set) var sequence: PlaybackSequence?

    var currentFrame: Int {
        sequence?.segment(at: elapsedFrames).lowerBound ?? (rate > 0 ? min(finish, start + elapsedFrames) : max(finish, start - elapsedFrames))
    }

    func frame(atHostTime time: UInt64) -> Int {
        sampledHostTime = time
        return eventFrame ?? currentFrame
    }

    func start(_ clip: AudioClip, at frame: Int, rate: Double, until boundary: Int, selectedChannels: IndexSet?, sequence: PlaybackSequence?) throws {
        self.clip = clip
        self.rate = rate
        self.sequence = sequence
        channels = selectedChannels
        elapsedFrames = 0
        start = frame
        finish = boundary
        isRunning = true
        didStart?()
    }

    func stop() {
        isRunning = false
        didStop?()
    }
}
