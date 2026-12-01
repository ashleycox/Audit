import AVFAudio
import Speech
import Testing
@testable import AUdit

struct SpeechPCMInputTests {
    @Test(arguments: [16_000, 48_000])
    func legacyRecognitionWritesOnlyTheMonoInt16WAVIncludingItsTail(inputRate: Int) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Speech.wav")
        // Choose a length that ends partway through a conversion block and put distinct samples at the end.
        // This checks that downsampling preserves the final frames for both rates.
        let outputFrames = 132_017
        let ratio = inputRate / 16_000
        var right = [Float](repeating: 0.25, count: outputFrames * ratio)
        for index in (right.count - 512 * ratio)..<right.count { right[index] = -0.5 }
        let source = try AudioClip(samples: [Array(repeating: 0, count: right.count), right], sampleRate: Double(inputRate))
        let metrics = AudioWorkMetrics()
        try AudioWorkMetrics.$current.withValue(metrics) { try SpeechAudio.writeRecognitionWAV(source, to: url) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["Speech.wav"])
        #expect(metrics.counts.scratchPCMBytes == outputFrames * 2)
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        #expect(file.fileFormat.commonFormat == .pcmFormatInt16 && file.fileFormat.sampleRate == 16_000)
        #expect(file.fileFormat.channelCount == 1 && file.length == outputFrames)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 128))
        file.framePosition = 256
        try file.read(into: buffer)
        let samples = try #require(buffer.int16ChannelData?[0])
        let positive = Int(samples[64])
        file.framePosition = file.length - 128
        try file.read(into: buffer)
        #expect(buffer.frameLength == 128 && positive > 0)
        #expect(abs(Int(samples[64]) + 2 * positive) <= 2)
    }

    @Test(.enabled("Uses an installed US English speech model") {
        let environment = ProcessInfo.processInfo.environment
        guard environment["AUDIT_REQUIRE_BACKGROUND_HOST"] != "1" || environment["AUDIT_TEST_INSTALLED_SPEECH"] == "1" else { return false }
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) else { return false }
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    })
    @MainActor func transcribesSynthesizedSpeechUsingInstalledModel() async throws {
        let voice = AVSpeechSynthesisVoice(language: "en-US")?.identifier ?? ""
        let clip = try await SpeechAudio.synthesize("The quick brown fox jumps over the lazy dog.", voiceID: voice,
                                                   rate: AVSpeechUtteranceDefaultSpeechRate)
        let words = try await SpeechAudio.transcribe(clip, locale: Locale(identifier: "en_US")).lowercased()
        #expect(words.contains("fox") && words.contains("dog"))
    }

    @Test func conversionDeliversAllFramesInBoundedBlocksIncludingTheTail() throws {
        let frames = 24_611
        var right = [Float](repeating: 0.25, count: frames)
        right[frames - 1] = -0.5
        let clip = try AudioClip(samples: [Array(repeating: 0, count: frames), right], sampleRate: 16_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let reader = try ConvertedPCMReader(clip: clip, format: format)
        let output = try reader.makeBuffer()
        var count = 0
        var peaks: [Float] = []
        while try reader.read(into: output) {
            #expect(output.frameLength <= 8_192)
            let samples = try #require(output.floatChannelData?[0])
            peaks.append(samples[Int(output.frameLength) - 1])
            count += Int(output.frameLength)
        }
        #expect(count == frames)
        #expect(peaks.count == 4)
        #expect(peaks[0] > 0 && peaks[3] < 0)
    }

    @Test func cancelledSpeechInputStopsBeforeConvertingAnotherBuffer() async throws {
        let clip = try AudioClip.silence(frames: 480_000, sampleRate: 48_000, channels: 2)
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let stream = try SpeechPCMInput(clip: clip, format: format)
        #expect(try await stream.next() != nil)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await stream.next()
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }
}
