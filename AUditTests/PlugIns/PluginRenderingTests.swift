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
        guard let path = ProcessInfo.processInfo.environment["AUDIT_TEST_VST3"] else { throw XCTSkip("Requires a local VST3 fixture.") }
        let data = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
        let entry = try XCTUnwrap(JSONDecoder().decode([VSTWorker.Entry].self, from: data).first)
        let descriptor = PluginDescriptor(name: entry.name, manufacturer: entry.vendor, vstPath: path, vstClass: entry.id)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appending(path: "input.caf"), output = folder.appending(path: "reference.caf")
        let state = folder.appending(path: "insert.json")
        let frames = 9_507
        let samples = (0..<frames).flatMap { frame in [0.1234567890123, sin(Double(frame) * 0.27) * 0.35] }
        let source = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 2)
        let insert = PluginInsert(descriptor: descriptor)
        try JSONEncoder().encode(insert).write(to: state)
        try TimelinePCM.write(source, to: input)
        for tail in [false, true] {
            let reply = try await VSTWorker.run([tail ? "render-tail" : "render", path, entry.id, state.path, input.path, output.path])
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
        guard let path = ProcessInfo.processInfo.environment["AUDIT_TEST_VST3"] else { throw XCTSkip("Requires a local VST3 fixture.") }
        let data = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
        let entry = try XCTUnwrap(JSONDecoder().decode([VSTWorker.Entry].self, from: data).first)
        let insert = PluginInsert(descriptor: PluginDescriptor(name: entry.name, manufacturer: entry.vendor, vstPath: path, vstClass: entry.id))
        let reader = try await VSTOfflineReader.open(insert: insert, rate: 48_000, channels: 2, includeTail: true) { count in
            Array(repeating: Array(repeating: Float(0.25), count: count), count: 2)
        }
        XCTAssertEqual(try reader.read(4_096)[0].count, 4_096)
        reader.cancellation.cancel()
        XCTAssertThrowsError(try reader.read(8_192))
    }

    func testMixedRackWritesOnlyItsResultAndKeepsDryChannelPrecision() async throws {
        guard let path = ProcessInfo.processInfo.environment["AUDIT_TEST_VST3"] else { throw XCTSkip("Requires a local VST3 fixture.") }
        let listing = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
        let entry = try XCTUnwrap(JSONDecoder().decode([VSTWorker.Entry].self, from: listing).first)
        let reverb = PluginDescriptor(name: entry.name, manufacturer: entry.vendor, vstPath: path, vstClass: entry.id)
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
