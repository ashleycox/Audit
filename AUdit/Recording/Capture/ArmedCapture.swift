import AudioToolbox
import Foundation
import Synchronization

/// One-shot controls live in the window. A later Dock or menu recording should
/// never silently reuse a scheduled start, duration limit or input threshold.
struct CapturePlan: Sendable, Equatable {
    enum Trigger: String, Codable, CaseIterable, Sendable {
        case immediate = "Immediately", manual = "When I start writing", level = "At input level"
    }

    var trigger = Trigger.immediate
    var thresholdDB = -36.0
    var historySeconds = 2.0
    var start: Date?
    var duration: Double?

    func validate() throws {
        guard (-96...0).contains(thresholdDB), (0...10).contains(historySeconds),
              start?.timeIntervalSinceReferenceDate.isFinite != false,
              duration.map({ (0.01...604800).contains($0) }) != false else {
            throw TimelineFailure.invalid("Use a level from −96 to 0 dBFS, a buffer from 0 to 10 seconds and a duration from 0.01 to 604800 seconds.")
        }
    }
}

/// Single producer (HAL) and single consumer (the file queue). Before the
/// trigger only the producer owns the memory. It publishes the oldest retained
/// frame once, then publishes each new batch after its samples have been
/// copied. The producer cannot recycle frames until the consumer returns them.
/// After HAL stops, close() joins the queue before disposing the file or PCM.
final class ArmedCapture: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Float>
    private let channels: Int
    private let route: Range<Int>
    private let capacity: Int
    private let history: Int
    private let threshold: Float?
    private let limit: Int
    private let manual = Atomic(false)
    private let returned = Atomic(0)
    private let published = Atomic(0)
    private let failure = Atomic<OSStatus>(noErr)
    private let inputFrames = Atomic<Int64>(0)
    private let accepted = Atomic<Int64>(0)
    private let persisted = Atomic<Int64>(0)
    var storedFrames: Int64 { persisted.load(ordering: .acquiring) }
    let immediate: Bool
    private let queue = DispatchQueue(label: "AUdit.ArmedCapture", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    // Written solely by the producer.
    private var cursor = 0
    private var origin: Int?
    // Read on the file queue and only after joining it during close.
    private(set) var written = 0
    private let consume: (UnsafePointer<Float>, Int, Int) -> OSStatus

    init(plan: CapturePlan, rate: Double, channels: Int, route: Range<Int>, limit: Int64?,
         consume: @escaping (UnsafePointer<Float>, Int, Int) -> OSStatus) throws {
        try plan.validate()
        guard (1...768_000).contains(rate), (1...256).contains(channels),
              !route.isEmpty, route.lowerBound >= 0, route.upperBound <= channels, (limit ?? 1) > 0 else {
            throw AudioEditError.invalidParameter
        }
        self.channels = channels
        self.route = route
        self.consume = consume
        self.limit = Int(limit ?? Int64.max)
        immediate = plan.trigger == .immediate
        history = immediate ? 0 : min(Int((plan.historySeconds * rate).rounded()), self.limit - 1)
        if immediate { origin = 0 }
        threshold = plan.trigger == .level ? pow(10, Float(plan.thresholdDB) / 20) : nil
        // Reserve a second of writer headroom in addition to the rolling
        // history. Reject very large aggregate devices before allocating.
        capacity = history + max(4096, Int(rate.rounded(.up)))
        let count = capacity * channels
        guard count <= 64 * 1024 * 1024 else {
            throw TimelineFailure.invalid("This input needs more than 256 MB of recording buffer. Use a shorter buffer or fewer hardware channels.")
        }
        storage = .allocate(capacity: count)
        storage.initialize(repeating: 0, count: count)
    }

    deinit {
        timer?.cancel()
        storage.deinitialize(count: capacity * channels)
        storage.deallocate()
    }

    var status: OSStatus { failure.load(ordering: .acquiring) }
    var frameCount: Int64 { accepted.load(ordering: .acquiring) }
    var received: Int64 { inputFrames.load(ordering: .acquiring) }
    func trigger() { manual.store(true, ordering: .releasing) }

    /// The callback does at most one scan and one copy of its own block.
    /// Crossing the threshold never makes it copy the entire pre-trigger tail.
    func receive(_ samples: UnsafePointer<Float>, frames: Int, paused: Bool) -> OSStatus {
        inputFrames.wrappingAdd(Int64(frames), ordering: .releasing)
        guard !paused, frames > 0, status == noErr else { return status }
        guard frames <= capacity, cursor <= Int.max - frames else { return overflow() }
        var count = frames
        if origin == nil {
            var hit = manual.load(ordering: .acquiring) ? 0 : frames
            if hit == frames, let threshold {
                scan: for frame in 0..<frames {
                    for channel in route where abs(samples[frame * channels + channel]) >= threshold {
                        hit = frame
                        break scan
                    }
                }
            }
            if hit < frames {
                let first = max(0, cursor + hit - history)
                origin = first
                returned.store(first, ordering: .releasing)
            }
        }
        if let origin {
            if cursor + count - origin > limit { count = limit - (cursor - origin) }
            guard count > 0 else { return noErr }
            guard cursor + count - returned.load(ordering: .acquiring) <= capacity else { return overflow() }
        }
        let index = cursor % capacity
        let prefix = min(count, capacity - index)
        storage.advanced(by: index * channels).update(from: samples, count: prefix * channels)
        if prefix < count { storage.update(from: samples.advanced(by: prefix * channels), count: (count - prefix) * channels) }
        cursor += count
        if let origin {
            published.store(cursor, ordering: .releasing)
            accepted.store(Int64(cursor - origin), ordering: .releasing)
        }
        return noErr
    }

    private func overflow() -> OSStatus {
        // Leave previously published audio intact for the final drain.
        return kAudioUnitErr_TooManyFramesToProcess
    }

    func startWriter() {
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in self?.drain() }
        timer = source
        source.resume()
    }

    /// Take a stable upper bound so a slow volume cannot keep one invocation
    /// running forever. On failure retain the last successfully written count.
    private func drain() {
        guard status == noErr else { return }
        let end = published.load(ordering: .acquiring)
        var start = returned.load(ordering: .acquiring)
        while start < end {
            let offset = start % capacity
            let count = min(4096, end - start, capacity - offset)
            let result = consume(UnsafePointer(storage.advanced(by: offset * channels)), count, written)
            guard result == noErr else {
                failure.store(result, ordering: .releasing)
                return
            }
            written += count
            persisted.store(Int64(written), ordering: .releasing)
            start += count
            returned.store(start, ordering: .releasing)
        }
    }

    func finish() {
        timer?.cancel()
        timer = nil
        queue.sync { drain() }
    }
}
