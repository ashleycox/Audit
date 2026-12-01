import AVFAudio
import Testing
@testable import AUdit

struct SpeechGeneratorAudioTests {
    private static let systemVoices = Task {
        await withCheckedContinuation { (result: CheckedContinuation<[AVSpeechSynthesisVoice], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                result.resume(returning: AVSpeechSynthesisVoice.speechVoices())
            }
        }
    }

    private static var englishVoice: AVSpeechSynthesisVoice? {
        get async {
            let english = await systemVoices.value.filter { $0.language == "en-US" }
            return english.first { $0.name == "Samantha" } ?? english.first
        }
    }

    @Test func voiceMenuIncludesEveryVoiceTheSystemExposes() async {
        // Derive the required voice IDs from the running system. Installed voices vary, so the test checks
        // inclusion and deduplication without requiring any specific optional voice.
        let installed = Set(await Self.systemVoices.value.map(\.identifier))
        let menu = await SpeechVoiceCatalog.available()
        #expect(installed.isSubset(of: Set(menu.map(\.id))))
        #expect(Set(menu.map(\.id)).count == menu.count)
        #expect(menu.allSatisfy { !$0.label.isEmpty })
        for option in menu where option.id.hasPrefix("appkit:") && option.id.hasSuffix(".premium") {
            #expect(option.label.hasSuffix(" · Premium"))
            #expect(!option.label.contains("((null))"))
        }
    }

    @Test(.enabled { await systemVoices.value.contains { $0.identifier.hasPrefix("com.apple.siri.") } })
    func exposedSiriVoiceProducesAudio() async throws {
        let voice = try #require(await Self.systemVoices.value.first { $0.identifier.hasPrefix("com.apple.siri.") })
        let result = try await SpeechAudio.synthesize("Test.", voiceID: voice.identifier, rate: 0.5)
        #expect(result.interleaved(0..<result.frameCount).contains { abs($0) > 0.001 })
    }

    @Test(arguments: [(Float.nan, Float(1), Float(1)), (0.5, 0.49, 1), (0.5, 2.01, 1), (0.5, 1, 1.01)])
    func invalidUtteranceParameterCannotStartRendering(rate: Float, pitch: Float, volume: Float) async {
        await #expect(throws: AudioEditError.self) {
            try await SpeechAudio.synthesize("Test", voiceID: "", rate: rate, pitch: pitch, volume: volume)
        }
    }

    @Test func unavailableVoiceReportsFailure() async {
        await #expect(throws: ToolFailure.self) {
            try await SpeechAudio.synthesize("Test", voiceID: "unavailable.test.voice", rate: 0.5)
        }
    }

    @Test(.enabled { await englishVoice != nil })
    func zeroVolumeProducesSilentNonemptyAudio() async throws {
        let voice = try #require(await Self.englishVoice)
        let result = try await SpeechAudio.synthesize("Volume test.", voiceID: voice.identifier, rate: 0.6, pitch: 1.1, volume: 0)
        #expect(result.frameCount > 0)
        #expect(result.interleaved(0..<result.frameCount).allSatisfy { $0 == 0 })
    }

    @Test(.enabled { await englishVoice != nil })
    func longTextKeepsSpeechAfterTheFirstUtterance() async throws {
        let voice = try #require(await Self.englishVoice)
        let first = try await SpeechAudio.synthesize("One.", voiceID: voice.identifier, rate: 0.5)
        let text = "One." + String(repeating: " ", count: 5_000) + "Another sentence."
        let result = try await SpeechAudio.synthesize(text, voiceID: voice.identifier, rate: 0.5)
        try #require(result.frameCount > first.frameCount)
        #expect(result.interleaved(first.frameCount..<result.frameCount).contains { abs($0) > 0.001 })
    }

    @Test func legacySpeechCommandSyntaxIsAlwaysTreatedAsText() {
        #expect(AppKitSpeechAudio.plainUtterance("one [[slnc 5000]] two"[...]) == "one [ [slnc 5000]] two")
        #expect(AppKitSpeechAudio.plainUtterance("[[[volm 0]]]"[...]) == "[ [ [volm 0]]]")
    }

    @Test func missingAppKitVoiceCannotSubstituteAnotherVoice() async {
        #expect(SpeechVoiceCatalog.name(for: "appkit:unavailable.test.voice") == nil)
        await #expect(throws: (any Error).self) {
            try await SpeechAudio.synthesize("Test", voiceID: "appkit:unavailable.test.voice", rate: 0.5)
        }
    }

    private static var additionalVoices: [SpeechVoiceChoice] {
        get async { await SpeechVoiceCatalog.available().filter { SpeechVoiceCatalog.appKitIdentifier($0.id) != nil } }
    }

    @Test(.enabled { await !additionalVoices.isEmpty })
    func additionalAppKitVoicesProduceAudiblePCM() async throws {
        for voice in await Self.additionalVoices {
            #expect(SpeechVoiceCatalog.name(for: voice.id)?.isEmpty == false)
            let clip = try await SpeechAudio.synthesize("Testing one two.", voiceID: voice.id, rate: 0.6,
                                                        pitch: 1.2, volume: 0.75)
            #expect(clip.frameCount > 0)
            #expect(clip.interleaved(0..<clip.frameCount).contains { abs($0) > 0.001 })
        }
    }

    @Test(.enabled { await !additionalVoices.isEmpty })
    func zeroVolumeMutesAnAppKitVoice() async throws {
        let voice = try #require(await Self.additionalVoices.first)
        let clip = try await SpeechAudio.synthesize("Test", voiceID: voice.id, rate: 0.5, volume: 0)
        #expect(clip.frameCount > 0)
        #expect(clip.interleaved(0..<clip.frameCount).allSatisfy { $0 == 0 })
    }

    @Test(.enabled { await !additionalVoices.isEmpty })
    @MainActor func cancellingAppKitRenderingFinishesOnceAndRejectsLaterPassages() async throws {
        let voice = try #require(await Self.additionalVoices.first)
        let rawID = try #require(SpeechVoiceCatalog.appKitIdentifier(voice.id))
        let renderer = try AppKitSpeechVoice(identifier: rawID, rateFactor: 1)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let error: NSError? = await withCheckedContinuation { continuation in
            renderer.write("Stop after this passage.", to: url) { error in
                continuation.resume(returning: error as NSError?)
            }
            renderer.cancel()
        }
        #expect(error?.code == NSUserCancelledError)
        do {
            try await renderer.write("Next passage.", to: url)
            Issue.record("A cancelled voice started another passage.")
        } catch {
            #expect((error as NSError).code == NSUserCancelledError)
        }
    }

    @Test func cancelledRenderReturnsCancellation() async {
        let render = Task {
            try await SpeechAudio.synthesize(String(repeating: "Test. ", count: 8_000), voiceID: "", rate: 0.5)
        }
        render.cancel()
        await #expect(throws: CancellationError.self) { try await render.value }
    }
}
