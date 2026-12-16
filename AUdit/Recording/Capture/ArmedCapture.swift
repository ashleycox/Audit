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

    // Keep the bounds shared by the inline hints, saved suggestions and
    // capture setup. A partially typed number arrives here as NaN.
    var thresholdProblem: String? {
        (-96...0).contains(thresholdDB) ? nil : "Enter a threshold from −96 to 0 dBFS."
    }

    var historyProblem: String? {
        (0...10).contains(historySeconds) ? nil : "Keep between 0 and 10 seconds of preceding audio."
    }

    var durationProblem: String? {
        guard let duration else { return nil }
        return (0.01...604800).contains(duration) ? nil : "Enter a limit from 0.01 to 604800 seconds."
    }

    func validate() throws {
        if let problem = thresholdProblem ?? historyProblem ?? durationProblem {
            throw TimelineFailure.invalid(problem)
        }
        if start?.timeIntervalSinceReferenceDate.isFinite == false {
            throw TimelineFailure.invalid("Choose a valid start date and time.")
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
    // The writer may still be processing pre-pause audio when input resumes.
    // Carry a marker alongside the first resumed frame so warning detectors
    // reset in sample order, never concurrently with a writer measurement.
    private let resumes: UnsafeMutablePointer<UInt8>?
    private let signals: [RecordingSignalWarnings]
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
    private var resumePending = false
    private var origin: Int?
    // Read on the file queue and only after joining it during close.
    private(set) var written = 0
    private let consume: (UnsafePointer<Float>, Int, Int) -> OSStatus

    init(plan: CapturePlan, rate: Double, channels: Int, route: Range<Int>, limit: Int64?,
         signals: [RecordingSignalWarnings] = [],
         consume: @escaping (UnsafePointer<Float>, Int, Int) -> OSStatus) throws {
        try plan.validate()
        guard (1...768_000).contains(rate), (1...256).contains(channels),
              !route.isEmpty, route.lowerBound >= 0, route.upperBound <= channels, (limit ?? 1) > 0 else {
            throw AudioEditError.invalidParameter
        }
        self.channels = channels
        self.route = route
        self.consume = consume
        self.signals = signals
        self.limit = Int(limit ?? Int64.max)
        immediate = plan.trigger == .immediate
        history = immediate ? 0 : min(Int((plan.historySeconds * rate).rounded()), self.limit - 1)
        if immediate { origin = 0 }
        threshold = plan.trigger == .level ? pow(10, Float(plan.thresholdDB) / 20) : nil
        // Reserve a second of writer headroom in addition to the rolling
        // history. Reject very large aggregate devices before allocating.
        capacity = history + max(4096, Int(rate.rounded(.up)))
        let count = capacity * channels
        let bytesPerFrame = channels * MemoryLayout<Float>.stride + (signals.isEmpty ? 0 : 1)
        guard capacity <= 256 * 1024 * 1024 / bytesPerFrame else {
            throw TimelineFailure.invalid("This input needs more than 256 MB of recording buffer. Use a shorter buffer or fewer hardware channels.")
        }
        storage = .allocate(capacity: count)
        storage.initialize(repeating: 0, count: count)
        resumes = signals.isEmpty ? nil : .allocate(capacity: capacity)
        resumes?.initialize(repeating: 0, count: capacity)
    }

    deinit {
        timer?.cancel()
        storage.deinitialize(count: capacity * channels)
        storage.deallocate()
        resumes?.deinitialize(count: capacity)
        resumes?.deallocate()
    }

    var status: OSStatus { failure.load(ordering: .acquiring) }
    var frameCount: Int64 { accepted.load(ordering: .acquiring) }
    var received: Int64 { inputFrames.load(ordering: .acquiring) }
    func trigger() { manual.store(true, ordering: .releasing) }

    /// The callback does at most one scan and one copy of its own block.
    /// Crossing the threshold never makes it copy the entire pre-trigger tail.
    func receive(_ samples: UnsafePointer<Float>, frames: Int, paused: Bool) -> OSStatus {
        inputFrames.wrappingAdd(Int64(frames), ordering: .releasing)
        guard frames > 0, status == noErr else { return status }
        if paused { resumePending = true; return noErr }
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
        if let resumes {
            // Clear old markers as the producer reuses ring slots. Publish
            // them with the samples via the same release store below.
            (resumes + index).update(repeating: 0, count: prefix)
            if prefix < count { resumes.update(repeating: 0, count: count - prefix) }
            if resumePending { resumes[index] = 1; resumePending = false }
        }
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
            var count = min(4096, end - start, capacity - offset)
            if let resumes {
                // One drain can span several pause/resume operations. Split
                // at each boundary without inserting silence in the file.
                if resumes[offset] != 0 { for signal in signals { signal.resetRun() } }
                if count > 1, let next = memchr(resumes + offset + 1, 1, count - 1) {
                    count = UnsafeMutableRawPointer(resumes + offset).distance(to: next)
                }
            }
            let samples = UnsafePointer(storage.advanced(by: offset * channels))
            let result = consume(samples, count, written)
            guard result == noErr else {
                failure.store(result, ordering: .releasing)
                return
            }
            for signal in signals { signal.measure(samples, frames: count, stride: channels, at: written) }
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
