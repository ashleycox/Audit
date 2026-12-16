import AVFAudio
import Testing
@testable import AUdit

/// Voice discovery can block on the system registry. Keep that call off
/// Swift's cooperative executor, even when a test runs on the main actor.
enum TestSpeechVoices {
    static let available = Task {
        await withCheckedContinuation { (result: CheckedContinuation<[AVSpeechSynthesisVoice], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                result.resume(returning: AVSpeechSynthesisVoice.speechVoices())
            }
        }
    }

    // Prefer a standard English voice for the English phrases. The empty
    // identifier asks the synthesizer for its default in other locales.
    static var englishID: String {
        get async {
            let english = await available.value.filter { $0.language == "en-US" }
            return (english.first { $0.name == "Samantha" } ?? english.first)?.identifier ?? ""
        }
    }
}

struct SpeechGeneratorAudioTests {
    @Test func voiceMenuIncludesEveryVoiceTheSystemExposes() async {
        // Derive the required voice IDs from the running system. Installed voices vary, so the test checks
        // inclusion and deduplication without requiring any specific optional voice.
        let installed = Set(await TestSpeechVoices.available.value.map(\.identifier))
        let menu = await SpeechVoiceCatalog.available()
        #expect(installed.isSubset(of: Set(menu.map(\.id))))
        #expect(Set(menu.map(\.id)).count == menu.count)
        #expect(menu.allSatisfy { !$0.label.isEmpty })
        for option in menu where option.id.hasPrefix("appkit:") && option.id.hasSuffix(".premium") {
            #expect(option.label.hasSuffix(" · Premium"))
            #expect(!option.label.contains("((null))"))
        }
    }

    @Test func defaultAndExposedSiriVoicesProduceAudio() async throws {
        // An empty identifier selects the system voice. Also exercise the
        // Siri provider on systems that make it available to other apps.
        var identifiers = [""]
        if let siri = await TestSpeechVoices.available.value.first(where: { $0.identifier.hasPrefix("com.apple.siri.") }) {
            identifiers.append(siri.identifier)
        }
        for identifier in identifiers {
            let result = try await SpeechAudio.synthesize("Test.", voiceID: identifier, rate: 0.5)
            #expect(result.interleaved(0..<result.frameCount).contains { abs($0) > 0.001 })
        }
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

    @Test func zeroVolumeProducesSilentNonemptyAudio() async throws {
        let result = try await SpeechAudio.synthesize("Volume test.", voiceID: TestSpeechVoices.englishID, rate: 0.6, pitch: 1.1, volume: 0)
        #expect(result.frameCount > 0)
        #expect(result.interleaved(0..<result.frameCount).allSatisfy { $0 == 0 })
    }

    @Test func longTextKeepsSpeechAfterTheFirstUtterance() async throws {
        let voice = await TestSpeechVoices.englishID
        let first = try await SpeechAudio.synthesize("One.", voiceID: voice, rate: 0.5)
        let text = "One." + String(repeating: " ", count: 5_000) + "Another sentence."
        let result = try await SpeechAudio.synthesize(text, voiceID: voice, rate: 0.5)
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

    /// The menu deduplicates voices shared by the two speech engines. Exercise
    /// AppKit even on a stock system where no voice appears exclusively there.
    private static func appKitVoiceID() async throws -> String {
        let available = await withCheckedContinuation { (result: CheckedContinuation<[String], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                result.resume(returning: AUditAppKitVoiceIdentifiers())
            }
        }
        let english = await TestSpeechVoices.englishID
        return try #require(available.first { $0 == english } ?? available.first { $0.hasPrefix("com.apple.") })
    }

    @Test func appKitVoicesProduceAudiblePCM() async throws {
        let standard = try await Self.appKitVoiceID()
        var identifiers = ["appkit:" + standard]
        for voice in await SpeechVoiceCatalog.available() {
            guard let rawID = SpeechVoiceCatalog.appKitIdentifier(voice.id) else { continue }
            #expect(SpeechVoiceCatalog.name(for: voice.id)?.isEmpty == false)
            if rawID != standard { identifiers.append(voice.id) }
        }
        for voice in identifiers {
            let clip = try await SpeechAudio.synthesize("Testing one two.", voiceID: voice, rate: 0.6,
                                                       pitch: 1.2, volume: 0.75)
            #expect(clip.frameCount > 0)
            #expect(clip.interleaved(0..<clip.frameCount).contains { abs($0) > 0.001 })
        }
    }

    @Test func zeroVolumeMutesAnAppKitVoice() async throws {
        let voice = try await Self.appKitVoiceID()
        let clip = try await SpeechAudio.synthesize("Test", voiceID: "appkit:" + voice, rate: 0.5, volume: 0)
        #expect(clip.frameCount > 0)
        #expect(clip.interleaved(0..<clip.frameCount).allSatisfy { $0 == 0 })
    }

    @Test @MainActor func cancellingAppKitRenderingFinishesOnceAndRejectsLaterPassages() async throws {
        let rawID = try await Self.appKitVoiceID()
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
