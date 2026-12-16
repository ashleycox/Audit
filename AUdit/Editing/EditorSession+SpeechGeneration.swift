import Foundation

extension SpeechGeneratorOptions {
    @concurrent func synthesize(_ text: String, previewLength: Int? = nil) async throws -> AudioClip {
        try Task.checkCancellation()
        let words = try preparingSpokenText(text, previewLength: previewLength)
        try Task.checkCancellation()
        let audio = try await SpeechAudio.synthesize(words, voiceID: voiceIdentifier, rate: Float(rate),
                                                    pitch: Float(pitch), volume: Float(volume))
        try Task.checkCancellation()
        return try intonation.apply(to: audio)
    }
}

extension EditorSession {
    func insertGeneratedSpeech(render: @escaping @Sendable () async throws -> AudioClip,
                               completion: @escaping @MainActor (Result<Void, any Error>) -> Void) {
        guard canPerform(.generateTextToSpeech) else {
            completion(.failure(ToolFailure.problem("The document is busy.")))
            return
        }
        let source = clip, revision = waveformRevision, channels = selectedChannels, at = position
        runSelectionJob { [weak self] in
            do {
                let speech = try await render()
                let edit = try await Self.insertingSpeech(speech, into: source, at: at, channels: channels)
                try Task.checkCancellation()
                // A speech synthesis can outlive the edit that launched it. Revalidate the source
                // clip and captured insertion context before committing.
                guard let self, waveformRevision == revision, clip.cuePoints == source.cuePoints,
                      documentAllowsEdits(), !dictation.active else {
                    throw ToolFailure.problem("The document changed while generating speech. Try inserting again.")
                }
                change(to: edit.output, playhead: at, selected: edit.selected, name: "Generate Text to Speech", family: .insert)
                completion(.success(()))
            } catch {
                completion(.failure(error))
            }
        }
    }

    @concurrent private static func insertingSpeech(_ speech: AudioClip, into source: AudioClip, at frame: Int,
                                                    channels: [Int]) async throws -> ChannelEditing.Edit {
        try Task.checkCancellation()
        let mono = try speech.converted(toSampleRate: source.sampleRate, channels: 1)
        guard mono.frameCount > 0 else { throw ToolFailure.problem("The selected voice produced no audio.") }
        let signal: AudioClip
        // A single-channel edit inserts the synthesized mono signal only into that channel through
        // the channel editing path.
        if channels.count == 1 {
            signal = mono
        } else {
            // Put the same voice on every targeted channel, including discrete multichannel layouts.
            let bed = try AudioClip.silence(frames: mono.frameCount, sampleRate: source.sampleRate, channels: channels.count)
            signal = try bed.processing { output, start in
                let end = start + output.count / channels.count
                let samples = mono.interleaved(start..<end)
                for index in output.indices { output[index] = samples[index / channels.count] }
            }
        }
        let updated = try ChannelEditing.replacing(in: source, channels: channels, range: frame..<frame, with: signal)
        return .init(output: updated, selected: frame..<(frame + signal.frameCount))
    }
}
