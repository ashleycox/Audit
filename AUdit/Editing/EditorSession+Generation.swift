import Foundation

enum GeneratorAction: String {
    case insertTone, insertNoise, replaceTone, replaceNoise

    init?(_ command: EditorCommand) {
        switch command {
        case .generateTone: self = .insertTone
        case .generateNoise: self = .insertNoise
        case .replaceSelectionWithTone: self = .replaceTone
        case .replaceSelectionWithNoise: self = .replaceNoise
        default: return nil
        }
    }

    var replacesSelection: Bool { self == .replaceTone || self == .replaceNoise }
    var isTone: Bool { self == .insertTone || self == .replaceTone }

    var title: String {
        switch self {
        case .insertTone: "Generate Tone"
        case .insertNoise: "Generate Noise"
        case .replaceTone: "Replace Selection with Tone"
        case .replaceNoise: "Replace Selection with Noise"
        }
    }
}

enum GeneratedSignal: Sendable {
    case tone(ToneGenerator), noise(NoiseGenerator)

    @concurrent func editing(_ source: AudioClip, channels: [Int], range: Range<Int>, frames: Int) async throws -> AudioClip {
        try Task.checkCancellation()
        guard frames > 0, range.lowerBound >= 0, range.upperBound <= source.frameCount,
              range.isEmpty || frames == range.count, !channels.isEmpty else { throw AudioEditError.invalidRange }
        let remaining = source.frameCount - range.count
        // Bound the size of the destination clip using both the number of remaining frames and the
        // number of channels.
        guard frames <= Int.max / MemoryLayout<Double>.stride / source.channelCount - remaining else {
            throw AudioEditError.invalidFormat
        }
        let bed = try AudioClip.silence(frames: frames, sampleRate: source.sampleRate, channels: channels.count)
        let signal = switch self {
        case .tone(let tone): try tone.render(into: bed)
        case .noise(let noise): try noise.render(into: bed)
        }
        var output = try ChannelEditing.replacing(in: source, channels: channels, range: range, with: signal)
        if !range.isEmpty { output.cuePoints = source.cuePoints }
        return output
    }
}

extension EditorSession {
    func generate(_ signal: GeneratedSignal, action: GeneratorAction, insertionFrames: Int) {
        guard !isBusy, !action.replacesSelection || !selection.isEmpty else { return }
        let source = clip, revision = waveformRevision, channels = selectedChannels
        let range = action.replacesSelection ? selection : position..<position
        let frames = action.replacesSelection ? range.count : insertionFrames
        runSelectionJob { [weak self] in
            let updated = try await signal.editing(source, channels: channels, range: range, frames: frames)
            try Task.checkCancellation()
            // Generation runs off the editor actor. Discard a result made against a clip or marker
            // set that changed before it completed.
            guard let self, revision == waveformRevision, source.cuePoints == clip.cuePoints else { return }
            change(to: updated, playhead: range.lowerBound, selected: range.lowerBound..<(range.lowerBound + frames), name: action.title,
                   family: action.replacesSelection ? .replace : .insert)
        }
    }
}
