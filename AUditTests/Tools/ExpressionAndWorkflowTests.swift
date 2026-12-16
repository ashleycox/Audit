import AVFAudio
import SwiftUI
import Foundation
import Testing
@testable import AUdit

struct ExpressionAndWorkflowTests {
    @Test func expressionPrecedenceAndSelectionTime() async throws {
        let clip = try AudioClip(samples: [[0.25, 0, -0.5], [1, 0, 0.25]], sampleRate: 8)
        // The exponent and sign terms cancel with the required precedence. The time terms leave the selection
        // origin, making the expected output twice each original sample plus that offset.
        let parser = try AudioExpression("wave(n)*2 + t - n*T + 2^3^2 - 512 - 2^2 + 4")
        let result = try await parser.render(clip, constants: .init(), timeOrigin: 0.5)
        #expect(result.interleaved(0..<3) == [1, 2.5, 0.5, 0.5, -0.5, 1])
        #expect(try await AudioExpression("1e-1+N+ch").render(clip, constants: .init()).interleaved(0..<1) == [4.1, 5.1])
    }

    @Test func recursiveIndexAndSecondSourceAcrossBlockBoundary() async throws {
        let sound = try AudioClip.silence(frames: 8200, sampleRate: 48_000, channels: 1)
        let source = try AudioClip(samples: [[0.125]], sampleRate: 48_000)
        let expression = try AudioExpression("wave1(n-1)+wave2(n)+wave(999999999999)")
        let result = try await expression.render(sound, constants: .init(), sources: [2: source], destinationID: 1)
        #expect(result.frameCount == sound.frameCount)
        #expect(result.interleaved(0..<8200).allSatisfy { $0 == 0.125 })
        #expect(sound.interleaved(8199..<8200) == [0])
        await #expect(throws: ToolFailure.self) { try await expression.render(sound, constants: .init()) }
    }

    @Test func malformedOrUnboundedExpressionIsRejected() async throws {
        for invalid in ["", "1+", "10abc", "sqrt()", "sin(1", "power(4)", "pi 2", "1e-",
                        String(repeating: "(", count: 70) + "n" + String(repeating: ")", count: 70)] {
            #expect(throws: ToolFailure.self) { try AudioExpression(invalid) }
        }
        let sound = try AudioClip(samples: [[1]], sampleRate: 8)
        await #expect(throws: ToolFailure.self) { try await AudioExpression("1/0").render(sound, constants: .init()) }
        await #expect(throws: ToolFailure.self) { try await AudioExpression("sqrt(-1)").render(sound, constants: .init()) }
        #expect(try await AudioExpression("n").render(.empty, constants: .init()).frameCount == 0)
    }

    @Test func batchRecipeRunsThroughCLIWithRecursiveInputsAndConditions() async throws {
        let files = FileManager.default, root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let input = root.appending(path: "Input"), nested = input.appending(path: "Nested"), out = root.appending(path: "Output")
        try files.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: out, withIntermediateDirectories: true)
        let source = try AudioClip(samples: [[0.125, 0.25, 0.5, 0.75]], sampleRate: 8_000)
        try AudioFiles.write(source, to: nested.appending(path: "Mono.wav"))
        let stereo = try AudioClip(samples: [[0.5], [0.25]], sampleRate: 8_000)
        try AudioFiles.write(stereo, to: input.appending(path: "Stereo.wav"))
        try files.createSymbolicLink(at: nested.appending(path: "Loop"), withDestinationURL: input)
        try Data([0]).write(to: nested.appending(path: "Other.txt"))
        #expect(try await BatchInputs.files(in: input, recursive: false).count == 1)
        let preset = root.appending(path: "Recipe.json")
        let steps = [BatchStep(effect: .logic(.skipShort), values: ["seconds": 0.0002]),
                     BatchStep(effect: .logic(.nextStereo)), BatchStep(effect: .waveform(.invert)),
                     BatchStep(effect: .edit(.delete), values: ["start": 1 / 8000, "seconds": 1 / 8000]),
                     BatchStep(effect: .edit(.append), values: ["seconds": 1 / 8000])]
        try await BatchRecipe(encoding: .wave, steps: steps).write(preset)
        let status = await SoundBatchCommandLine.run(["--recipe", preset.path, "--output", out.path, "--recursive", input.path, nested.path]) { _ in }
        #expect(status == 0)
        #expect(try files.contentsOfDirectory(atPath: out.path) == ["Mono.wav"])
        let result = try AudioFiles.read(out.appending(path: "Mono.wav"))
        #expect(result.interleaved(0..<4) == [0.125, 0.5, 0.75, 0])
        #expect(try AudioFiles.read(nested.appending(path: "Mono.wav")).interleaved(0..<4) == [0.125, 0.25, 0.5, 0.75])
    }

    /// An input can disappear between choosing files and running the job.
    /// Keep the documented input-failure status and still deliver the other
    /// recordings. The missing item must not prevent output for later paths.
    @Test func aMissingBatchInputDoesNotDiscardTheRestOfTheJob() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let files = FileManager.default
        let output = root.appending(path: "Output", directoryHint: .isDirectory)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let recipe = root.appending(path: "Invert.json")
        try await BatchRecipe(encoding: .wave, steps: [.init(effect: .waveform(.invert))]).write(recipe)
        let source = root.appending(path: "Second take.wav")
        let clip = try AudioClip(samples: [[0.125, -0.5]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: source)
        let missing = root.appending(path: "First take.wav")
        let status = await SoundBatchCommandLine.run([
            "--recipe", recipe.path, "--output", output.path, missing.path, source.path
        ]) { _ in }
        try #require(status == 1)
        #expect(try files.contentsOfDirectory(atPath: output.path) == [source.lastPathComponent])
        let result = try AudioFiles.read(output.appending(path: source.lastPathComponent))
        #expect(result.frameCount == 2)
        #expect(result.samples(channel: 0, in: 0..<2) == [-0.125, 0.5])
    }

    @Test func installedVoiceGeneratesAudiblePCM() async throws {
        let clip = try await SpeechAudio.synthesize("Audio test.", voiceID: TestSpeechVoices.englishID,
                                                   rate: AVSpeechUtteranceDefaultSpeechRate)
        #expect(clip.frameCount > 0)
        #expect(try await SoundAnalysis.statistics(clip, range: 0..<clip.frameCount).contains { $0.peak > 0.001 })
    }

    @Test func cancellingExpressionAndBatchLeavesInputsUntouched() async throws {
        let source = try AudioClip.silence(frames: 100_000, sampleRate: 48_000, channels: 2)
        let job = Task { try await AudioExpression("sin(2*pi*440*t)").render(source, constants: .init()) }
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(source.interleaved(0..<2) == [0, 0, 0, 0])

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appending(path: "Source.wav")
        try AudioFiles.write(source, to: input, encoding: .wave)
        let original = try Data(contentsOf: input)
        let batch = Task { try await SoundFileTools.batch(input: input, folder: folder, encoding: .wave, steps: [], clipboard: nil) }
        batch.cancel()
        await #expect(throws: CancellationError.self) { try await batch.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Source.wav"])
        #expect(try Data(contentsOf: input) == original)
    }

    @Test func invalidRecipesAbortAndEmptySpeechRequiresNoPermission() async throws {
        #expect(throws: ToolFailure.self) { try BatchRecipe.validateOrder([.init(effect: .logic(.nextMono))]) }
        #expect(throws: ToolFailure.self) { try BatchRecipe.validateOrder([.init(effect: .logic(.nextMono)), .init(effect: .logic(.skipShort))]) }
        #expect(throws: AudioEditError.self) { try BatchStep(effect: .edit(.delete), values: ["seconds": -1]).validate() }
        #expect(await SoundBatchCommandLine.run(["--help"]) { _ in } == 0)
        #expect(await SoundBatchCommandLine.run(["--unknown"]) { _ in } == 2)
        await #expect(throws: ToolFailure.self) { try await SpeechAudio.transcribe(.empty, locale: .current) }
        #expect(RemoteSound.address(" https://example.org/file.ogg ")?.pathExtension == "ogg")
        #expect(RemoteSound.address("file:///tmp/recording.wav") == nil)
        #expect(RemoteSound.address("https:///missing-host") == nil)
    }
}

extension ExpressionAndWorkflowTests {
    @MainActor @Test func batchRehearsalAndRetryLeaveSuccessfulOutputsAndInputsAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func make(_ name: String, count: Int) throws -> URL {
            let url = root.appending(path: name + "/Music.wav")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let samples = (0..<count).map { Float(sin(0.2 * Double($0) + sin(0.1 * Double($0))) * 0.5) }
            try AudioFiles.write(AudioClip(samples: [samples], sampleRate: 8000), to: url, encoding: .wave)
            return url
        }
        let files = try [make("First", count: 1000), make("Second", count: 1000), make("Short", count: 8)]
        let originals = try files.map { try Data(contentsOf: $0) }
        let steps = [BatchStep(effect: .logic(.skipShort), values: ["seconds": 0.1]),
                     BatchStep(effect: .waveform(.invert))]
        let review = BatchReview(inputs: files.map { QueuedAudio(url: $0) }, directory: root, steps: steps,
                                 settings: EncoderSettings(encoding: .wave), clipboard: nil)
        let run = BatchRun(review: review)
        run.start(.prepare)
        await run.task?.value
        #expect(run.ready == 2 && run.review.items[2].state == .skipped)
        let one = try #require(run.review.items[0].destination)
        let two = try #require(run.review.items[1].destination)
        #expect(one != two && run.review.items[1].renamed)
        run.start(.rehearse)
        await run.task?.value
        #expect(run.review.items[0].state == .rehearsed && !FileManager.default.fileExists(atPath: one.path))
        let existing = Data("reserved".utf8)
        try existing.write(to: two)
        run.start(.deliver)
        await run.task?.value
        #expect(run.remaining == 1 && run.review.items[1].state == .failed)
        let successful = try AudioFiles.WrittenFileIdentity(at: one)
        run.start(.prepare)
        await run.task?.value
        #expect(run.ready == 1 && run.review.items[1].destination != two)
        run.start(.deliver)
        await run.task?.value
        #expect(run.remaining == 0)
        #expect(try AudioFiles.WrittenFileIdentity(at: one) == successful)
        #expect(try Data(contentsOf: two) == existing)
        for (i, source) in files.enumerated() { #expect(try Data(contentsOf: source) == originals[i]) }
    }

    @MainActor @Test func reviewSeparatesCheckedAndSkippedFiles() throws {
        let root = URL(filePath: "/Music")
        let files = ["Intro", "Verse", "Outro"].map { QueuedAudio(url: root.appending(path: $0 + ".wav")) }
        var settings = EncoderSettings(encoding: .flac)
        settings.sampleRate = 44_100
        var review = BatchReview(inputs: files, directory: root.appending(path: "Concert"),
                                 steps: [.init(effect: .logic(.skipShort)), .init(effect: .waveform(.invert))],
                                 settings: settings, clipboard: nil)
        for i in files.indices {
            if i == 2 { review.items[i].finish(.skipped, "Shorter than 1 second"); continue }
            review.items[i].destination = review.directory.appending(path: i == 0 ? "Intro (2).flac" : "Verse.flac")
            review.items[i].conversion = "48,000 Hz, 2 ch → 44,100 Hz, 2 ch"
            review.items[i].renamed = i == 0
            review.items[i].finish(.ready, i == 0 ? "Numbered to avoid a collision · Intro (2).flac" : "Verse.flac")
        }
        let run = BatchRun(review: review)
        try inspectEditSheet(BatchReviewView(run: run, job: ToolWork()), "batch-review", 720, 525)
        #expect(run.ready == 2 && run.remaining == 2)
    }
}

extension ExpressionAndWorkflowTests {
    @Test @MainActor func aBatchStepCannotApplyAnUnfinishedGainValue() async throws {
        var result: BatchStep?
        let step = BatchStep(effect: .waveform(.gain), values: ["value": -3])
        let sheet = BatchStepView(step: step) { result = $0 }.shortcutScope("Batch Step")
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(sheet))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 440, height: 250))
        let router = InterfaceShortcuts.shared
        func control(_ name: String) throws -> InterfaceShortcuts.Action {
            panel.contentView?.layoutSubtreeIfNeeded()
            let actions = router.visibleControls(in: panel)
            return try #require(actions.first { $0.target.controlName == name && ($0.target.title.hasSuffix("— Focus") || $0.target.title.hasSuffix("— Activate")) }, "\(actions.map(\.target.title))")
        }
        let focus = try control("batch.parameter.value")
        try #require(focus.perform())
        let field = try #require(panel.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("-", replacementRange: field.selectedRange())
        await Task.yield()
        let disabled = try control("Apply")
        #expect(!disabled.enabled)
        #expect(result == nil)
        try captureQualityWindow(panel, name: "batch-step-invalid", appearance: .darkAqua)
        let reset = try control("processing.reset.value")
        try #require(reset.enabled && reset.perform())
        await Task.yield()
        try captureQualityWindow(panel, name: "batch-step", appearance: .aqua)
        let apply = try control("Apply")
        try #require(apply.enabled && apply.perform())
        #expect(result?.values["value"] == step.effect.parameters.first?.initial)
    }

    @Test @MainActor func theEvaluatorChecksTheFormulaBeforePreviewOrCreation() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = ExpressionToolView(editor: nil, job: ToolWork()).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        window.title = "Expression Evaluator"
        defer { window.close() }
        window.setContentSize(.init(width: 570, height: 695))
        window.contentView?.layoutSubtreeIfNeeded()
        let router = InterfaceShortcuts.shared
        let actions = router.visibleControls(in: window)
        try captureQualityWindow(window, name: "expression-evaluator", appearance: .aqua)
        let formula = try #require(actions.first { $0.target.controlName == "Formula" && $0.target.title.hasSuffix("— Focus") }, "\(actions.map(\.target.title))")
        try #require(formula.perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("sin(", replacementRange: field.selectedRange())
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = router.visibleControls(in: window)
        for name in ["Preview", "Create Sound"] {
            #expect(controls.contains { $0.target.controlName == name && !$0.enabled })
        }
        window.setContentSize(.init(width: 360, height: 484))
        try captureQualityWindow(window, name: "expression-evaluator-invalid", appearance: .darkAqua)
    }
}
