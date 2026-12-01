import AVFAudio
import Foundation
import Synchronization

extension SpeechAudio {
    @concurrent static func synthesize(_ text: String, voiceID: String, rate: Float,
                                      pitch: Float = 1, volume: Float = 1) async throws -> AudioClip {
        try Task.checkCancellation()
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty,
              (AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate).contains(rate),
              (0.5...2).contains(pitch), (0...1).contains(volume) else { throw AudioEditError.invalidParameter }
        if let rawID = SpeechVoiceCatalog.appKitIdentifier(voiceID) {
            return try await AppKitSpeechAudio.render(words, identifier: rawID, rate: rate, pitch: pitch, volume: volume)
        }
        let voice = voiceID.isEmpty ? nil : await SpeechVoiceCatalog.resolve(voiceID)
        guard voiceID.isEmpty || voice != nil else { throw ToolFailure.problem("The selected voice is unavailable.") }

        let url = WorkingFolders.scratch().appending(path: UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = SpeechPCMWriter(url: url)
        let renderer = await SpeechVoiceRenderer()
        let frames = try await withTaskCancellationHandler {
            try await renderer.write(words, voice: voice, rate: rate, pitch: pitch, volume: volume, to: writer)
            try Task.checkCancellation()
            return try writer.close()
        } onCancel: {
            Task {
                await writer.cancel()
                await renderer.stop()
            }
        }
        try Task.checkCancellation()
        let clip = try SoundFileTools.read(url)
        // Check the decoded frame count against the count accepted by the writer before returning
        // the generated clip.
        guard clip.frameCount == frames else { throw AudioEditError.unreadableAudio }
        return clip
    }
}

@MainActor private final class SpeechVoiceRenderer {
    private let synthesizer = AVSpeechSynthesizer()

    func write(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float, pitch: Float,
               volume: Float, to writer: SpeechPCMWriter) async throws {
        for part in SpeechUtteranceParts(text) {
            try Task.checkCancellation()
            let utterance = AVSpeechUtterance(string: String(part))
            utterance.voice = voice
            utterance.rate = rate
            utterance.pitchMultiplier = pitch
            utterance.volume = volume
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    guard writer.begin(continuation) else { return }
                    synthesizer.write(utterance) { @Sendable buffer in writer.append(buffer) }
                }
            } catch {
                stop()
                throw error
            }
        }
    }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }
}

/// The offline speech service supplies PCM on its own queue. Protect the file and
/// continuation against cancellation while a buffer is being written.
private final class SpeechPCMWriter: Sendable {
    private struct State {
        var file: AVAudioFile?
        var frames = 0
        var continuation: CheckedContinuation<Void, any Error>?
        var cancelled = false
    }
    private let state = Mutex(State())
    private let url: URL
    init(url: URL) { self.url = url }

    func begin(_ continuation: CheckedContinuation<Void, any Error>) -> Bool {
        state.withLock {
            guard !$0.cancelled else { continuation.resume(throwing: CancellationError()); return false }
            $0.continuation = continuation
            return true
        }
    }

    func append(_ buffer: AVAudioBuffer) {
        state.withLock { value in
            guard let continuation = value.continuation else { return }
            do {
                guard let pcm = buffer as? AVAudioPCMBuffer else { throw AudioEditError.invalidFormat }
                // AVFAudio uses an empty PCM buffer to end the current utterance. Retire that
                // continuation under the same lock used by cancellation.
                if pcm.frameLength == 0 {
                    value.continuation = nil
                    continuation.resume()
                    return
                }
                let format = pcm.format
                let frames = Int(pcm.frameLength)
                let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
                let buffers = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
                guard frames <= Int.max - value.frames, pcm.frameLength <= pcm.frameCapacity, bytesPerFrame > 0,
                      frames <= Int.max / bytesPerFrame,
                      buffers.count == (format.isInterleaved ? 1 : Int(format.channelCount)),
                      buffers.allSatisfy({ $0.mData != nil && Int($0.mDataByteSize) >= frames * bytesPerFrame })
                else { throw AudioEditError.invalidFormat }
                try AudioClip.validate(frames: value.frames + frames, rate: format.sampleRate, channels: Int(format.channelCount))
                let file: AVAudioFile
                if let existing = value.file {
                    guard existing.processingFormat == format else { throw AudioEditError.incompatibleFormat }
                    file = existing
                } else {
                    file = try AVAudioFile(forWriting: url, settings: format.settings,
                                           commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                    value.file = file
                }
                try file.write(from: pcm)
                value.frames += frames
            } catch {
                value.continuation = nil
                value.file?.close()
                value.file = nil
                continuation.resume(throwing: error)
            }
        }
    }

    @concurrent func cancel() async {
        state.withLock { value in
            value.cancelled = true
            value.file?.close()
            value.file = nil
            value.continuation?.resume(throwing: CancellationError())
            value.continuation = nil
        }
    }

    func close() throws -> Int {
        try state.withLock { value in
            guard !value.cancelled else { throw CancellationError() }
            guard let file = value.file, value.frames > 0 else {
                throw ToolFailure.problem("The selected voice produced no audio.")
            }
            file.close()
            value.file = nil
            return value.frames
        }
    }
}
