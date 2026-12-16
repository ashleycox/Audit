import Foundation
import Synchronization

/// Secondary SPSC meter tap. The producer is Core Audio, the consumer is the
/// recording actor. A delayed UI can lose meter samples but never stalls the
/// recorder or changes its audio. Sample-peak mode needs no second buffer.
final class InputMeterTap: @unchecked Sendable {
    private let writeIndex = Atomic<Int>(0)
    private let readIndex = Atomic<Int>(0)
    private let gaps = Atomic<Bool>(false)
    private let capacity: Int
    private let channels: Int
    private let samples: UnsafeMutablePointer<Float>
    private let profile: MeterProfile
    private let rate: Double
    private var streams: [MeterStream]

    init(channels: Int, rate: Double, profile: MeterProfile) {
        self.profile = profile
        self.channels = channels
        self.rate = rate
        capacity = max(4096, Int(rate / 2))
        samples = .allocate(capacity: channels * capacity)
        streams = Array(repeating: MeterStream(), count: channels)
    }

    deinit { samples.deallocate() }

    func receive(_ input: UnsafePointer<Float>, frames: Int, stride: Int) {
        let written = writeIndex.load(ordering: .relaxed)
        let consumed = readIndex.load(ordering: .acquiring)
        let copied = min(frames, capacity - (written - consumed))
        for frame in 0..<copied {
            let offset = ((written + frame) % capacity) * channels
            for channel in 0..<channels { samples[offset + channel] = input[frame * stride + channel] }
        }
        writeIndex.store(written + copied, ordering: .releasing)
        if copied != frames { gaps.store(true, ordering: .releasing) }
    }

    /// Drain from the recording actor only. Do not bridge a discontinuity in
    /// the interpolation kernel or the averaging window after a delayed poll.
    func read() -> Float {
        let first = readIndex.load(ordering: .relaxed)
        let end = writeIndex.load(ordering: .acquiring)
        let dropped = gaps.exchange(false, ordering: .acquiring)
        guard first < end else { return 0 }
        var level: Float = 0
        var plane = [Float](repeating: 0, count: end - first)
        for channel in 0..<channels {
            for frame in first..<end {
                plane[frame - first] = samples[(frame % capacity) * channels + channel]
            }
            level = max(level, streams[channel].append(plane[...], at: first, rate: rate, profile: profile))
            if dropped { streams[channel] = MeterStream() }
        }
        readIndex.store(end, ordering: .releasing)
        return level
    }
}

/// Capture time includes pauses and trigger waits. Written time counts only
/// frames accepted by the writer, including any pre-trigger history.
struct RecordingReadings: Sendable {
    var profile = MeterProfile()
    var values: [UUID: Float] = [:]
    var overloads: Set<UUID> = []
    var elapsed: Double = 0
    var written: Double = 0
    var available: Int64?
    var remaining: Double?
    var interruption: String?
    var lines: [String] = []
    var headline: String?

    var loudest: Float { values.values.max() ?? 0 }

    static func remaining(bytes: Int64, reserve: Int64, channels: Int, rate: Double) -> Double? {
        guard channels > 0, rate.isFinite, rate > 0 else { return nil }
        return Double(max(0, bytes - max(0, reserve))) / (4 * Double(channels) * rate)
    }

    /// Keep lagging meters and actual full scale separate. In particular an
    /// RMS reading is not a substitute for an overload warning.
    mutating func measure(_ pipes: [MonitorPipe], peaks: [UUID: Float]) {
        overloads = []
        for pipe in pipes {
            let peak = peaks[pipe.track] ?? 0
            let value = pipe.meter?.read() ?? peak
            values[pipe.track] = value
            if peak >= 1 || (profile.style == .truePeak && value >= 1) { overloads.insert(pipe.track) }
        }
    }
}

struct RecordingMeters {
    static let speechName = "Recording input"
    private(set) var current = RecordingReadings()
    private(set) var held: [UUID: MeterHold] = [:]
    // A zero peak is measured silence. Preserve nil before the first
    // capture block and when the last channel's hold has been reset.
    var hold: Float? { held.values.lazy.compactMap(\.peak).max() }
    var clipped: Bool { held.values.contains(where: \.clipped) }

    mutating func update(_ readings: RecordingReadings, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        current = readings
        for (track, value) in current.values {
            held[track, default: MeterHold()].update(value, overloaded: current.overloads.contains(track),
                                                      at: time, profile: current.profile)
        }
    }

    mutating func reset() { held = [:] }
    mutating func reset(track: UUID) { held[track] = nil }

    @MainActor func announce(to speech: EditorSpeech) {
        speech.reportMeter(peak: current.overloads.isEmpty ? 0 : 1, name: Self.speechName, state: .recording,
                           reading: current.profile.label(current.loudest))
    }
}

protocol RecordingMeterCapture: Actor {
    func meterReadings() -> RecordingReadings?
}

extension RecordingMeterCapture {
    func meterReadings() -> RecordingReadings? { nil }
}
