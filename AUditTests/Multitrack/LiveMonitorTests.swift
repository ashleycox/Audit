import AVFAudio
import XCTest
@testable import AUdit

final class LiveMonitorTests: XCTestCase {
    func testBoundedStereoTransferAcrossWrap() {
        let ring = LiveVSTRing(capacity: 4)
        let dry: [Float] = [1, -1, 2, -2, 3, -3, 4, -4, 5, -5]
        var audio = [Float](repeating: 0, count: 8)
        XCTAssertEqual(ring.push(dry, frames: 5), 4)
        // Free the first two frames after filling the ring, then write them back to wrap the index. The final
        // read must return the older frames before the newly written pair.
        XCTAssertEqual(ring.pop(&audio, frames: 2), 2)
        XCTAssertEqual(Array(audio.prefix(4)), [1, -1, 2, -2])
        XCTAssertEqual(ring.push(dry, frames: 2), 2)
        XCTAssertEqual(ring.pop(&audio, frames: 4), 4)
        XCTAssertEqual(audio, [3, -3, 4, -4, 1, -1, 2, -2])
    }

    func testMonoHardwareRouteAndPerTrackMeter() throws {
        let monitor = MonitorPipe(track: UUID(), first: 1, count: 1, monitored: true)
        let dry: [Float] = [0.8, -0.2, 0.9, 0.4, 0.5, 0.6]
        monitor.receive(dry, frames: 3, inputChannels: 2)
        XCTAssertEqual(Float(bitPattern: monitor.peak.load(ordering: .relaxed)), 0.6)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        audio.frameLength = 4
        XCTAssertEqual(monitor.supply(4, to: audio.mutableAudioBufferList), noErr)
        for ch in 0..<2 {
            XCTAssertEqual(Array(UnsafeBufferPointer(start: audio.floatChannelData![ch], count: 4)), [-0.2, 0.4, 0.6, 0])
        }
        XCTAssertEqual(dry, [0.8, -0.2, 0.9, 0.4, 0.5, 0.6])
    }

    /// The synthetic insert lives in the worker. An offline graph drives
    /// the live Audio Unit without opening an input or output device.
    func testLiveVSTChangesSyntheticSignal() async throws {
        let insert = try await TestVST.gain(percent: 50).insert()
        let bridge = try await LiveVSTBridge.open(insert, rate: 48_000)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        defer { player.stop(); engine.stop(); _ = bridge.stop() }
        let unit = try await LiveVSTAudioUnit.node(for: bridge)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let dry = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        dry.frameLength = 256
        for ch in 0..<2 {
            for i in 0..<256 { dry.floatChannelData![ch][i] = Float((ch == 0 ? 0.4 : -0.2) * sin(Double(i) * .pi / 16)) }
        }
        engine.attach(player)
        engine.attach(unit)
        if #available(macOS 27, *) {
            try engine.connectNode(player, to: unit, format: format)
            try engine.connectNode(unit, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(player, to: unit, format: format)
            engine.connect(unit, to: engine.mainMixerNode, format: format)
        }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
        schedule(dry, on: player)
        try engine.start()
        if #available(macOS 27, *) { try player.playAudio() } else { player.play() }
        let wet = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        var largestError: Float = 0
        let blocks = 48
        for index in 0..<blocks {
            guard try engine.renderOffline(256, to: wet) == .success, wet.frameLength == 256 else {
                return XCTFail("Incomplete audio in live block \(index).")
            }
            // The bridge starts with two silent blocks, then delivers
            // each channel at half amplitude with its polarity intact.
            for channel in 0..<2 {
                for frame in 0..<256 {
                    let sample = wet.floatChannelData![channel][frame]
                    guard sample.isFinite else { return XCTFail("Non-finite sample in live block \(index).") }
                    let expected: Float = index < 2 ? 0 : dry.floatChannelData![channel][frame] * 0.5
                    largestError = max(largestError, abs(sample - expected))
                }
            }
            try await bridge.waitForOutput(min((index + 1) * 256, 512))
        }
        XCTAssertLessThan(largestError, 0.00001)
        XCTAssertEqual(bridge.missing.load(ordering: .relaxed), 0)
        XCTAssertFalse(bridge.failed.load(ordering: .acquiring))
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
        player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
    }
}

extension LiveVSTBridge {
    /// Offline rendering has no wall clock pacing. Advance only when the
    /// service queue has delivered the preceding audio into its output ring.
    func waitForOutput(_ frames: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while output.available < frames {
            try Task.checkCancellation()
            guard !failed.load(ordering: .acquiring) else {
                throw PluginError.failed("Live VST3 worker stopped before returning audio.")
            }
            guard ContinuousClock.now < deadline else {
                throw PluginError.failed("Timed out waiting for \(frames) live VST3 frames. Received \(output.available).")
            }
            await Task.yield()
        }
    }
}

extension LiveMonitorTests {
    func testFailedMonitorWorkerSilencesItsOutputAndTheDryTakeContinues() async throws {
        let effect = try await TestVST.interrupted.insert()
        let bridge = try await LiveVSTBridge.open(effect, rate: 48_000)
        defer { _ = bridge.stop() }
        var actual: [Float] = []
        let capture = try ArmedCapture(plan: .init(), rate: 48_000, channels: 2, route: 0..<2, limit: nil) { samples, count, _ in
            actual.append(contentsOf: UnsafeBufferPointer(start: samples, count: count * 2))
            return noErr
        }
        // The fixture deliberately fails on its second 256-frame packet.
        // Feed the dry writer the same source as the monitor on both sides
        // of that failure, then check every sample the writer delivered.
        let source = (0..<1_536).map { Float($0 - 768) / 2048 }
        func process(_ range: Range<Int>) -> Bool {
            let samples = Array(source[(range.lowerBound * 2)..<(range.upperBound * 2)])
            XCTAssertEqual(capture.receive(samples, frames: range.count, paused: false), noErr)
            var left = range.map { source[2 * $0] }
            var right = range.map { source[2 * $0 + 1] }
            bridge.process(&left, &right, frames: range.count)
            return left.allSatisfy { $0 == 0 } && right.allSatisfy { $0 == 0 }
        }
        XCTAssertTrue(process(0..<512))
        let deadline = ContinuousClock.now + .seconds(5)
        while !bridge.failed.load(ordering: .acquiring) {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { return XCTFail("The failed worker did not report a disconnect.") }
            await Task.yield()
        }
        XCTAssertTrue(process(512..<768))
        capture.finish()
        XCTAssertEqual(capture.status, noErr)
        XCTAssertEqual(capture.written, 768)
        XCTAssertTrue(actual.elementsEqual(source))
    }

    func testLateRepliesCannotMoveTheProcessedChannelBehindTheDryChannel() throws {
        var delay = try LiveVSTDelay(renderFrames: 256, packetFrames: 256)
        let ring = LiveVSTRing(capacity: 16)
        var left = [Float](repeating: 1, count: delay.frames)
        var right = left
        let lead = delay.frames
        XCTAssertEqual(delay.render(ring, left: &left, right: &right, count: lead), 0)
        XCTAssertTrue(left.allSatisfy { $0 == 0 } && right.allSatisfy { $0 == 0 })

        // The worker misses two deadlines. Frame 3 arrives a whole block
        // late, and frame 4 is still pending on the following render.
        XCTAssertEqual(ring.push([1, -1, 2, -2], frames: 2), 2)
        XCTAssertEqual(delay.render(ring, left: &left, right: &right, count: 4), 2)
        XCTAssertEqual(Array(left.prefix(4)), [1, 2, 0, 0])
        XCTAssertEqual(ring.push([3, -3], frames: 1), 1)
        XCTAssertEqual(delay.render(ring, left: &left, right: &right, count: 2), 2)
        XCTAssertEqual(Array(left.prefix(2)), [0, 0])
        XCTAssertEqual(ring.push([4, -4, 5, -5, 6, -6, 7, -7, 8, -8], frames: 5), 5)
        XCTAssertEqual(delay.render(ring, left: &left, right: &right, count: 2), 0)
        XCTAssertEqual(Array(left.prefix(2)), [7, 8])
        XCTAssertEqual(Array(right.prefix(2)), [-7, -8])
    }

    func testShortUpstreamBufferCannotBeProcessedInPlace() async throws {
        let unit = try await LiveVSTAudioUnit.balance(gainDB: -6, pan: 0)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
        buffer.frameLength = 64
        let planes = try XCTUnwrap(buffer.floatChannelData)
        for side in 0..<2 { planes[side].update(repeating: 0.5, count: 64) }
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        let status = unit.auAudioUnit.internalRenderBlock(&flags, &stamp, 64, 0, buffer.mutableAudioBufferList, nil) {
            _, _, _, _, data in
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            buffers[1].mDataByteSize = 4
            return noErr
        }
        XCTAssertEqual(status, kAudioUnitErr_FormatNotSupported)
        XCTAssertEqual(planes[0][0], 0.5)
        XCTAssertEqual(planes[1][0], 0.5)
    }
}
