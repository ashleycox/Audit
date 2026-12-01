import AVFAudio
import SoundAnalysis
import Synchronization

enum SoundLandmarks {
    @concurrent static func classify(_ clip: AudioClip, range: Range<Int>, minimumConfidence: Double) async throws -> [AudioLandmark] {
        let clock = try AnalysisFrameClock(clip: clip, range: range)
        guard (0...1).contains(minimumConfidence) else { throw AudioEditError.invalidParameter }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { throw AudioEditError.invalidFormat }
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        // The built-in request defaults to a three-second window and silently yields
        // zero observations for shorter files. Select a supported window that fits.
        let duration = Double(range.count) / clip.sampleRate
        // For a short selection, choose a supported classifier window that fits inside the
        // available audio.
        if duration < request.windowDuration.seconds {
            let seconds: Double
            switch request.windowDurationConstraint {
            case .durationRange(let allowed):
                guard duration >= allowed.start.seconds else { throw ToolFailure.problem("Choose at least " + allowed.start.seconds.formatted() + " seconds for sound classification.") }
                seconds = max(allowed.start.seconds, min(duration * 0.75, allowed.end.seconds))
            case .enumeratedDurations(let options):
                guard let option = options.filter({ $0.seconds <= duration }).max(by: { $0.seconds < $1.seconds }) else {
                    throw ToolFailure.problem("The marking is shorter than a supported sound classification window.")
                }
                seconds = option.seconds
            @unknown default: throw ToolFailure.problem("This Mac uses an unsupported sound classification window.")
            }
            request.windowDuration = CMTime(seconds: seconds, preferredTimescale: 16_000)
        }
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = SoundLandmarkObserver(clock: clock, minimumConfidence: minimumConfidence)
        try analyzer.add(request, withObserver: observer)
        defer { analyzer.removeAllRequests() }
        let reader = try ConvertedPCMReader(clip: clip.sliced(range), format: format)
        var position: AVAudioFramePosition = 0
        while true {
            try Task.checkCancellation()
            let buffer = try reader.makeBuffer()
            guard try reader.read(into: buffer) else { break }
            analyzer.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(buffer.frameLength)
        }
        analyzer.completeAnalysis()
        for try await _ in observer.completion { }
        try Task.checkCancellation()
        return observer.rows()
    }
}

private final class SoundLandmarkObserver: NSObject, SNResultsObserving, Sendable {
    private struct State {
        var rows: [AudioLandmark] = []
        var latest: [String: Int] = [:]
    }
    let completion: AsyncThrowingStream<Void, any Error>
    private let continuation: AsyncThrowingStream<Void, any Error>.Continuation
    private let state = Mutex(State())
    private let clock: AnalysisFrameClock
    private let minimumConfidence: Double

    init(clock: AnalysisFrameClock, minimumConfidence: Double) {
        self.clock = clock
        self.minimumConfidence = minimumConfidence
        (completion, continuation) = AsyncThrowingStream.makeStream()
    }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult, let bounds = clock.frames(result.timeRange) else { return }
        state.withLock { state in
            for classification in result.classifications.prefix(3) where classification.confidence >= minimumConfidence {
                let key = classification.identifier
                if let index = state.latest[key], state.rows[index].range.upperBound >= bounds.lowerBound {
                    let last = state.rows[index]
                    state.rows[index].range = last.range.lowerBound..<max(last.range.upperBound, bounds.upperBound)
                    state.rows[index].confidence = max(last.confidence ?? 0, classification.confidence)
                } else {
                    state.latest[key] = state.rows.count
                    state.rows.append(AudioLandmark(kind: .sound, range: bounds, text: key.replacing("_", with: " "),
                                                    confidence: classification.confidence))
                }
            }
        }
    }

    func request(_ request: any SNRequest, didFailWithError error: any Error) { continuation.finish(throwing: error) }
    func requestDidComplete(_ request: any SNRequest) { continuation.finish() }
    func rows() -> [AudioLandmark] { state.withLock { $0.rows } }
}
