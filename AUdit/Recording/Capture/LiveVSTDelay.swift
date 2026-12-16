/// Render-thread state for the asynchronous VST3 monitor. The delay is a
/// number of *samples*, independent of where a render callback happens to
/// start. A scoped insert's dry channel uses exactly this same duration.
struct LiveVSTDelay {
    let frames: Int
    private var initialSilence: Int
    private var late = 0

    init(renderFrames: Int, packetFrames: Int) throws {
        guard (1...65_536).contains(renderFrames), (32...512).contains(packetFrames) else {
            throw AudioEditError.invalidFormat
        }
        // Keep one callback plus a worker packet available. The worker
        // only processes whole packets, even for a 480-frame hardware
        // buffer or a rate converter that varies its pull size.
        let packets = (renderFrames + packetFrames - 1) / packetFrames + 1
        frames = max(512, packets * packetFrames)
        initialSilence = frames
    }

    /// Return the number of missing wet samples. Initial silence is expected.
    /// After a late reply, discard exactly the samples whose deadline passed
    /// so subsequent audio remains aligned with the unaffected channel.
    mutating func render(_ ring: LiveVSTRing, left: UnsafeMutablePointer<Float>,
                         right: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let prefix = min(count, initialSilence)
        if prefix > 0 {
            left.update(repeating: 0, count: prefix)
            right.update(repeating: 0, count: prefix)
            initialSilence -= prefix
        }
        guard prefix < count else { return 0 }
        if late > 0 { late -= ring.discard(late) }
        let requested = count - prefix
        let received = late > 0 ? 0 : ring.pop(left + prefix, right + prefix, frames: requested)
        let missing = requested - received
        if missing > 0 {
            (left + prefix + received).update(repeating: 0, count: missing)
            (right + prefix + received).update(repeating: 0, count: missing)
            late += missing
        }
        return missing
    }
}
