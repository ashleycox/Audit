import Foundation
import Testing
@testable import AUdit

struct EffectsRackTests {
    private func rendered() async throws -> AudioClip {
        let clip = try AudioClip(samples: [[0.1, 0.2, 0.3, 0.4], [1, 2, 3, 4]], sampleRate: 48000)
        let step = RackStep(processor: .effect(.init(title: WaveEffect.invert.rawValue, values: [:])),
                            ranges: [1..<3], channels: [1])
        return try await RackPlan(steps: [step]).render(clip)
    }

    @Test func regionChannelAndBypassSurviveCut() async throws {
        let wet = try await rendered()
        let rack = try #require(wet.rack)
        #expect(wet.samples(channel: 1, in: 0..<4) == [1, -2, -3, 4])
        #expect(wet.samples(channel: 0, in: 0..<4) == rack.dry.samples(channel: 0, in: 0..<4))
        let cut = try wet.replacing(0..<1, with: .empty)
        var plan = try #require(cut.rack?.plan)
        #expect(plan.steps[0].ranges == [0..<2])
        plan.bypassed = true
        let original = try await plan.render(cut)
        #expect(original.samples(channel: 1, in: 0..<3) == [2, 3, 4])
        plan.bypassed = false
        plan.frozen = true
        let frozen = try await plan.render(original)
        #expect(frozen.interleaved(0..<3) == cut.interleaved(0..<3))
        let restored = try await RackPlan().render(frozen)
        #expect(restored.rack == nil)
        #expect(restored.interleaved(0..<3) == original.interleaved(0..<3))
    }

    @Test func projectAndWaveformPersistOriginalSamples() async throws {
        let wet = try await rendered()
        let id = UUID(), url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let project = TimelineProject(tracks: [.init(name: "Track", regions: [.init(asset: id, name: "Test", start: 0, source: 0..<4)])], assets: [id: wet])
        try TimelineArchive.write(project, to: url)
        let loaded = try TimelineArchive.read(from: url)
        let rack = try #require(loaded.assets[id]?.rack)
        #expect(rack.dry.samples(channel: 1, in: 0..<4) == [1, 2, 3, 4])
        let file = url.appending(path: "test.caf")
        try LocalAudioPackage.write(wet, to: file)
        try await WaveformSession.saveRack(rack, for: file, folder: url)
        let reopened = try #require(try WaveformSession.readRack(for: file, audio: wet, folder: url))
        #expect(reopened.plan == rack.plan)
        #expect(reopened.dry.interleaved(0..<4) == rack.dry.interleaved(0..<4))
    }

    @MainActor @Test func rackWindow() throws {
        let clip = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = RackEditor(audio: clip, defaults: .standard)
        model.add(.effect(.init(title: WaveEffect.invert.rawValue, values: [:])))
        model.add(.effect(.init(title: WaveEffect.gain.rawValue, values: [:])))
        try inspectEditSheet(EffectsRackView(model: model) {}, "effects-rack", 800, 510)
    }
}

extension EffectsRackTests {
    @Test func autosaveRestoresEditableRack() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let wet = try await rendered()
        let recovery = WaveformRecovery()
        let snapshot = WaveformRecovery.Snapshot(audio: wet, documentType: "com.microsoft.waveform-audio",
                                                  encoder: nil, location: nil, encoded: nil)
        try recovery.write(snapshot, to: url)
        let restored = try recovery.read(from: url).0.audio
        #expect(restored.rack?.plan == wet.rack?.plan)
        let original = try await RackPlan().render(restored)
        #expect(original.samples(channel: 1, in: 0..<4) == [1, 2, 3, 4])
    }
}
