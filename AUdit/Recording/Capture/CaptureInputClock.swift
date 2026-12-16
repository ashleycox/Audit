import CoreAudio

/// Used only by the serial HAL callback. The device sample clock detects
/// missing or repeated audio, while the host clock locates a scheduled punch.
/// They have different epochs and neither is derived from elapsed wall time.
struct CaptureInputClock {
    private var punched = false
    private var expectedSampleTime: Double?

    struct Block {
        let prefix: UInt32
        let accepted: UInt32
        let paused: Bool
    }

    /// A nil result ends capture before a discontinuity can shorten or extend
    /// a take. An intentional pause establishes a fresh sample-time origin.
    /// Once the punch is reached we no longer need a host time on every
    /// callback. Some devices supply only the sample clock between anchors.
    mutating func next(_ timestamp: AudioTimeStamp, frames: UInt32, written: Int64,
                       gate: CaptureWriteGate) -> Block? {
        let host = timestamp.mFlags.contains(.hostTimeValid) ? timestamp.mHostTime : nil
        let prefix = punched ? 0 : gate.prefixBeforePunch(frames, hostTime: host)
        let paused = gate.isPaused
        let count = gate.accepted(frames - prefix, written: written, paused: paused)
        if count > 0 {
            punched = true
            if timestamp.mFlags.contains(.sampleTimeValid) {
                let start = timestamp.mSampleTime
                guard start.isFinite, abs(start - (expectedSampleTime ?? start)) <= 0.5 else { return nil }
                expectedSampleTime = start + Double(frames)
            } else if let expectedSampleTime {
                // Bridge a missing timestamp without forgetting the number of
                // samples delivered since the previous valid timestamp.
                self.expectedSampleTime = expectedSampleTime + Double(frames)
            }
        } else {
            expectedSampleTime = nil
        }
        return Block(prefix: prefix, accepted: count, paused: paused)
    }
}
