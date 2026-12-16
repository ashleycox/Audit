import AVFAudio
import CoreMedia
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

    @Test func synthesizedSpeechReachesTheAnalyzerInFull() async throws {
        let voice = await TestSpeechVoices.englishID
        let clip = try await SpeechAudio.synthesize("The quick brown fox jumps over the lazy dog.",
                                                   voiceID: voice, rate: AVSpeechUtteranceDefaultSpeechRate)
        // Every Mac can exercise the recognizer's actual input stream. Check
        // the converted duration including the final, partially filled buffer.
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                channels: 1, interleaved: true))
        let stream = try SpeechPCMInput(clip: clip, format: format)
        var frames = 0
        while let input = try await stream.next() {
            let count: Int
            if #available(macOS 27, *) {
                #expect(input.bufferFormat == format)
                count = Int((input.bufferDuration.seconds * format.sampleRate).rounded())
            } else {
                #expect(input.buffer.format == format)
                count = Int(input.buffer.frameLength)
            }
            try #require((1...8192).contains(count))
            frames += count
        }
        let expected = Double(clip.frameCount) * format.sampleRate / clip.sampleRate
        #expect(frames > 8192)
        #expect(abs(Double(frames) - expected) <= 1)
    }

    enum TranscriptSource: Sendable {
        case generatedResults
        case installedRecognizer(Locale)

        /// Report the installed recognizer as a separate case when available.
        /// Discovery must never request a model download or microphone access.
        static var available: [Self] {
            get async {
                var cases: [Self] = [.generatedResults]
                if await !TestSpeechVoices.englishID.isEmpty, SpeechTranscriber.isAvailable,
                   let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) {
                    let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                                   reportingOptions: [.alternativeTranscriptions],
                                                   attributeOptions: [.audioTimeRange, .transcriptionConfidence])
                    if await AssetInventory.status(forModules: [module]) == .installed {
                        cases.append(.installedRecognizer(locale))
                    }
                }
                return cases
            }
        }
    }

    @Test(arguments: await TranscriptSource.available)
    func transcriptIncludesEarlyAndLateWords(source: TranscriptSource) async throws {
        let text: String
        switch source {
        case .generatedResults:
            // Simulate two final results in a selection starting 800 frames
            // into a recording. Include a trailing partial second of padding.
            let clip = try AudioClip.silence(frames: 48_000, sampleRate: 16_000, channels: 1)
            let clock = try AnalysisFrameClock(clip: clip, range: 800..<40_800)
            func result(_ words: String, start: Int64) throws -> AudioLandmark {
                let time = CMTimeRange(start: CMTime(value: start, timescale: 1), duration: CMTime(value: 1, timescale: 1))
                var phrase = AttributedString(words)
                phrase.audioTimeRange = time
                phrase.transcriptionConfidence = 0.875
                return try #require(SpeechLandmarks.landmark(phrase, time: time, alternatives: [],
                                                            locale: Locale(identifier: "en_US"), clock: clock))
            }
            let rows = try [result(" The quick brown fox", start: 0), result(" jumps over the lazy dog.\n", start: 2)]
            #expect(rows.map(\.range) == [800..<16_800, 32_800..<40_800])
            #expect(rows.flatMap(\.words).map(\.range) == rows.map(\.range))
            #expect(rows.allSatisfy { $0.confidence == 0.875 })
            text = SpeechAudio.transcript(from: rows)
            #expect(text == "The quick brown fox jumps over the lazy dog.")
        case .installedRecognizer(let locale):
            let clip = try await SpeechAudio.synthesize("The quick brown fox jumps over the lazy dog.",
                                                       voiceID: TestSpeechVoices.englishID, rate: AVSpeechUtteranceDefaultSpeechRate)
            text = try await SpeechAudio.transcribe(clip, locale: locale)
        }
        #expect(text.lowercased().contains("fox") && text.lowercased().contains("dog"))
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
