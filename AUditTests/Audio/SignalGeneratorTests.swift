import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct SignalGeneratorTests {
    @Test func phasedSineHasTheRequestedFrequencyAndAmplitude() throws {
        let bed = try AudioClip.silence(frames: 8, sampleRate: 8_000, channels: 2)
        let settings = ToneGenerator(frequency: 2_000, phaseDegrees: 90, amplitudeDB: 20 * log10(0.5))
        let result = try settings.render(into: bed)
        // The tone advances 90 degrees per frame and begins at its crest. Both interleaved samples at each
        // frame should match the same value.
        let expected = [0.5, 0, -0.5, 0, 0.5, 0, -0.5, 0]
        let samples = result.interleaved(0..<8)
        for index in samples.indices {
            #expect(abs(samples[index] - expected[index / 2]) < 1e-12)
        }
    }

    @Test func pulseWidthSetsTheDutyCycle() throws {
        let bed = try AudioClip.silence(frames: 128, sampleRate: 1_024, channels: 1)
        let tone = ToneGenerator(wave: .pulse, frequency: 16, dutyPercent: 25, amplitudeDB: 0)
        let samples = try tone.render(into: bed).interleaved(0..<128)
        #expect(abs(samples.reduce(0, +) / 128 + 0.5) < 1e-12)
        #expect(samples[8] == 1 && samples[32] == -1)
    }

    @Test func customWaveRespectsHarmonicPhaseAndRejectsAliasedPartials() throws {
        let harmonics = try #require(ToneGenerator.Harmonic.parse("0 1@90 0 1"))
        let tone = ToneGenerator(wave: .harmonics, frequency: 1_000, harmonics: harmonics, amplitudeDB: 0)
        let output = try tone.render(into: .silence(frames: 4, sampleRate: 8_000, channels: 1))
        let samples = output.interleaved(0..<4)
        for (actual, expected) in zip(samples, [0.5, 0, -0.5, 0]) { #expect(abs(actual - expected) < 1e-12) }
        #expect(ToneGenerator.Harmonic.parse("0 1@no") == nil)
        #expect(ToneGenerator(frequency: 4_000).validationError(rate: 8_000) != nil)
    }

    @Test(arguments: [ToneGenerator.Sweep.linear, .logarithmic])
    func sweepMaintainsPhaseAcrossStorageBlocks(sweep: ToneGenerator.Sweep) throws {
        let frames = 8_200, rate = 8_000.0
        let settings = ToneGenerator(sweep: sweep, frequency: 200, endFrequency: 400, amplitudeDB: 0)
        let result = try settings.render(into: .silence(frames: frames, sampleRate: rate, channels: 1))
        let last = Double(frames - 1), n = 8_193.0
        let cycles: Double
        if sweep == .linear {
            cycles = (200 * n + 200 * n * (n - 1) / (2 * last)) / rate
        } else {
            let step = log(2) / last
            cycles = (200 / rate) * expm1(step * n) / expm1(step)
        }
        let sample = try #require(result.interleaved(Int(n)..<(Int(n) + 1)).first)
        #expect(abs(sample - sin(2 * .pi * cycles)) < 1e-9)
    }

    @Test func shortenedSweepPreviewFollowsTheFullDurationAndSelectedChannel() async throws {
        let source = try AudioClip.silence(frames: 80, sampleRate: 8_000, channels: 2)
        let tone = ToneGenerator(sweep: .linear, frequency: 200, endFrequency: 400, amplitudeDB: -3)
        let preview = try await GeneratedSignal.tone(tone).preview(in: source, channels: [1], frames: 500,
                                                                    count: 80, originalAt: nil)
        let whole = try tone.render(into: .silence(frames: 500, sampleRate: 8_000, channels: 1))
        #expect(preview.samples(channel: 0, in: 0..<80).allSatisfy { $0 == 0 })
        #expect(preview.samples(channel: 1, in: 0..<80) == whole.samples(channel: 0, in: 0..<80))
    }

    @Test func previewingTheOriginalDoesNotIncludeOtherChannelsOrFrames() async throws {
        let audio = try AudioClip(samples: [[0.25, 0.5, 0, 0], [0, 0, 0.5, 1]], sampleRate: 8_000)
        let signal = GeneratedSignal.tone(.init())
        let original = try await signal.preview(in: audio, channels: [1], frames: 3, count: 2, originalAt: 1)
        #expect(original.interleaved(0..<2) == [0, 0, 0, 0.5])
        await #expect(throws: AudioEditError.self) {
            _ = try await signal.preview(in: audio, channels: [1], frames: 4, count: 2, originalAt: 3)
        }
    }

    @Test(arguments: NoiseGenerator.Color.allCases)
    func seededNoiseIsReproducibleAndReachesTheRequestedPeak(color: NoiseGenerator.Color) throws {
        let bed = try AudioClip.silence(frames: 8_201, sampleRate: 16_000, channels: 2)
        let noise = NoiseGenerator(color: color, distribution: .gaussian, peakDB: -9,
                                   lowCut: 100, highCut: 6_000, independentChannels: false, seed: 42)
        let first = try noise.render(into: bed).interleaved(0..<bed.frameCount)
        let repeatRender = try noise.render(into: bed).interleaved(0..<bed.frameCount)
        #expect(first == repeatRender)
        #expect(stride(from: 0, to: first.count, by: 2).allSatisfy { first[$0] == first[$0 + 1] })
        #expect(abs((first.map(abs).max() ?? 0) - pow(10, -9.0 / 20)) < 1e-10)
    }

    @Test func noiseColoursAndCutoffsChangeTheSpectralBalance() throws {
        let source = try AudioClip.silence(frames: 16_384, sampleRate: 16_000, channels: 1)
        func highFrequencyEnergy(_ generator: NoiseGenerator) throws -> Double {
            let values = try generator.render(into: source).interleaved(0..<source.frameCount)
            let differences = zip(values, values.dropFirst()).reduce(0.0) { $0 + pow($1.1 - $1.0, 2) }
            return differences / values.reduce(0) { $0 + $1 * $1 }
        }
        let ordered: [NoiseGenerator.Color] = [.brown, .pink, .white, .blue, .violet]
        let energies = try ordered.map { try highFrequencyEnergy(NoiseGenerator(color: $0, seed: 43)) }
        #expect(zip(energies, energies.dropFirst()).allSatisfy(<))
        let low = try highFrequencyEnergy(NoiseGenerator(highCut: 1_000, seed: 43))
        let high = try highFrequencyEnergy(NoiseGenerator(lowCut: 4_000, seed: 43))
        #expect(low < energies[2] && high > energies[2])
        let spectrum = try #require(NoiseGenerator.parseSpectrum("100@0 200@0 500@-60"))
        let shaped = try highFrequencyEnergy(NoiseGenerator(color: .spectrum, seed: 43, spectrum: spectrum))
        #expect(shaped < low)
        #expect(NoiseGenerator(lowCut: 500, highCut: 300).validationError(rate: 16_000) != nil)
    }

    @Test func independentNoiseDiffersAcrossChannels() throws {
        let bed = try AudioClip.silence(frames: 48, sampleRate: 8_000, channels: 2)
        // Use a fixed seed for repeatability while checking that the two channels still receive independent
        // random sequences.
        let result = try NoiseGenerator(seed: 0).render(into: bed)
        #expect(result.samples(channel: 0, in: 0..<48) != result.samples(channel: 1, in: 0..<48))
    }

    @MainActor private func makeEditor(_ source: AudioClip) throws -> EditorSession {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        return EditorSession(clip: source, displayName: "Generator", speech: speech, defaults: defaults)
    }

    @Test @MainActor func replacingOneChannelKeepsNamedCuesAndUndoesExactly() async throws {
        var source = try AudioClip(samples: [[1, 2, 3, 4, 5], [6, 7, 8, 9, 10]], sampleRate: 8)
        source.cuePoints = [.init(frame: 2, name: "Inside"), .init(frame: 5, name: "End")]
        let editor = try makeEditor(source)
        defer { editor.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        editor.select(1..<4)
        editor.toggleChannel(1)
        editor.perform(.replaceSelectionWithTone)
        #expect(editor.navigation.dialog == .generator(.replaceTone))
        undo.beginUndoGrouping()
        editor.generate(.tone(ToneGenerator(frequency: 2, amplitudeDB: 0)), action: .replaceTone, insertionFrames: 0)
        try await finish(editor)
        undo.endUndoGrouping()
        let result = editor.clip.interleaved(0..<5)
        #expect(result[0..<6] == [1, 6, 0, 7, 1, 8])
        #expect(abs(result[6]) < 1e-12 && result[7...] == [9, 5, 10])
        #expect(editor.clip.cuePoints == source.cuePoints && editor.selection == 1..<4)
        undo.undo()
        #expect(editor.clip.interleaved(0..<5) == source.interleaved(0..<5))
        #expect(editor.selection == 1..<4 && editor.selectedChannels == [0])
    }

    @Test(arguments: [false, true])
    @MainActor func replacingWithSilenceKeepsInteriorAndEndCues(singleChannel: Bool) async throws {
        var source = try AudioClip(samples: [[1, 2, 3, 4], [5, 6, 7, 8]], sampleRate: 8)
        source.cuePoints = [.init(frame: 2, name: "Marker"), .init(frame: 4, name: "End")]
        let editor = try makeEditor(source)
        defer { editor.close() }
        editor.select(1..<4)
        if singleChannel { editor.toggleChannel(1) }
        editor.perform(.mute)
        try await finish(editor)
        #expect(editor.selection == 1..<4 && editor.clip.cuePoints == source.cuePoints)
        #expect(editor.clip.samples(channel: 0, in: 0..<4) == [1, 0, 0, 0])
        #expect(editor.clip.samples(channel: 1, in: 0..<4) == (singleChannel ? [5, 6, 7, 8] : [5, 0, 0, 0]))
    }

    @Test @MainActor func insertionAtPlayheadKeepsTheExistingSelectionAudio() async throws {
        var source = try AudioClip(samples: [[1, 2, 3]], sampleRate: 8)
        source.cuePoints = [.init(frame: 1, name: "Cue")]
        let editor = try makeEditor(source)
        defer { editor.close() }
        editor.seek(to: 1)
        editor.generate(.noise(NoiseGenerator(seed: 5)), action: .insertNoise, insertionFrames: 4)
        try await finish(editor)
        #expect(editor.clip.frameCount == 7 && editor.selection == 1..<5)
        #expect(editor.clip.interleaved(0..<1) == [1] && editor.clip.interleaved(5..<7) == [2, 3])
        #expect(editor.clip.cuePoints == [.init(frame: 5, name: "Cue")])
    }

    @Test @MainActor func cancelledGenerationLeavesAnEmptySoundUntouched() async throws {
        let editor = try makeEditor(.empty)
        defer { editor.close() }
        #expect(editor.canPerform(.generateTone) && editor.canPerform(.generateNoise))
        #expect(!editor.canPerform(.replaceSelectionWithTone) && !editor.canPerform(.replaceSelectionWithNoise))
        editor.generate(.noise(NoiseGenerator(seed: 123)), action: .insertNoise, insertionFrames: 44_100)
        #expect(!editor.canPerform(.generateTone))
        editor.perform(.cancelProcessing)
        try await finish(editor)
        #expect(editor.waveformRevision == 0 && editor.clip.frameCount == 0)
    }

    @Test(arguments: [GeneratorAction.insertNoise, .insertTone, .replaceNoise, .replaceTone])
    @MainActor func generatorSheetAppliesThroughItsAccessibleButton(action: GeneratorAction) async throws {
        let editor = try makeEditor(.silence(frames: 64, sampleRate: 8_000, channels: 2))
        defer { editor.close() }
        editor.select(8..<32)
        let command: EditorCommand = switch action {
        case .insertTone: .generateTone
        case .insertNoise: .generateNoise
        case .replaceTone: .replaceSelectionWithTone
        case .replaceNoise: .replaceSelectionWithNoise
        }
        editor.perform(command)
        #expect(editor.navigation.dialog == .generator(action))
        let previewFolder = ProcessInfo.processInfo.environment["AUDIT_SETTINGS_PREVIEWS"]
        if previewFolder != nil {
            var values = SignalGeneratorValues(action.isTone ? .tone : .noise, defaults: editor.defaults)
            if action.isTone {
                values[.wave] = ToneGenerator.Wave.harmonics.rawValue
                values[.sweep] = ToneGenerator.Sweep.logarithmic.rawValue
            } else { values[.color] = NoiseGenerator.Color.spectrum.rawValue }
            values.save(in: editor.defaults)
        }
        let player = SilentPlayback()
        let sheet = GeneratorSheet(session: editor, action: action, previewPlayer: player)
        let controller = ShortcutSurface.hosting(sheet)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(controller.view.fittingSize)
        controller.view.layoutSubtreeIfNeeded()
        if let previewFolder {
            let view = controller.view
            for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                view.layoutSubtreeIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(filePath: previewFolder).appending(path: "\(action.rawValue)-\(label).png"))
            }
        }
        let actions = InterfaceShortcuts.shared.controls(in: window)
        let preview = try #require(actions.first { $0.target.controlName == "processing.preview" })
        try #require(preview.perform())
        let deadline = ContinuousClock.now + .seconds(5)
        while !player.isRunning && ContinuousClock.now < deadline { await Task.yield() }
        try #require(player.isRunning)
        #expect(editor.waveformRevision == 0)
        let label = action.replacesSelection ? "Replace" : "Insert"
        let apply = try #require(actions.first { $0.target.title.contains(label + " — Activate") })
        #expect(apply.perform())
        try await finish(editor)
        #expect(editor.waveformRevision == 1)
        #expect(!player.isRunning)
        #expect(editor.clip.frameCount == (action.replacesSelection ? 64 : 8_064))
        // An empty random seed should reuse this sheet's preview on Apply.
        #expect(editor.clip.interleaved(editor.selection) == player.clip.interleaved(0..<player.clip.frameCount))
        #expect(editor.selection == (action.replacesSelection ? 8..<32 : 0..<8_000))
    }

    @MainActor private func finish(_ editor: EditorSession) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.isBusy && ContinuousClock.now < deadline { await Task.yield() }
        try #require(!editor.isBusy)
    }
}
