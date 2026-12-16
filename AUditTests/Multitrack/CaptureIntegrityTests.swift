import AVFAudio
import Testing
@testable import AUdit

/// Model the timestamps and buffer layouts a changing input interface sends
/// without opening a recording device or changing its nominal sample rate.
struct CaptureIntegrityTests {
    private func timestamp(_ sample: Double?, host: UInt64? = nil) -> AudioTimeStamp {
        var result = AudioTimeStamp()
        if let sample {
            result.mFlags.insert(.sampleTimeValid)
            result.mSampleTime = sample
        }
        if let host {
            result.mFlags.insert(.hostTimeValid)
            result.mHostTime = host
        }
        return result
    }

    @Test(arguments: [44_100.0, 48_000.0, 96_000.0])
    func selectionDurationDoesNotGrowByOneFrame(_ rate: Double) throws {
        for frames in [7, 13, 14, 52, 95, 8_191, 48_007] {
            let gate = try CaptureWriteGate(maximumDuration: Double(frames) / rate, sampleRate: rate)
            #expect(gate.frameLimit == Int64(frames))
            let fraction = try CaptureWriteGate(maximumDuration: (Double(frames) + 0.125) / rate, sampleRate: rate)
            #expect(fraction.frameLimit == Int64(frames + 1))
        }
    }

    @Test(arguments: [1023.0, 1025.0, 512.0, Double.infinity, Double.nan])
    func clockRejectsGapsRepeatsAndInvalidSamples(_ next: Double) throws {
        let gate = try CaptureWriteGate(maximumDuration: nil, sampleRate: 48_000)
        var clock = CaptureInputClock()
        #expect(clock.next(timestamp(512), frames: 256, written: 0, gate: gate)?.accepted == 256)
        // A callback without a timestamp still advances the expected sample time.
        #expect(clock.next(timestamp(nil), frames: 256, written: 256, gate: gate)?.accepted == 256)
        #expect(clock.next(timestamp(next), frames: 128, written: 512, gate: gate) == nil)
    }

    @Test func hostTimeIsOnlyRequiredUntilTheCountInEnds() throws {
        let gate = try CaptureWriteGate(maximumDuration: 7 / 48_000, sampleRate: 48_000, waitsForCue: true)
        var clock = CaptureInputClock()
        gate.open(at: 100 + AVAudioTime.hostTime(forSeconds: 1.5 / 48_000))
        #expect(clock.next(timestamp(0), frames: 4, written: 0, gate: gate)?.accepted == 0)
        let punch = clock.next(timestamp(100, host: 100), frames: 4, written: 0, gate: gate)
        let hit = try #require(punch)
        #expect(hit.prefix == 2 && hit.accepted == 2)
        #expect(clock.next(timestamp(104), frames: 6, written: 2, gate: gate)?.accepted == 5)
        // Clock changes after the requested stop cannot invalidate a complete take.
        #expect(clock.next(timestamp(441), frames: 6, written: 7, gate: gate)?.accepted == 0)
    }

    @Test(arguments: [44_100.0, 48_000.0, 88_200.0, 192_000.0])
    func punchAtAnExactHostTickRetainsItsFirstSample(_ rate: Double) throws {
        let gate = try CaptureWriteGate(maximumDuration: nil, sampleRate: rate, waitsForCue: true)
        let origin: UInt64 = 1 << 55
        for offset in [1, 4, 7, 52, 113, 251, 1023].map(UInt32.init) {
            // A host clock usually represents the sample with a rounded tick.
            // That timestamp still identifies the sample, one tick later does not.
            let tick = gate.hostTime(atOffset: offset, from: origin)
            gate.open(at: tick)
            #expect(gate.prefixBeforePunch(1024, hostTime: origin) == offset)
            gate.open(at: tick + 1)
            #expect(gate.prefixBeforePunch(1024, hostTime: origin) == offset + 1)
        }
    }

    @Test func pausedHardwareCanResumeWithANewClockOrigin() throws {
        let gate = try CaptureWriteGate(maximumDuration: nil, sampleRate: 44_100)
        var clock = CaptureInputClock()
        #expect(clock.next(timestamp(5), frames: 128, written: 0, gate: gate)?.accepted == 128)
        gate.setPaused(true)
        #expect(clock.next(timestamp(133), frames: 512, written: 128, gate: gate)?.accepted == 0)
        gate.setPaused(false)
        #expect(clock.next(timestamp(0), frames: 32, written: 128, gate: gate)?.accepted == 32)
        #expect(clock.next(timestamp(32), frames: 16, written: 160, gate: gate)?.accepted == 16)
    }

    @Test func truncatedStreamListCannotExposeNonexistentChannels() throws {
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { UnsafeMutableRawPointer(list.unsafeMutablePointer).deallocate() }
        list[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 0, mData: nil)
        list[1] = AudioBuffer(mNumberChannels: 6, mDataByteSize: 0, mData: nil)
        let bytes = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.stride
        let complete = UnsafeRawBufferPointer(start: list.unsafePointer, count: bytes)
        #expect(try CaptureHardware.channelCount(in: complete) == 8)
        let truncated = UnsafeRawBufferPointer(start: list.unsafePointer, count: bytes - 1)
        #expect(throws: AudioEditError.self) { try CaptureHardware.channelCount(in: truncated) }
    }

    @Test func shortMonitorPlaneDoesNotConsumeSamplesOrWritePartialStereo() throws {
        let pipe = MonitorPipe(track: UUID(), first: 0, count: 2, monitored: true)
        pipe.receive([0.25, -0.25, 0.5, -0.5], frames: 2, inputChannels: 2)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        output.frameLength = 2
        let data = try #require(output.floatChannelData)
        for side in 0..<2 { data[side].update(repeating: 1, count: 2) }
        let planes = UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)
        let length = planes[1].mDataByteSize
        planes[1].mDataByteSize = length - 1
        #expect(pipe.supply(2, to: planes.unsafeMutablePointer) == kAudio_ParamError)
        #expect(data[0][0] == 1 && data[1][0] == 1)
        planes[1].mDataByteSize = length
        #expect(pipe.supply(2, to: planes.unsafeMutablePointer) == noErr)
        #expect(data[0][0] == 0.25 && data[0][1] == 0.5)
        #expect(data[1][0] == -0.25 && data[1][1] == -0.5)
        #expect(pipe.dropped.load(ordering: .relaxed) == 0)
    }

    @Test func reducedHardwareChannelCountDoesNotLeakAdjacentFrames() {
        let pipe = MonitorPipe(track: UUID(), first: 1, count: 2, monitored: true)
        // The sentinel would be read as the missing right channel if the
        // old three-channel map were applied after switching to stereo.
        pipe.receive([0, 0.25, 0.9], frames: 1, inputChannels: 2)
        #expect(pipe.peak.load(ordering: .relaxed) == 0)
        pipe.receive([0, 0.25, -0.75], frames: 1, inputChannels: 3)
        #expect(Float(bitPattern: pipe.peak.load(ordering: .relaxed)) == 0.75)
    }
}

extension CaptureIntegrityTests {
    @Test(arguments: [CapturePlan.Trigger.immediate, .manual, .level])
    func warningsDoNotJoinSamplesAcrossPauses(_ trigger: CapturePlan.Trigger) throws {
        let warning = RecordingSignalWarnings(channel: 0, threshold: 0.01, quietFrames: 3, dropoutFrames: 3...6)
        var samples = [Float]()
        let capture = try ArmedCapture(plan: .init(trigger: trigger, thresholdDB: -20, historySeconds: 0),
                                       rate: 48_000, channels: 1, route: 0..<1, limit: nil,
                                       signals: [warning]) { values, count, _ in
            samples += UnsafeBufferPointer(start: values, count: count)
            return noErr
        }
        if trigger == .manual { capture.trigger() }
        func send(_ samples: [Float], paused: Bool) -> OSStatus {
            capture.receive(samples, frames: samples.count, paused: paused)
        }
        // Keep the writer idle until both pauses are queued. A detector reset
        // on the producer thread would incorrectly merge the first three zeros.
        #expect(send([0.5, 0, 0], paused: false) == noErr)
        #expect(send([1], paused: true) == noErr)
        #expect(send([0, 0.5], paused: false) == noErr)
        #expect(send([1], paused: true) == noErr)
        #expect(send([0.5, 0, 0, 0, 0.5], paused: false) == noErr)
        capture.finish()
        #expect(samples == [0.5, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0.5])
        let events = warning.drain()
        #expect(events.map(\.0) == [.quiet, .dropout])
        #expect(events.map(\.1) == [6, 6])
    }

    @Test func clockLossPreservesEveryChannelThroughSplitFilesAndResampling() throws {
        // Use one trigger channel, one silent channel and a left/right pair.
        // The device clock jumps after the last complete callback. Only the
        // contiguous prefix, including five frames of history, may survive.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = try TakeSegmentWriter(folder: folder, frames: 997, rate: 48_000, channels: 4)
        defer { _ = writer.close() }
        let plan = CapturePlan(trigger: .level, thresholdDB: -6, historySeconds: 5.0 / 48_000)
        let capture = try ArmedCapture(plan: plan, rate: 48_000, channels: 4, route: 1..<2, limit: nil) { values, n, _ in
            writer.write(values, count: n)
        }
        let gate = try CaptureWriteGate(maximumDuration: nil, sampleRate: 48_000)
        var clock = CaptureInputClock()
        var input = [Float]()
        let frames = 10_013
        for frame in 0..<frames {
            let ramp = Float((frame % 2003) - 1001) / 1024
            input += [ramp, frame == 103 ? 1 : 0, -ramp, 0]
        }
        try input.withUnsafeBufferPointer { samples in
            let base = try #require(samples.baseAddress)
            for start in stride(from: 0, to: frames, by: 509) {
                let n = min(frames - start, 509)
                let next = clock.next(timestamp(Double(start)), frames: UInt32(n), written: capture.frameCount, gate: gate)
                let block = try #require(next)
                try #require(capture.receive(base + start * 4, frames: Int(block.accepted), paused: block.paused) == noErr)
            }
        }
        #expect(clock.next(timestamp(Double(frames + 4)), frames: 509, written: capture.frameCount, gate: gate) == nil)
        capture.finish()
        try #require(capture.status == noErr && writer.close() == noErr)
        let parts = try TakeSegments(folder.appending(path: "Take.caf"))
        let retained = frames - 98
        try #require(parts.parts.count == 10 && parts.frames == retained && !parts.incomplete)
        let raw = try parts.audio()
        let expected = input.dropFirst(98 * 4).map(Double.init)
        #expect(raw.interleaved(0..<retained).elementsEqual(expected))
        // Independently convert a single continuous copy. Resetting the
        // resampler at any rollover would change the filter history.
        let reference = try AudioClip(stored: expected.withUnsafeBytes { Data($0) }, frames: retained, rate: 48_000, channels: 4)
        let converted = try reference.converted(toSampleRate: 44_100, channels: 4)
        let restored = try parts.audio(at: 44_100)
        try #require(restored.frameCount == converted.frameCount && restored.channelCount == 4)
        #expect(restored.interleaved(0..<restored.frameCount).elementsEqual(converted.interleaved(0..<converted.frameCount)))
    }
}
