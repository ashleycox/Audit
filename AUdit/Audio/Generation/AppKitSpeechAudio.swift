import Foundation

enum AppKitSpeechAudio {
    @concurrent static func render(_ text: String, identifier: String, rate: Float,
                                   pitch: Float, volume: Float) async throws -> AudioClip {
        // Translate the shared rate control into a multiplier of the installed voice's native rate.
        // Its midpoint uses the voice's unmodified rate.
        let renderer = try await AppKitSpeechVoice(identifier: identifier, rateFactor: exp2(2 * (rate - 0.5)))
        let scratch = WorkingFolders.scratch()
        let audio = try await withTaskCancellationHandler {
            var output: (spool: AudioSpool, rate: Double, channels: Int)?
            // AppKit must finish writing the current file before it can be discarded.
            for part in SpeechUtteranceParts(text, maximumLength: 512) {
                try Task.checkCancellation()
                let url = scratch.appending(path: UUID().uuidString).appendingPathExtension("aiff")
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    try await write(plainUtterance(part), to: url, using: renderer)
                } catch {
                    try Task.checkCancellation()
                    throw error
                }
                try Task.checkCancellation()
                // Read the completed passage while its scratch path still exists. The first
                // nonempty passage establishes the spool format for the remaining audio.
                let clip = try SoundFileTools.read(url)
                guard clip.frameCount > 0 else { continue }
                let spool: AudioSpool
                if let output {
                    guard output.rate == clip.sampleRate, output.channels == clip.channelCount else {
                        throw AudioEditError.incompatibleFormat
                    }
                    spool = output.spool
                } else {
                    spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
                    output = (spool, clip.sampleRate, clip.channelCount)
                }
                for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
                    try Task.checkCancellation()
                    try spool.append(clip.interleaved(start..<min(start + 8_192, clip.frameCount)))
                }
            }
            try Task.checkCancellation()
            guard let output else { throw ToolFailure.problem("The selected voice produced no audio.") }
            return try output.spool.finish()
        } onCancel: {
            Task { @MainActor in renderer.cancel() }
        }
        try Task.checkCancellation()
        if volume == 0 { return try .silence(frames: audio.frameCount, sampleRate: audio.sampleRate, channels: audio.channelCount) }
        // Several AppKit voices accept native pitch changes without applying them.
        // Shift the actual PCM so every voice respects both pitch and volume.
        let pitched = try TimePitchEffect.process(audio, semitones: 12 * log2(Double(pitch)), speed: 1)
        return try AudioEffects.gain(pitched, decibels: 20 * log10(Double(volume)))
    }

    @MainActor private static func write(_ text: String, to url: URL, using renderer: AppKitSpeechVoice) async throws {
        try Task.checkCancellation()
        try await renderer.write(text, to: url)
    }

    static func plainUtterance(_ part: Substring) -> String {
        guard part.contains("[[") else { return String(part) }
        // AppKit interprets adjacent opening brackets as an embedded speech command.
        // Keep both marks while ensuring a script can only supply ordinary speech text.
        var result = ""
        for character in part {
            if character == "[" && result.last == "[" { result.append(" ") }
            result.append(character)
        }
        return result
    }
}
