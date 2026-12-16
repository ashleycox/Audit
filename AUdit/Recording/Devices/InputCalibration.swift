import Accelerate
import AVFoundation
import CoreAudio

/// A measurement is valid only for the clock, channel and output path used
/// during the test. A change of Mac or buffer must never reuse stale frames.
struct InputCalibration: Codable, Sendable, Equatable {
    static let key = "recordingCalibration.v1"
    static let offsetKey = "projectRecordingOffset"

    struct Path: Codable, Equatable, Sendable {
        let uid: String
        let first: Int
        let rate: Int
        let inputBuffer: Int
        let outputUID: String
        let outputPair: Int
        let outputBuffer: Int
        let outputRate: Int
    }

    struct Result: Equatable, Sendable {
        var frames: Int
        var project: Int
        var note: String
        var total: Int { frames + project }
    }

    let path: Path
    let frames: Int
    let date: Date
    let measured: Bool

    static func entries(_ defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: key), let records = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return records.filter { (-768_000...768_000).contains($0.frames) }
    }

    static func projectOffset(_ defaults: UserDefaults) -> Int {
        min(768_000, max(-768_000, defaults.integer(forKey: offsetKey)))
    }

    static func correction(for route: RecordingRoute, rate: Double, path: Path?, defaults: UserDefaults,
                           inProject: Bool) -> Result {
        let project = inProject ? projectOffset(defaults) : 0
        guard case .device(let uid) = route.source else {
            return Result(frames: 0, project: project, note: "No hardware offset")
        }
        let records = entries(defaults).filter { $0.path.uid == uid }
        if let path, let entry = records.first(where: { $0.path == path }), Double(path.rate) == rate {
            let kind = entry.measured ? "Measured" : "Entered"
            return Result(frames: entry.frames, project: project, note: kind + " " + entry.date.formatted(date: .abbreviated, time: .shortened))
        }
        let legacy = defaults.dictionary(forKey: "recordingOffsets") as? [String: Int] ?? [:]
        if records.isEmpty, let hz = Int(exactly: rate), let frames = legacy["\(uid)/\(hz)"] {
            return Result(frames: min(768_000, max(-768_000, frames)), project: project,
                          note: "Earlier correction · Check the route and buffer")
        }
        return Result(frames: 0, project: project, note: records.isEmpty ? "No calibration on this Mac" : "Different rate, channels or buffer · Calibration ignored")
    }

    func save(to defaults: UserDefaults) throws {
        var records = Self.entries(defaults).filter { $0.path != path }
        records.append(self)
        defaults.set(try JSONEncoder().encode(records), forKey: Self.key)
    }

    static func path(_ route: RecordingRoute, rate: Double, defaults: UserDefaults,
                     inputs: [InputChoice], outputs: [OutputDevice], system: AudioDeviceID) -> Path? {
        guard case .device(let uid) = route.source, let input = inputs.first(where: { $0.id == route.source }),
              let buffer = input.buffer, let deviceRate = input.rate, rate == deviceRate, let hz = Int(exactly: rate) else { return nil }
        let requested = OutputRouting.Request(monitoring: true, defaults: defaults)
        guard !requested.unresolved, let output = try? OutputRouting.choose(requested.uid, from: outputs, system: system, fallback: false),
              let outputRate = Int(exactly: output.rate),
              requested.pair == 0 || requested.pair < output.channels else { return nil }
        return Path(uid: uid, first: route.firstChannel, rate: hz, inputBuffer: Int(buffer), outputUID: output.id,
                    outputPair: requested.pair, outputBuffer: Int(requested.buffer == 0 ? output.buffer : requested.buffer), outputRate: outputRate)
    }

    /// Query HAL on the capture actor after clock negotiation and outside all
    /// audio callbacks. Do not accept a stale inventory from a settings view.
    static func path(_ route: RecordingRoute, rate: Double, defaults: UserDefaults) throws -> Path? {
        try path(route, rate: rate, defaults: defaults, inputs: CaptureHardware.hardwareInputs(), outputs: OutputRouting.devices(),
                 system: CaptureHardware.uint32(CaptureHardware.system, kAudioHardwarePropertyDefaultOutputDevice))
    }
}

actor LoopbackCalibration {
    /// A low-level deterministic bipolar burst has a narrow correlation peak
    /// and works through polarity inversion. Check the result twice.
    static func burst() -> [Float] {
        var seed: UInt32 = 0x5185
        return (0..<511).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return seed & 0x80000000 == 0 ? -0.08 : 0.08
        }
    }

    static func starts(_ rate: Int) -> [Int] { [rate / 2, rate * 5 / 4] }

    static func offset(_ samples: [Float], rate: Int, origin: Int) throws -> Int {
        guard (8_000...768_000).contains(rate), (-rate...rate).contains(origin),
              samples.allSatisfy(\.isFinite) else { throw AudioEditError.invalidFormat }
        let pulse = burst()
        let energy = vDSP.sumOfSquares(pulse)
        var readings: [Int] = []
        for target in starts(rate) {
            let expected = target - origin
            let lower = max(0, expected - rate / 4)
            let upper = min(samples.count - pulse.count, expected + rate / 4)
            guard lower < upper else { throw AudioEditError.invalidRange }
            var scores = [Float](repeating: 0, count: upper - lower + 1)
            let count = scores.count
            samples.withUnsafeBufferPointer { values in
                vDSP_conv(values.baseAddress! + lower, 1, pulse, 1, &scores, 1, vDSP_Length(count), vDSP_Length(pulse.count))
            }
            let peak = vDSP.indexOfMaximumMagnitude(scores)
            let frame = lower + Int(peak.0)
            let power = vDSP.sumOfSquares(samples[frame..<(frame + pulse.count)])
            guard power > 0.00001, abs(peak.1) > 0.55 * sqrt(energy * power) else {
                throw TimelineFailure.invalid("No clear loopback signal. Check the cable, channels and input level.")
            }
            readings.append(frame - expected)
        }
        guard abs(readings[0] - readings[1]) <= 2 else {
            throw TimelineFailure.invalid("The two returns differ by more than two frames. Check the device clocks and repeat the test.")
        }
        return Int((Double(readings[0] + readings[1]) / 2).rounded())
    }

    /// Use the normal monitoring graph and capture clock so the result is
    /// the residual alignment error after playback latency compensation.
    /// No live input is returned to the output and no test take is saved.
    func run(_ path: InputCalibration.Path) async throws -> Int {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw TimelineFailure.invalid("Allow microphone access in System Settings to run the loopback test.")
        }
        try Task.checkCancellation()
        let route = RecordingRoute(source: .device(path.uid), firstChannel: path.first, channels: 1)
        let rate = Double(path.rate)
        guard try InputCalibration.path(route, rate: rate, defaults: .standard) == path else {
            throw TimelineFailure.invalid("The route changed. Refresh the devices and select the current rate.")
        }
        let aggregate = try CaptureAggregate(routes: [route], preferredRate: rate)
        defer { aggregate.close() }
        let channels = try CaptureHardware.channelCount(aggregate.device)
        guard let base = aggregate.offsets[route.source], path.first >= 0, path.first < channels - base,
              try CaptureHardware.rate(aggregate.device) == rate else { throw AudioEditError.invalidFormat }
        var reference = [Float](repeating: 0, count: path.rate * 3)
        let burst = Self.burst()
        for start in Self.starts(path.rate) { reference.replaceSubrange(start..<(start + burst.count), with: burst) }
        let clip = try AudioClip(samples: [reference, Array(repeating: 0, count: reference.count)], sampleRate: rate)
        let monitor = InputMonitor()
        defer { monitor.stop() }
        try await monitor.prepare([], pipes: [], rate: rate, mix: MonitorMix(sampleRate: rate, backing: clip))
        let buffer = SpeedSampleRing(capacity: path.rate * 3, channel: base + path.first)
        let recorder = try HardwareRecorder(device: aggregate.device, channels: channels, output: nil, pipes: [],
                                            maximumDuration: 2, sampleSink: buffer.receive)
        defer { recorder.close() }
        try monitor.start()
        let deadline = ContinuousClock.now + .seconds(4)
        while recorder.frameCount < 2 * path.rate {
            guard .now < deadline, recorder.status == noErr, !monitor.outputStopped else {
                throw TimelineFailure.invalid("The loopback test lost the input or output clock.")
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let origin = monitor.position(atHostTime: recorder.firstHostTime),
              try InputCalibration.path(route, rate: rate, defaults: .standard) == path else {
            throw TimelineFailure.invalid("The devices changed during the test. Refresh the route and try again.")
        }
        return try Self.offset(buffer.drain(), rate: path.rate, origin: origin)
    }
}
