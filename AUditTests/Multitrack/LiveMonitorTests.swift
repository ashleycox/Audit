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

    /// Supply the saved insert for a constant-gain stereo plug-in and its expected linear gain.
    /// The worker and render graph are real. This fixture does not require audio hardware.
    func testLiveVSTChangesSyntheticSignal() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["AUDIT_TEST_VST3_INSERT"], let gainValue = env["AUDIT_TEST_VST3_GAIN"],
              let gain = Double(gainValue) else {
            throw XCTSkip("Set AUDIT_TEST_VST3_INSERT and AUDIT_TEST_VST3_GAIN to run the installed plug-in fixture.")
        }
        let insert = try JSONDecoder().decode(PluginInsert.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let bridge = try await LiveVSTBridge.open(insert, rate: 48_000)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        defer { player.stop(); engine.stop(); _ = bridge.stop() }
        let unit = try await LiveVSTAudioUnit.node(for: bridge)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let dry = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        dry.frameLength = 256
        for ch in 0..<2 {
            for i in 0..<256 { dry.floatChannelData![ch][i] = Float(0.4 * sin(Double(i) * .pi / 16)) }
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
        var energy = 0.0
        let blocks = 48
        for index in 0..<blocks {
            XCTAssertEqual(try engine.renderOffline(256, to: wet), .success)
            if index >= 4 {
                for frame in 0..<256 {
                    let sample = Double(wet.floatChannelData![0][frame])
                    energy += sample * sample
                }
            }
            let deadline = ContinuousClock.now + .seconds(1)
            // Prime the asynchronous delay, then let each submitted block reach its output ring.
            while bridge.output.available < min((index + 1) * 256, 512) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        XCTAssertEqual(sqrt(energy / Double((blocks - 4) * 256)), 0.4 / sqrt(2) * gain, accuracy: 0.001)
        XCTAssertEqual(bridge.missing.load(ordering: .relaxed), 0)
        XCTAssertFalse(bridge.failed.load(ordering: .acquiring))
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
        player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
    }
}
