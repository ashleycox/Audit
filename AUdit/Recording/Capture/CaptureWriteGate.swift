import AVFAudio
import CoreAudio
import Synchronization

/// The HAL input callback takes one atomic snapshot per buffer. Pausing skips
/// disk writes while the input device continues supplying contiguous timestamps.
final class CaptureWriteGate: Sendable {
    private let paused = Atomic(false)
    private let punchTime: Atomic<UInt64>
    private let ticksPerFrame: Double
    let frameLimit: Int64?

    init(maximumDuration: Double?, sampleRate: Double, waitsForCue: Bool = false) throws {
        guard sampleRate.isFinite, sampleRate >= 1 else { throw AudioEditError.invalidParameter }
        ticksPerFrame = AudioGetHostClockFrequency() / sampleRate
        // Zero means recording can start immediately. The maximum value blocks all input until the
        // control side publishes a real punch timestamp.
        punchTime = Atomic(waitsForCue ? UInt64.max : 0)
        if let seconds = maximumDuration {
            // A duration derived from a selection can land just above a
            // whole frame on multiplication (for example 7 / 48,000).
            // Ignore a single rounding step but round real fractions up.
            let requested = seconds * sampleRate
            guard seconds > 0, requested.isFinite,
                  let frames = Int64(exactly: max(1, requested.nextDown.rounded(.up))) else {
                throw AudioEditError.invalidParameter
            }
            frameLimit = frames
        } else { frameLimit = nil }
    }

    func open(at hostTime: UInt64) { punchTime.store(hostTime, ordering: .releasing) }

    /// Omit an entire early callback or only its prefix when the punch falls inside it.
    func prefixBeforePunch(_ frames: UInt32, hostTime: UInt64?) -> UInt32 {
        let punch = punchTime.load(ordering: .acquiring)
        guard punch != 0 else { return 0 }
        guard punch != UInt64.max, let hostTime else { return frames }
        guard hostTime < punch else { return 0 }
        // Host ticks are integral. At 44.1 kHz, rounding a frame timestamp
        // to its nearest tick can put it just past the theoretical boundary.
        // Compare in the same clock as hostTime(atOffset:from:) so an exact
        // punch keeps that sample and a later punch starts at the next one.
        let ticks = Double(punch - hostTime)
        let candidate = min(Double(frames), (ticks / ticksPerFrame).rounded(.down))
        guard candidate < Double(frames) else { return frames }
        return UInt32(candidate) + ((candidate * ticksPerFrame).rounded() < ticks ? 1 : 0)
    }

    func hostTime(atOffset frames: UInt32, from hostTime: UInt64) -> UInt64 {
        hostTime &+ UInt64((Double(frames) * ticksPerFrame).rounded())
    }

    var isPaused: Bool { paused.load(ordering: .acquiring) }
    func setPaused(_ value: Bool) { paused.store(value, ordering: .releasing) }

    /// The input clock passes the pause state it observed for this block.
    func accepted(_ requested: UInt32, written: Int64, paused: Bool? = nil) -> UInt32 {
        if paused ?? isPaused { return 0 }
        guard let frameLimit else { return requested }
        return UInt32(min(Int64(requested), max(0, frameLimit - written)))
    }
}
