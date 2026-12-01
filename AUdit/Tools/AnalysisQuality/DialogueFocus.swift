import Foundation

enum DialogueFocus {
    /// The caller supplies the listening excerpt. Keep all edits and exported samples independent of this render.
    @concurrent static func preview(_ clip: AudioClip) async throws -> AudioClip {
        guard (1...2).contains(clip.channelCount) else {
            throw ToolFailure.problem("Dialogue Focus supports mono and stereo. Choose a channel or stereo mix to audition.")
        }
        guard clip.frameCount > 0 else { throw ToolFailure.problem("There is no audio to audition.") }
        try Task.checkCancellation()
        let midSide: AudioClip
        // Use stereo centre information when available. A mono source can still be auditioned
        // through the dialogue frequency filters.
        if clip.channelCount == 2 {
            let sideLevel = pow(10.0, -9.0 / 20)
            midSide = try clip.processing { samples, _ in
                for i in stride(from: 0, to: samples.count, by: 2) {
                    let mid = 0.5 * samples[i] + 0.5 * samples[i + 1]
                    let side = (0.5 * samples[i] - 0.5 * samples[i + 1]) * sideLevel
                    samples[i] = mid + side
                    samples[i + 1] = mid - side
                }
            }
        } else { midSide = clip }
        let high = min(5000, 0.45 * clip.sampleRate)
        let low = min(120, high / 4)
        let highPassed = try FilterEffects.cascade(midSide, highpass: true, settings: ["sections": 1, "value": low])
        return try FilterEffects.cascade(highPassed, highpass: false, settings: ["sections": 1, "value": high])
    }
}
