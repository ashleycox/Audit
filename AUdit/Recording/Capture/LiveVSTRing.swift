import AudioToolbox
import Synchronization

/// Interleaved stereo, single producer and single consumer. Ready frames become
/// visible after the release store. The opposite cursor protects storage reuse.
final class LiveVSTRing: @unchecked Sendable {
    let capacity: Int
    private let samples: UnsafeMutablePointer<Float>
    private let read = Atomic<Int>(0)
    private let written = Atomic<Int>(0)

    init(capacity: Int) {
        self.capacity = capacity
        samples = .allocate(capacity: capacity * 2)
    }
    deinit { samples.deallocate() }

    var available: Int {
        max(0, written.load(ordering: .acquiring) - read.load(ordering: .acquiring))
    }

    private func push(_ frames: Int, body: (Int, Int) -> Void) -> Int {
        let start = written.load(ordering: .relaxed)
        // The producer reads the consumer's published cursor before reusing frame slots. Cursor
        // arithmetic stays monotonic and modulo is used only to index the stereo buffer.
        let count = min(frames, capacity - (start - read.load(ordering: .acquiring)))
        for frame in 0..<count { body(frame, ((start + frame) % capacity) * 2) }
        written.store(start + count, ordering: .releasing)
        return count
    }

    /// Consumer only. A late monitor response no longer corresponds to
    /// the current output frame. Release it without copying stale samples.
    func discard(_ frames: Int) -> Int {
        let start = read.load(ordering: .relaxed)
        let count = min(max(0, frames), written.load(ordering: .acquiring) - start)
        read.store(start + count, ordering: .releasing)
        return count
    }

    private func pop(_ frames: Int, body: (Int, Int) -> Void) -> Int {
        let start = read.load(ordering: .relaxed)
        let count = min(frames, written.load(ordering: .acquiring) - start)
        for frame in 0..<count { body(frame, ((start + frame) % capacity) * 2) }
        read.store(start + count, ordering: .releasing)
        return count
    }

    func pushMono(_ input: UnsafePointer<Float>, frames: Int, stride: Int, first: Int, count: Int) -> Int {
        push(frames) { frame, slot in
            let start = frame * stride + first
            var value: Float = 0
            for index in start..<(start + count) { value += input[index] }
            samples[slot] = value / Float(count)
        }
    }

    func popMono(_ output: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        pop(frames) { frame, slot in output[frame] = samples[slot] }
    }

    func push(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, frames: Int) -> Int {
        push(frames) { frame, slot in samples[slot] = left[frame]; samples[slot + 1] = right[frame] }
    }

    func pop(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        pop(frames) { frame, slot in left[frame] = samples[slot]; right[frame] = samples[slot + 1] }
    }

    func push(_ packed: UnsafePointer<Float>, frames: Int) -> Int {
        push(frames) { frame, slot in samples[slot] = packed[frame * 2]; samples[slot + 1] = packed[frame * 2 + 1] }
    }

    func pop(_ packed: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        pop(frames) { frame, slot in packed[frame * 2] = samples[slot]; packed[frame * 2 + 1] = samples[slot + 1] }
    }
}
