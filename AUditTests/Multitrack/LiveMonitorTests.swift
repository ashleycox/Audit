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
