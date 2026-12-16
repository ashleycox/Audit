import AVFAudio
import AudioToolbox
import Foundation
import Speech

enum SpeechAudio {
    @concurrent static func transcribe(_ clip: AudioClip, locale: Locale) async throws -> String {
        guard clip.frameCount > 0 else { throw ToolFailure.problem("Choose audio to transcribe.") }
        let rows = try await SpeechLandmarks.transcribe(clip, range: 0..<clip.frameCount, locale: locale)
        return transcript(from: rows)
    }

    /// A final result can start with the space or punctuation that follows the
    /// preceding one. Only trim the outside of the complete transcript.
    static func transcript(from rows: [AudioLandmark]) -> String {
        rows.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @concurrent static func legacyLandmarks(_ clip: AudioClip, clock: AnalysisFrameClock, locale: Locale) async throws -> [AudioLandmark] {
        let recognition = try await LegacyTranscription(locale: locale)
        try Task.checkCancellation()
        let file = temporary("wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try writeRecognitionWAV(clip, to: file)
        return try await recognition.recognize(file, clock: clock)
    }

    static func writeRecognitionWAV(_ clip: AudioClip, to url: URL) throws {
        try Task.checkCancellation()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                         interleaved: true) else { throw AudioEditError.invalidFormat }
        let reader = try ConvertedPCMReader(clip: clip, format: format)
        let buffer = try reader.makeBuffer()
        var settings = format.settings
        let projectedBytes = Double(clip.frameCount) / clip.sampleRate * 16_000 * 2
        // Reserve headroom for the WAV container's 32-bit size fields before rendering the
        // recognition input.
        if projectedBytes > Double(UInt32.max) - 1_048_576 {
            settings[AVAudioFileTypeKey] = kAudioFileRF64Type
        }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        defer { file.close() }
        while try reader.read(into: buffer) {
            try file.write(from: buffer)
            AudioWorkMetrics.current?.wroteScratch(Int(buffer.frameLength) * MemoryLayout<Int16>.stride)
        }
    }

    private static func temporary(_ suffix: String) -> URL {
        WorkingFolders.scratch().appending(path: UUID().uuidString).appendingPathExtension(suffix)
    }
}

/// Each pull yields one independently owned buffer. A slow recognizer applies backpressure
/// directly to conversion, without buffering the remaining document in memory or on disk.
actor SpeechPCMInput {
    private let reader: ConvertedPCMReader
    init(clip: AudioClip, format: AVAudioFormat) throws {
        // AnalyzerInput(buffer:) enforces Int16 PCM as a framework precondition.
        guard format.commonFormat == .pcmFormatInt16, format.channelCount == 1 else { throw AudioEditError.invalidFormat }
        reader = try ConvertedPCMReader(clip: clip, format: format)
    }

    func next() throws -> AnalyzerInput? {
        try Task.checkCancellation()
        let buffer = try reader.makeBuffer()
        return try reader.read(into: buffer) ? AnalyzerInput(buffer: buffer) : nil
    }
}

@MainActor private final class LegacyTranscription {
    private let recognizer: SFSpeechRecognizer
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<[AudioLandmark], any Error>?

    init(locale: Locale) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw ToolFailure.problem("On-device speech recognition is unavailable for this language on this Mac.")
        }
        var authorization = SFSpeechRecognizer.authorizationStatus()
        if authorization == .notDetermined {
            authorization = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        try Task.checkCancellation()
        guard authorization == .authorized else { throw ToolFailure.problem("Allow Speech Recognition for AUdit in System Settings under Privacy & Security.") }
        guard recognizer.isAvailable else { throw ToolFailure.problem("Speech recognition is currently unavailable for this language.") }
        self.recognizer = recognizer
    }

    func recognize(_ file: URL, clock: AnalysisFrameClock) async throws -> [AudioLandmark] {
        guard recognizer.isAvailable else { throw ToolFailure.problem("Speech recognition is currently unavailable for this language.") }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { completion in
                continuation = completion
                task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
                    let final = result.flatMap { value -> [AudioLandmark]? in
                        guard value.isFinal else { return nil }
                        let transcription = value.bestTranscription
                        let words = transcription.segments.compactMap { segment -> (TranscriptWord, NSRange)? in
                            guard let range = clock.frames(from: segment.timestamp, to: segment.timestamp + segment.duration) else { return nil }
                            return (TranscriptWord(text: segment.substring, range: range, confidence: Double(segment.confidence)), segment.substringRange)
                        }
                        return SpeechLandmarks.legacyPhrases(text: transcription.formattedString, words: words, sampleRate: clock.sampleRate)
                    }
                    guard error != nil || final != nil else { return }
                    Task { @MainActor in
                        if let error { self?.finish(.failure(error)) }
                        else if let final { self?.finish(.success(final)) }
                    }
                }
            }
        } onCancel: { Task { @MainActor in self.task?.cancel(); self.finish(.failure(CancellationError())) } }
    }
    private func finish(_ result: Result<[AudioLandmark], any Error>) {
        continuation?.resume(with: result)
        continuation = nil
        task = nil
    }
}
