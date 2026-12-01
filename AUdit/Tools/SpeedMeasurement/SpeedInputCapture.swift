import AVFoundation
import CoreAudio
import Foundation
import Synchronization

struct SpeedCapturedSamples: Sendable {
    let samples: [Float]
    let sampleRate: Double
}

struct SpeedCaptureProgress: Sendable {
    let elapsed: Double
    let sampleRate: Double
    let preview: SpeedCapturedSamples?
}

/// Each run owns its HAL input and holds it until collection ends or is cancelled.
actor SpeedInputCapture {
    static let durationRange = Double(SpeedMeasurement.captureDurationRange.lowerBound)...Double(SpeedMeasurement.captureDurationRange.upperBound)
    static let channelCounts = 1...256
    private static let maximumFrames = 24_000_000
    private var running = false

    func run(route: RecordingRoute, channelOffset: Int, duration: Double?,
             onProgress: @Sendable (SpeedCaptureProgress) async -> Void) async throws -> SpeedCapturedSamples? {
        try Task.checkCancellation()
        guard !running else { throw TimelineFailure.invalid("A speed measurement is already using the input.") }
        // The selected channel is relative to the route. Validate it before resolving the absolute
        // input index.
        guard channelOffset >= 0, channelOffset < route.channels, route.firstChannel >= 0 else {
            throw TimelineFailure.invalid("Choose an available input channel for the measurement.")
        }
        if let duration, !Self.durationRange.contains(duration) {
            throw TimelineFailure.invalid("Choose a capture duration from 1 to 120 seconds.")
        }
        running = true
        defer { running = false }

        if case .device = route.source {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            try Task.checkCancellation()
            guard allowed else {
                throw TimelineFailure.invalid("Allow microphone access for AUdit in System Settings to measure a hardware input.")
            }
        }

        // A single route keeps the source's native clock, including for an audio tap.
        let input = try CaptureAggregate(routes: [route], preferredRate: 48_000)
        defer { input.close() }
        let rate = try CaptureHardware.rate(input.device)
        let channels = try CaptureHardware.channelCount(input.device)
        guard SpeedMeasurement.sampleRateRange.contains(rate) else { throw SpeedMeasurement.Failure.invalidSampleRate }
        guard Self.channelCounts.contains(channels), let base = input.offsets[route.source],
              base >= 0, route.channels <= channels - base, route.firstChannel <= channels - base - route.channels else {
            throw TimelineFailure.invalid("The selected input format is unavailable.")
        }
        let target = duration.map { Int(($0 * rate).rounded(.up)) }
        if let target, target > Self.maximumFrames {
            let available = Int(Double(Self.maximumFrames) / rate)
            throw TimelineFailure.invalid("At this input sample rate, choose a capture duration of \(available) seconds or less.")
        }

        let buffer = SpeedSampleRing(capacity: max(65_536, Int((rate * 3).rounded(.up))),
                                     channel: base + route.firstChannel + channelOffset)
        try Task.checkCancellation()
        let recorder = try HardwareRecorder(device: input.device, channels: channels, output: nil, pipes: [], maximumDuration: duration,
                                            sampleSink: buffer.receive)
        defer { recorder.close() }
        guard recorder.sampleRate == rate else {
            throw TimelineFailure.invalid("The input sample rate changed while opening the device. Start the measurement again.")
        }

        return try await collect(buffer, recorder: recorder, input: input, target: target, onProgress: onProgress)
    }

    private func collect(_ buffer: SpeedSampleRing, recorder: HardwareRecorder, input: CaptureAggregate,
                         target: Int?, onProgress: @Sendable (SpeedCaptureProgress) async -> Void) async throws -> SpeedCapturedSamples {
        let rate = recorder.sampleRate
        let previewFrames = max(1, Int((rate / 2).rounded(.up)))
        var samples = [Float]()
        if let target { samples.reserveCapacity(target) }
        var pendingPreview = [Float]()
        pendingPreview.reserveCapacity(previewFrames)
        var received = 0
        var lastInput = ContinuousClock.now
        var checkInputAt = lastInput

        while true {
            try Task.checkCancellation()
            let now = ContinuousClock.now
            let status = recorder.status
            if now >= checkInputAt || status != noErr {
                try Self.checkInput(input, rate: rate)
                checkInputAt = now + .milliseconds(500)
            }
            try Self.checkCaptureStatus(status)

            let chunk = try buffer.drain()
            if !chunk.isEmpty {
                lastInput = now
                received += chunk.count
                if target != nil { samples.append(contentsOf: chunk) }
                pendingPreview.append(contentsOf: chunk)
                let isComplete = target == received
                let preview: SpeedCapturedSamples?
                if pendingPreview.count >= previewFrames {
                    preview = .init(samples: Array(pendingPreview.suffix(previewFrames)), sampleRate: rate)
                    pendingPreview.removeAll(keepingCapacity: true)
                } else { preview = nil }

                if isComplete {
                    let status = recorder.close()
                    try Self.checkInput(input, rate: rate)
                    try Self.checkCaptureStatus(status)
                }
                await onProgress(.init(elapsed: Double(received) / rate, sampleRate: rate, preview: preview))
                try Task.checkCancellation()
                if isComplete { return .init(samples: samples, sampleRate: rate) }
            } else if now - lastInput >= .seconds(3) {
                throw TimelineFailure.invalid("The selected input stopped returning audio. Check the source and start again.")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func checkCaptureStatus(_ status: OSStatus) throws {
        guard status == noErr else {
            throw TimelineFailure.invalid("The audio input was interrupted (Core Audio \(status)). Check the input and start again.")
        }
    }

    private static func checkInput(_ input: CaptureAggregate, rate: Double) throws {
        guard input.isAvailable(), (try? CaptureHardware.uint32(input.device, kAudioDevicePropertyDeviceIsAlive)) == 1,
              (try? CaptureHardware.rate(input.device)) == rate else {
            throw TimelineFailure.invalid("The input disconnected, stopped, or changed sample rate during the measurement.")
        }
    }
}

/// The HAL callback publishes written frames after copying them. The capture
/// actor returns them to the producer only after it has copied them out.
final class SpeedSampleRing {
    private let capacity: Int
    private let channel: Int
    private let storage: UnsafeMutablePointer<Float>
    private let written = Atomic(0)
    private let consumed = Atomic(0)
    private let lostSamples = Atomic(false)

    init(capacity: Int, channel: Int) {
        self.capacity = capacity
        self.channel = channel
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    func receive(_ interleaved: UnsafePointer<Float>, _ frames: Int, _ stride: Int) {
        guard !lostSamples.load(ordering: .relaxed) else { return }
        let head = written.load(ordering: .relaxed)
        let tail = consumed.load(ordering: .acquiring)
        guard channel >= 0, channel < stride, frames >= 0, frames <= capacity - (head - tail) else {
            lostSamples.store(true, ordering: .releasing)
            return
        }
        let source = interleaved.advanced(by: channel)
        let start = head % capacity
        let leading = min(frames, capacity - start)
        for index in 0..<leading { storage[start + index] = source[index * stride] }
        for index in leading..<frames { storage[index - leading] = source[index * stride] }
        written.store(head + frames, ordering: .releasing)
    }

    func drain() throws -> [Float] {
        guard !lostSamples.load(ordering: .acquiring) else {
            throw TimelineFailure.invalid("The input returned audio faster than the measurement could read it. Start the measurement again.")
        }
        let tail = consumed.load(ordering: .relaxed)
        let head = written.load(ordering: .acquiring)
        let count = head - tail
        guard count > 0 else { return [] }
        let start = tail % capacity
        let leading = min(count, capacity - start)
        var result = [Float]()
        result.reserveCapacity(count)
        result.append(contentsOf: UnsafeBufferPointer(start: storage.advanced(by: start), count: leading))
        if leading < count {
            result.append(contentsOf: UnsafeBufferPointer(start: storage, count: count - leading))
        }
        consumed.store(head, ordering: .releasing)
        return result
    }
}
