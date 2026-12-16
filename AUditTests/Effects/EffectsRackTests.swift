import SwiftUI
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

extension EffectsRackTests {
    @MainActor @Test func matchedRackSwitchingPreservesPositionWithoutWritingListeningGain() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: "compare.match")
        defaults.set("RMS", forKey: "compare.basis")
        let player = SilentPlayback()
        let sound = try AudioClip(samples: [Array(repeating: Float(0.25), count: 4096)], sampleRate: 48000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: sound, displayName: "audit-demo.wav", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        editor.select(64..<4032)
        let model = RackEditor(audio: sound, defaults: defaults, editor: editor, player: player)
        #expect(model.listening == EffectAudition(player: SilentPlayback(), defaults: defaults).listening)
        model.add(.effect(.init(title: WaveEffect.gain.rawValue, values: ["value": -6.02059991328])))
        model.listen(original: true)
        await model.task?.value
        player.elapsedFrames = 812
        model.listen(original: false)
        await model.task?.value
        #expect(player.start == 812 && player.finish == 3968)
        #expect(abs(player.clip.interleaved(0..<1)[0] - 0.25) < 1e-6)
        #expect(model.preview.status.text?.contains("RMS") == true)
        #expect(editor.waveformRevision == 0)
        model.listening.follow = false
        model.listen(original: true)
        await model.task?.value
        #expect(player.start == 0)
        model.listen(original: false)
        await model.task?.value
        model.commit(flatten: true) {}
        await model.task?.value
        #expect(editor.clip.rack == nil && !player.isRunning)
        #expect(abs(editor.clip.interleaved(64..<65)[0] - 0.125) < 1e-6)
        #expect(editor.clip.interleaved(0..<64) == sound.interleaved(0..<64))
        // Closing an offscreen panel cancels its preview. Capture in a
        // separate model once the commit has finished, as in a new sheet.
        let presentation = RackEditor(audio: sound, defaults: defaults, player: SilentPlayback())
        presentation.plan = model.plan
        presentation.selected = model.selected
        presentation.listen(original: false)
        await presentation.task?.value
        try inspectEditSheet(EffectsRackView(model: presentation) {}, "rack-comparison", 800, 510)
        presentation.stop()
    }

    @MainActor @Test func stopDuringPreparationCannotStartTheRackLater() async throws {
        let player = SilentPlayback()
        let source = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 2)
        let model = RackEditor(audio: source, defaults: .standard, player: player)
        model.add(.effect(.init(title: WaveEffect.invert.rawValue, values: [:])))
        model.listen(original: false)
        #expect(model.preview.status.preparing == "Rack")
        model.stop()
        await model.task?.value
        #expect(model.preview.status.text == nil && !player.isRunning && model.task == nil)
        model.plan.bypassed = true
        model.listen(original: false)
        #expect(!model.active && model.task == nil)
    }
}

extension EffectsRackTests {
    private actor ScanFixture {
        var available = true
        var failed = true
        var checked = [String]()
        var version = "1.0"
        let echo = PluginDescriptor(name: "Example Echo", manufacturer: "Example", type: 1, subtype: 11, vendor: 12)
        let gain = PluginDescriptor(name: "Example Gain", manufacturer: "Example", type: 1, subtype: 13, vendor: 12)

        func candidates() -> [PluginHealth.Candidate] {
            var items = [PluginHealth.Candidate(descriptor: gain, version: "1.0", stamp: "gain-1")]
            if available { items.append(.init(descriptor: echo, version: version, stamp: "echo-" + version)) }
            return items
        }
        func probe(_ item: PluginHealth.Candidate) throws -> [PluginDescriptor] {
            checked.append(item.id)
            if failed && item.id == echo.id { throw PluginError.failed("The effect stopped responding.") }
            return [item.descriptor]
        }
        func recover() { failed = false }
        func upgrade() { version = "2.0" }
        func remove() { available = false }
    }

    @MainActor @Test func cancellingAnExplicitScanPublishesNoPartialCatalogue() async throws {
        let domain = UUID().uuidString
        defer { UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        let fixture = ScanFixture()
        let source = PluginHealth.Source(candidates: { await fixture.candidates() }, probe: { item, _ in try await fixture.probe(item) })
        let health = PluginHealth(suite: domain, source: source)
        let row = ActivityLedger().begin(.scan, "Rescan Plug-ins")
        // Cancel at the boundary between the two probes, independently of
        // scheduler timing. The first result must stay private to this run.
        do {
            _ = try await health.scan(.all) { done, total, name in
                row.update(name, completed: done, total: total)
                if done == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
            Issue.record("Expected cancellation before the second probe")
        } catch is CancellationError {
            row.failed(CancellationError())
        }
        #expect(row.state == .cancelled && row.count == "1 of 2")
        #expect(await fixture.checked.count == 1)
        #expect(await health.list().isEmpty)
        #expect(try await health.scan().count == 2)
    }

    @MainActor @Test func retryOneFailureAndRescanOnlyChangedItemsOnThisMac() async throws {
        let domain = UUID().uuidString
        defer { UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        let fixture = ScanFixture()
        let source = PluginHealth.Source(candidates: { await fixture.candidates() }, probe: { item, _ in try await fixture.probe(item) })
        let health = PluginHealth(suite: domain, source: source)
        let initial = try await health.scan()
        let failed = try #require(initial.first { $0.state == .failed })
        #expect(failed.failure == "The effect stopped responding.")
        #expect(initial.last?.state == .enabled)
        try capturePluginStatus(failed)
        _ = try await health.scan()
        #expect(await fixture.checked.count == 2)
        await fixture.recover()
        let retry = try await health.scan(.retry(failed))
        let restored = try #require(retry.first)
        #expect(restored.state == .enabled && restored.failure == failed.failure)
        #expect(await fixture.checked.count == 3)
        await fixture.upgrade()
        let newer = try await health.scan()
        #expect(newer.first?.version == "2.0")
        #expect(await fixture.checked.count == 4)
        await health.exclude(restored)
        let reopened = PluginHealth(suite: domain, source: source)
        let next = try await reopened.scan(.all)
        #expect(next.first?.state == .excluded)
        #expect(await reopened.blocked(fixture.echo))
        #expect(await fixture.checked.count == 5)
        let enabled = try await reopened.scan(.retry(restored))
        #expect(enabled.first?.state == .enabled)
        await fixture.remove()
        let missing = try await reopened.scan()
        #expect(missing.first?.state == .unavailable && missing.last?.state == .enabled)
    }

    @MainActor private func capturePluginStatus(_ item: PluginHealth.Record) throws {
        let form = Form {
            Section("Plug-ins") {
                LabeledContent("Scan results", value: item.descriptor.name)
                PluginStatusControls(item: item, local: true, retry: {}, exclude: {})
            }
        }.formStyle(.grouped)
        try inspectEditSheet(form, "plugin-status", 510, 360)
    }

    @Test func missingEffectSurvivesProjectSaveAfterBypassedPlayback() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let audio = try AudioClip(samples: [[0.25, -0.25]], sampleRate: 48000)
        let id = UUID()
        var track = TimelineTrack(name: "Piano", regions: [.init(asset: id, name: "Phrase", start: 0, source: 0..<2)])
        let descriptor = PluginDescriptor(name: "Example Echo", manufacturer: "Example", type: 1, subtype: 2, vendor: 3)
        let insert = PluginInsert(descriptor: descriptor, state: Data([1, 3]), parameters: ["2": 0.25])
        track.inserts = [insert]
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        let copy = project.playbackSnapshot(omitting: [descriptor])
        #expect(copy.tracks[0].inserts.isEmpty)
        try TimelineArchive.write(project, to: url)
        let opened = try TimelineArchive.read(from: url)
        #expect(opened.tracks[0].inserts == [insert])
        #expect(opened.unavailableInsertNames([descriptor]) == ["Piano, insert 1, Example Echo"])
    }
}

extension EffectsRackTests {
    /// The values shown by Measure A/B must be pre-match, even if playback
    /// has loudness matching enabled. The measurement never starts transport.
    @MainActor @Test func rackMeasurementsPreserveTheUnmatchedRenderAndTheInput() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let audio = try AudioClip(samples: [[0.25, -0.5, 0.5, -0.25]], sampleRate: 48_000)
        let model = RackEditor(audio: audio, defaults: defaults, player: SilentPlayback())
        model.listening.match = true
        model.add(.effect(.init(title: WaveEffect.gain.rawValue, values: ["value": -6.020599913279624])))
        let reading = try await model.measurement()()
        #expect(reading.original.frames == 4 && reading.processed.frames == 4)
        #expect(reading.original.channels.first?.peak == 0.5)
        #expect(reading.processed.channels.first?.peak == 0.25)
        #expect(model.preview.original == nil && model.task == nil)
        #expect(model.audio.interleaved(0..<4) == [0.25, -0.5, 0.5, -0.25])
    }
}
