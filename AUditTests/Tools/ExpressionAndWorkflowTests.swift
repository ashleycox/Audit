import AVFAudio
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

    @Test(.enabled(if: AVSpeechSynthesisVoice(language: "en-US") != nil))
    @MainActor func installedVoiceGeneratesAudiblePCM() async throws {
        let clip = try await SpeechAudio.synthesize("Audio test.", voiceID: AVSpeechSynthesisVoice(language: "en-US")?.identifier ?? "",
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
