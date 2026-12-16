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

extension EffectsRackTests {
    @MainActor @Test func retargetingSplitStepKeepsItsExactRangesThroughFreezeAndReopen() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = try AudioClip(samples: [[1, 2, 3, 4], [5, 6, 7, 8]], sampleRate: 48000)
        let step = RackStep(processor: .effect(.init(title: WaveEffect.invert.rawValue, values: [:])),
                            ranges: [0..<1, 2..<4], channels: [0])
        let model = RackEditor(audio: audio, defaults: .standard)
        model.plan.steps = [step]
        model.selected = step.id
        model.retarget(step.id, channels: [1])
        #expect(model.channels == [0, 1])
        model.add(.effect(.init(title: WaveEffect.gain.rawValue, values: ["value": 0])))
        model.plan.steps.swapAt(0, 1)
        model.plan.steps[0].bypassed = true
        model.plan.frozen = true
        let result = try await model.plan.render(audio)
        let id = UUID()
        let project = TimelineProject(tracks: [.init(name: "Part", regions: [.init(asset: id, name: "Sound", start: 0, source: 0..<4)])],
                                      assets: [id: result])
        try TimelineArchive.write(project, to: folder)
        let reopened = try #require(try TimelineArchive.read(from: folder).assets[id])
        #expect(reopened.rack?.plan.steps.last?.ranges == step.ranges)
        #expect(reopened.rack?.plan.steps.last?.channels == [1])
        #expect(reopened.samples(channel: 0, in: 0..<4) == [1, 2, 3, 4])
        #expect(reopened.samples(channel: 1, in: 0..<4) == [-5, 6, -7, -8])
    }

    @MainActor @Test func invalidRackStepsCannotReplaceAnExistingStepOrChangeSelection() async throws {
        let model = RackEditor(audio: try .silence(frames: 32, sampleRate: 48000, channels: 1), defaults: .standard)
        model.add(.effect(.init(title: WaveEffect.invert.rawValue, values: [:])))
        let original = model.plan, selected = model.selected
        for item in [WaveEffect.pan.rawValue, CatalogEffect.time.rawValue, CatalogEffect.voiceOver.rawValue,
                     CatalogEffect.resample.rawValue, CatalogEffect.doppler.rawValue, CatalogEffect.trimSilence.rawValue] {
            model.add(.effect(.init(title: item, values: [:])))
            #expect(!model.message.isEmpty)
        }
        model.add(.effect(.init(title: WaveEffect.echo.rawValue, values: ["tail": 1])))
        var insert = PluginInsert(descriptor: PluginCatalog.builtInEffects[0])
        insert.channelTarget = .left
        model.add(.plugin(insert))
        #expect(model.plan == original && model.selected == selected)
        #expect(model.task == nil)
        insert.channelTarget = nil
        model.add(.plugin(insert))
        await model.task?.value
        #expect(model.plan.steps.count == 2, "\(model.message)")
    }

    @MainActor @Test func removingLastStepSelectsItsImmediateNeighbour() throws {
        let model = RackEditor(audio: try .silence(frames: 24, sampleRate: 48000, channels: 2), defaults: .standard)
        for _ in 0..<4 { model.add(.effect(.init(title: WaveEffect.invert.rawValue, values: [:]))) }
        let original = model.plan.steps
        model.remove()
        #expect(model.selected == original[2].id)
        model.selected = original[1].id
        model.remove()
        #expect(model.selected == original[2].id)
    }
}

extension EffectsRackTests {
    @MainActor @Test func localRackBadgeCopyAndMissingSourceRecovery() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = try await rendered(), file = folder.appending(path: "audit-demo.caf")
        let rack = try #require(audio.rack)
        try LocalAudioPackage.write(audio, to: file)
        try await WaveformSession.saveRack(rack, for: file, folder: folder)
        let copy = WaveformRackInformation.rendered(audio)
        #expect(copy.rack == nil && copy.interleaved(0..<4) == audio.interleaved(0..<4))
        let document = SoundDocument(sessionLocation: { nil })
        document.displayName = "audit-demo.wav"
        document.makeWaveformEditor = { _, name in
            EditorSession(clip: audio, displayName: name, speech: EditorSpeech(post: { _, _ in }), audio: SilentPlayback())
        }
        document.makeWindowControllers()
        defer { document.close() }
        let editor = try #require(document.session)
        let window = try #require(document.windowControllers.first?.window)
        #expect(window.subtitle == "Local rack")
        try inspectEditSheet(DocumentInformationView(document: document, job: ToolWork()), "rack-file-information", 570, 530)
        let package = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.count == 64 })
        let original = folder.appending(path: "original.caf")
        try FileManager.default.moveItem(at: package.appending(path: "Original.caf"), to: original)
        let result = WaveformSession.openRack(for: file, audio: copy, folder: folder)
        #expect(result.snapshot == nil)
        let missing = try #require(result.missing)
        document.unavailableRack.withLock { $0 = missing }
        editor.change(to: copy, playhead: 0, selected: 0..<4, name: "Use rendered copy")
        #expect(window.subtitle.contains("unavailable"))
        try inspectEditSheet(DocumentInformationView(document: document, job: ToolWork()), "rack-recovery", 560, 480)
        let recovered = try await missing.recovering(from: original)
        #expect(recovered.rack?.plan == rack.plan)
        #expect(recovered.interleaved(0..<4) == copy.interleaved(0..<4))
        let other = folder.appending(path: "other.caf")
        try LocalAudioPackage.write(try .silence(frames: 5, sampleRate: 48000, channels: 2), to: other)
        await #expect(throws: ToolFailure.self) { try await missing.recovering(from: other) }
    }
}
