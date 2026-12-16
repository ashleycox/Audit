import AudioToolbox
import XCTest
@testable import AUdit

final class PluginRenderingTests: XCTestCase {
    func testAppleAudioUnitRendersInTheHost() async throws {
        let rate = 48000.0
        let wave = (0..<12000).map { Float(sin(Double($0) * 0.025) * 0.3) }
        let clip = try AudioClip(samples: [wave, wave], sampleRate: rate)
        let desc = PluginDescriptor(name: "High Pass", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                    subtype: kAudioUnitSubType_HighPassFilter, vendor: kAudioUnitManufacturer_Apple)
        let render = try await PluginRenderer.render(clip, inserts: [PluginInsert(descriptor: desc)])
        XCTAssertEqual(render.frameCount, clip.frameCount)
        XCTAssertEqual(render.channelCount, 2)
        // Require audible output that differs from the source so the renderer cannot pass by returning
        // silence or bypassing the Audio Unit.
        let actual = render.samples(channel: 0, in: 0..<clip.frameCount)
        XCTAssertTrue(actual.contains { abs($0) > 0.00001 })
        XCTAssertNotEqual(actual, wave)
    }
    func testRightOnlyInsertRetainsDryLeftSamplesAndSavedChoice() async throws {
        let samples = (0..<4800).map { i in [0.12345678901234, sin(Double(i) / 20) / 4] }.flatMap { $0 }
        let clip = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: 4800, rate: 48000, channels: 2)
        let highPass = PluginDescriptor(name: "High Pass", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                        subtype: kAudioUnitSubType_HighPassFilter, vendor: kAudioUnitManufacturer_Apple)
        let insert = PluginInsert(descriptor: highPass, channelTarget: .right)
        let saved = try JSONDecoder().decode(PluginInsert.self, from: JSONEncoder().encode(insert))
        let output = try await PluginRenderer.render(clip, inserts: [saved])
        let result = output.interleaved(0..<output.frameCount)
        XCTAssertEqual(result.count, samples.count)
        XCTAssertTrue(stride(from: 0, to: samples.count, by: 2).allSatisfy { result[$0] == samples[$0] })
        XCTAssertTrue(stride(from: 1, to: samples.count, by: 2).contains { abs(result[$0] - samples[$0]) > 0.01 })
    }

    func testVST3StreamMatchesTheFileRendererAcrossPacketsAndTails() async throws {
        let insert = try await TestVST.echo.insert()
        let path = try XCTUnwrap(insert.descriptor.vstPath)
        let classID = try XCTUnwrap(insert.descriptor.vstClass)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appending(path: "input.caf"), output = folder.appending(path: "reference.caf")
        let state = folder.appending(path: "insert.json")
        let frames = 9_507
        let samples = (0..<frames).flatMap { frame in [0.1234567890123, sin(Double(frame) * 0.27) * 0.35] }
        let source = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 2)
        try JSONEncoder().encode(insert).write(to: state)
        try TimelinePCM.write(source, to: input)
        for tail in [false, true] {
            let reply = try await VSTWorker.run([tail ? "render-tail" : "render", path, classID, state.path, input.path, output.path])
            let count = try XCTUnwrap(Int(String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
            let reference = try AudioFiles.read(output).sliced(0..<count)
            let actual = try await PluginRenderer.render(source, inserts: [insert], includeTails: tail)
            XCTAssertEqual(actual.frameCount, count)
            let a = actual.interleaved(0..<count), b = reference.interleaved(0..<count)
            XCTAssertEqual(a.count, b.count)
            let difference = zip(a, b).reduce(0.0) { max($0, abs($1.0 - $1.1)) }
            XCTAssertLessThan(difference, 0.000001)
            try FileManager.default.removeItem(at: output)
        }
        var selected = insert
        selected.channelTarget = .right
        let partial = try await PluginRenderer.render(source, inserts: [selected])
        let both = partial.interleaved(0..<frames)
        XCTAssertTrue(stride(from: 0, to: both.count, by: 2).allSatisfy { both[$0] == samples[$0] })
        let stages = try await PluginRenderer.render(source, inserts: [selected, selected])
        let sequential = try await PluginRenderer.render(partial, inserts: [selected])
        let a = stages.interleaved(0..<frames), b = sequential.interleaved(0..<frames)
        XCTAssertEqual(a.count, frames * 2)
        XCTAssertTrue(stride(from: 0, to: a.count, by: 2).allSatisfy { a[$0] == samples[$0] })
        XCTAssertLessThan(zip(a, b).reduce(0.0) { max($0, abs($1.0 - $1.1)) }, 0.000001)
    }

    func testCancellingOfflineVST3StopsFurtherInputProcessing() async throws {
        let insert = try await TestVST.echo.insert()
        let reader = try await VSTOfflineReader.open(insert: insert, rate: 48_000, channels: 2, includeTail: true) { count in
            Array(repeating: Array(repeating: Float(0.25), count: count), count: 2)
        }
        XCTAssertEqual(try reader.read(4_096)[0].count, 4_096)
        reader.cancellation.cancel()
        XCTAssertThrowsError(try reader.read(8_192))
    }

    func testMixedRackWritesOnlyItsResultAndKeepsDryChannelPrecision() async throws {
        let reverb = try await TestVST.echo.insert().descriptor
        let highPass = try XCTUnwrap(PluginCatalog.builtInEffects.first { $0.subtype == kAudioUnitSubType_HighPassFilter })
        let stages = [highPass, reverb, highPass].map { PluginInsert(descriptor: $0, channelTarget: .right) }
        // The final result exceeds the shared spool's per-result memory threshold.
        let frames = 66_113
        let dry = 0.1234567890123
        let values = (0..<frames).flatMap { frame in [dry, sin(Double(frame) * 0.09) / 4] }
        let clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 2)
        var reference = clip
        for stage in stages { reference = try await PluginRenderer.render(reference, inserts: [stage]) }
        let metrics = AudioWorkMetrics()
        let result = try await AudioWorkMetrics.$current.withValue(metrics) {
            try await PluginRenderer.render(clip, inserts: stages)
        }
        XCTAssertEqual(metrics.counts.scratchPCMBytes, frames * 2 * MemoryLayout<Double>.stride)
        XCTAssertEqual(result.frameCount, frames)
        let actual = result.interleaved(0..<frames)
        let expected = reference.interleaved(0..<frames)
        var wetDifference = 0.0
        for i in stride(from: 0, to: actual.count, by: 2) {
            guard actual[i] == dry else { return XCTFail("The rack changed the untouched channel at frame \(i / 2).") }
            wetDifference = max(wetDifference, abs(actual[i + 1] - expected[i + 1]))
        }
        XCTAssertLessThan(wetDifference, 0.000001)
    }

    func testBuiltInRackEffectsPublishEditableParameters() async throws {
        let builtIns = PluginCatalog.builtInEffects
        XCTAssertEqual(builtIns.count, 6)
        let unavailable = try await PluginCatalog.unavailable(in: Set(builtIns))
        XCTAssertTrue(unavailable.isEmpty)
        for descriptor in builtIns {
            let unit = try await PluginRenderer.instantiate(PluginInsert(descriptor: descriptor))
            let writable = unit.auAudioUnit.parameterTree?.allParameters.filter { $0.flags.contains(.flag_IsWritable) }
            XCTAssertFalse(writable?.isEmpty ?? true, descriptor.name)
        }
    }

    func testDelayRenderRetainsAudibleDecayBeyondReportedTail() async throws {
        var wave = [Float](repeating: 0, count: 1024)
        wave[1023] = 0.8
        let source = try AudioClip(samples: [wave, wave], sampleRate: 48_000)
        let descriptor = try XCTUnwrap(PluginCatalog.builtInEffects.first { $0.subtype == kAudioUnitSubType_Delay })
        let delay = PluginInsert(descriptor: descriptor, parameters: [
            String(kDelayParam_DelayTime): 0.005, String(kDelayParam_Feedback): 0,
            String(kDelayParam_LopassCutoff): 2000, String(kDelayParam_WetDryMix): 100
        ])
        let wet = try await PluginRenderer.render(source, inserts: [delay], includeTails: true)
        let expectedDelayedEnd = 1024 + 240
        XCTAssertGreaterThan(wet.frameCount, expectedDelayedEnd)
        XCTAssertTrue(wet.samples(channel: 0, in: expectedDelayedEnd..<max(expectedDelayedEnd, wet.frameCount)).contains { abs($0) > 1e-5 })
        let selected = try await PluginRenderer.render(source, inserts: [delay])
        XCTAssertEqual(selected.frameCount, source.frameCount)
    }

}

extension PluginRenderingTests {
    /// The first packet succeeds, so this also exercises cleanup of a
    /// partially rendered result and the next request to a new worker.
    func testFailedSecondPacketLeavesInputIntactAndNextEffectUsable() async throws {
        let samples = [Float](repeating: 0.25, count: 65_536)
        let input = try AudioClip(samples: [samples, samples], sampleRate: 48_000)
        let failing = try await TestVST.interrupted.insert()
        do {
            _ = try await PluginRenderer.render(input, inserts: [failing])
            XCTFail("Failed processing must not return the first packet as a successful render.")
        } catch is PluginError { }
        XCTAssertEqual(input.samples(channel: 0, in: 0..<samples.count), samples)
        let effect = try await TestVST.echo.insert()
        let echo = try await PluginRenderer.render(input, inserts: [effect], includeTails: true)
        let output = echo.samples(channel: 1, in: 0..<echo.frameCount)
        guard output.count >= samples.count + 317 else { return XCTFail("Missing echo tail") }
        XCTAssertEqual(output.first, 0.125)
        XCTAssertEqual(output[317], 0.1875)
        XCTAssertEqual(output[samples.count + 316], 0.0625)
    }
}

/// Ask the worker to discover the test bundle just as it would a user
/// installation. Never depend on scan order or on a saved user preset.
enum TestVST {
    case echo, interrupted, latency
    case gain(percent: UInt8), amp(percent: UInt8)

    private var name: String {
        switch self {
        case .echo: "Test echo"
        case .interrupted: "Interrupted effect"
        case .latency: "Reported latency"
        case .gain: "Test gain"
        case .amp: "Test amp"
        }
    }

    func insert() async throws -> PluginInsert {
        let directory = try XCTUnwrap(Bundle(for: PluginRenderingTests.self).builtInPlugInsURL)
        let path = directory.appending(path: "AUditTestEcho.vst3").path
        let data = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
        let entries = try JSONDecoder().decode([VSTWorker.Entry].self, from: data)
        let entry = try XCTUnwrap(entries.first { $0.name == name }, "Missing test effect \(name)")
        let descriptor = PluginDescriptor(name: name, manufacturer: entry.vendor, vstPath: path, vstClass: entry.id)
        var insert = PluginInsert(descriptor: descriptor)
        switch self {
        case .gain(let percent), .amp(let percent):
            // VST3 stores component bytes inside the host's property list.
            // Start with XML so the worker's binary save can be distinguished
            // from returning the original insert after a failed shutdown.
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            insert.state = try encoder.encode(["component": Data([percent])])
        default: break
        }
        return insert
    }
}

extension PluginRenderingTests {
    func testReportedLatencyCancelsAgainstDryTrackAcrossJoinsAndFlushesLastFrame() async throws {
        let insert = try await TestVST.latency.insert()
        for count in [81, 317, 4096, 17_029] {
            let frames = 0..<count
            let samples = frames.map { Float(($0 * 31) % 127 - 63) / 128 }
            let right = Array(samples.reversed())
            let clip = try AudioClip(samples: [samples, right], sampleRate: 48000)
            let inverted = try AudioClip(samples: [samples.map { -$0 }, right.map { -$0 }], sampleRate: 48000)
            let a = UUID(), b = UUID()
            let delayed = TimelineTrack(name: "Through two processors", regions: [
                .init(asset: a, name: "First", start: 0, source: 0..<(count / 2)),
                .init(asset: a, name: "Second", start: count / 2, source: (count / 2)..<count)
            ], inserts: [insert, PluginInsert(descriptor: insert.descriptor)])
            let dry = TimelineTrack(name: "Inverted", regions: [.init(asset: b, name: "Dry", start: 0, source: frames)])
            let project = TimelineProject(sampleRate: 48000, tracks: [delayed, dry], assets: [a: clip, b: inverted])
            let result = try await TimelineMixer.render(project)
            XCTAssertEqual(result.frameCount, count)
            XCTAssertEqual(result.interleaved(frames).map(abs).max(), 0, "Residual after compensating \(count) frames")
        }
    }
}
