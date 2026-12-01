import Foundation

/// The insert's two wrapper nodes belong to the same serial pull chain. The
/// downstream wrapper first pulls the wet output (which pulls and stores the
/// dry input), then reunites the untouched side at the effect's reported latency.
final class MonitorChannelRoute: @unchecked Sendable {
    let side: Int
    private let capacity: Int
    private let dry: UnsafeMutablePointer<Float>
    private var read: Int
    private var write = 0

    init(side: Int, latency: Double, rate: Double, maxFrames: Int) throws {
        guard let delay = Int(exactly: (latency * rate).rounded()), delay >= 0, delay <= Int(rate * 60),
              maxFrames > 0, maxFrames <= 1_048_576 else {
            throw PluginError.failed("The plug-in reported an unsupported monitoring latency or block size.")
        }
        self.side = side
        capacity = delay + max(65536, maxFrames) + 1
        dry = .allocate(capacity: capacity)
        dry.initialize(repeating: 0, count: capacity)
        // Precede the first saved dry sample with enough zero frames to match the insert's latency.
        // This brings the unaffected channel back in time with the wet channel.
        read = (capacity - delay) % capacity
    }

    deinit { dry.deallocate() }

    func isolate(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) {
        let target = side == 0 ? left : right
        let other = side == 0 ? right : left
        for frame in 0..<frames {
            dry[write] = other[frame]
            other[frame] = target[frame]
            write += 1
            if write == capacity { write = 0 }
        }
    }

    func reunite(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) {
        let other = side == 0 ? right : left
        for frame in 0..<frames {
            other[frame] = dry[read]
            read += 1
            if read == capacity { read = 0 }
        }
    }
}
