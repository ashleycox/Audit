import AVFAudio
import SoundAnalysis
import Speech
import Synchronization

/// One capture producer and one background consumer. Only accepted take frames are copied.
final class RecordingCaptionFeed: Sendable {
    let history: RecordingHistoryLog
    let ring: LiveVSTRing
    let firstChannel: Int
    let channelCount: Int
    let rate: Double
    let ended = Atomic(false)
    let overrun = Atomic(false)
    private let message = Mutex("Preparing live captions…")
    private let sound = Mutex("")
    var text: String { [message.withLock { $0 }, sound.withLock { $0 }].filter { !$0.isEmpty }.joined(separator: "\n") }
    func report(_ value: String) { message.withLock { $0 = value } }
    func reportSound(_ value: String) { sound.withLock { $0 = value } }

    init(rate: Double, firstChannel: Int, channelCount: Int, source: String = "Recording input", historySeconds: Double = 0) {
        history = RecordingHistoryLog(source: source, channels: firstChannel..<(firstChannel + channelCount), rate: rate)
        self.rate = rate
        self.firstChannel = firstChannel
        self.channelCount = channelCount
        ring = LiveVSTRing(capacity: max(16_384, Int(min(768_000, rate)) * (3 + Int(historySeconds.rounded(.up)))))
    }

    func receive(_ samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard frames > 0, firstChannel >= 0, channelCount > 0, firstChannel <= channels - channelCount else { return }
        guard !ended.load(ordering: .relaxed), !overrun.load(ordering: .relaxed) else { return }
        // Stop queuing caption input after an overrun. Joining new frames to an incomplete stream
        // would silently shift recognition timestamps.
        if ring.pushMono(samples, frames: frames, stride: channels, first: firstChannel, count: channelCount) < frames {
            overrun.store(true, ordering: .releasing)
        }
    }

    @concurrent func recognize(locale: Locale, soundConfidence: Double) async {
        defer { ended.store(true, ordering: .releasing) }
        do {
            let module: SpeechTranscriber
            let format: AVAudioFormat
            do {
                (module, format) = try await speechConfiguration(locale)
            } catch {
                report(error.localizedDescription)
                history.failure(error.localizedDescription)
                guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false) else {
                    throw AudioEditError.invalidFormat
                }
                let input = try LiveCaptionInput(feed: self, output: format, soundConfidence: soundConfidence)
                while try await input.next() != nil {}
                return
            }
            let input = try LiveCaptionInput(feed: self, output: format, soundConfidence: soundConfidence)
            let analyzer = SpeechAnalyzer(modules: [module])
            let buffers = AsyncThrowingStream(unfolding: { try await input.next() })
            report("Listening for speech…")
            try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        if let last = try await analyzer.analyzeSequence(buffers) {
                            try await analyzer.finalizeAndFinish(through: last)
                        } else { await analyzer.cancelAndFinishNow() }
                    }
                    group.addTask {
                        for try await result in module.results {
                            try Task.checkCancellation()
                            let words = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !words.isEmpty {
                                self.history.caption(words, time: result.range, final: result.isFinal)
                                self.report(result.isFinal ? words : "Draft · " + words)
                            }
                        }
                    }
                    do { while let _ = try await group.next() {} }
                    catch { group.cancelAll(); await analyzer.cancelAndFinishNow(); throw error }
                }
            } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
        } catch {
            if !Task.isCancelled { report(error.localizedDescription); history.failure(error.localizedDescription) }
        }
    }
    private func speechConfiguration(_ locale: Locale) async throws -> (SpeechTranscriber, AVAudioFormat) {
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw ToolFailure.problem("Live speech captions are unavailable for this language on this Mac.")
        }
        let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw ToolFailure.problem("Install this speech language using Transcribe Audio for live speech captions.")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw AudioEditError.invalidFormat }
        return (module, format)
    }

}

private final class LiveSoundObserver: NSObject, SNResultsObserving, Sendable {
    let feed: RecordingCaptionFeed
    let confidence: Double

    let completion: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation

    init(feed: RecordingCaptionFeed, confidence: Double) {
        self.feed = feed
        self.confidence = confidence
        (completion, continuation) = AsyncStream.makeStream()
    }

    func request(_ request: any SNRequest, didFailWithError error: any Error) {
        feed.history.failure(error.localizedDescription)
        feed.reportSound(error.localizedDescription)
        continuation.finish()
    }

    func requestDidComplete(_ request: any SNRequest) { continuation.finish() }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult, let classification = result.classifications.first else { return }
        let name = classification.identifier
        let label = name == "speech" || name == "silence" || classification.confidence < confidence ? nil : name.replacing("_", with: " ")
        feed.history.sound(label, time: result.timeRange)
        feed.reportSound(label.map { "[" + $0 + "]" } ?? "")
    }
}

private actor LiveCaptionInput {
    let feed: RecordingCaptionFeed
    let converter: AVAudioConverter
    let soundAnalyzer: SNAudioStreamAnalyzer
    let soundObserver: LiveSoundObserver?
    let input: CaptionConverterBuffer
    var position: AVAudioFramePosition = 0

    init(feed: RecordingCaptionFeed, output: AVAudioFormat, soundConfidence: Double) throws {
        guard output.commonFormat == .pcmFormatInt16, output.channelCount == 1,
              let format = AVAudioFormat(standardFormatWithSampleRate: feed.rate, channels: 1),
              let converter = AVAudioConverter(from: format, to: output),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw AudioEditError.invalidFormat }
        self.feed = feed
        self.converter = converter
        self.input = CaptionConverterBuffer(buffer: buffer)
        soundAnalyzer = SNAudioStreamAnalyzer(format: output)
        do {
            let observer = LiveSoundObserver(feed: feed, confidence: soundConfidence)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            if case let .durationRange(bounds) = request.windowDurationConstraint,
               bounds.containsTime(CMTime(seconds: 1, preferredTimescale: 16_000)) {
                request.windowDuration = CMTime(seconds: 1, preferredTimescale: 16_000)
            }
            try soundAnalyzer.add(request, withObserver: observer)
            soundObserver = observer
        } catch {
            soundObserver = nil
            feed.history.failure(error.localizedDescription)
            feed.reportSound(error.localizedDescription)
        }
    }

    func next() async throws -> AnalyzerInput? {
        while true {
            try Task.checkCancellation()
            if feed.overrun.load(ordering: .acquiring) {
                throw ToolFailure.problem("Live captions fell behind. The take continues recording.")
            }
            if !feed.ended.load(ordering: .acquiring), feed.ring.available < 1024 {
                try await Task.sleep(for: .milliseconds(30))
                continue
            }
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 2048) else { throw AudioEditError.invalidFormat }
            var error: NSError?
            let state = converter.convert(to: output, error: &error) { [input, feed] wanted, status in
                input.buffer.withLock { buffer in
                    let count = feed.ring.popMono(buffer.floatChannelData![0], frames: min(Int(wanted), Int(buffer.frameCapacity)))
                    guard count > 0 else {
                        // A temporarily empty ring is different from a completed capture. Signal
                        // end-of-stream only when the producer has finished so the converter can
                        // flush its remaining output.
                        status.pointee = feed.ended.load(ordering: .acquiring) ? .endOfStream : .noDataNow
                        return nil
                    }
                    buffer.frameLength = UInt32(count)
                    status.pointee = .haveData
                    return buffer
                }
            }
            if let error { throw error }
            if output.frameLength > 0 {
                soundAnalyzer.analyze(output, atAudioFramePosition: position)
                position += AVAudioFramePosition(output.frameLength)
                return AnalyzerInput(buffer: output)
            }
            if state == .endOfStream {
                soundAnalyzer.completeAnalysis()
                if let soundObserver { for await _ in soundObserver.completion {} }
                return nil
            }
            if state == .error { throw AudioEditError.unreadableAudio }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}

private final class CaptionConverterBuffer: Sendable {
    let buffer: Mutex<AVAudioPCMBuffer>
    init(buffer: sending AVAudioPCMBuffer) { self.buffer = Mutex(buffer) }
}
