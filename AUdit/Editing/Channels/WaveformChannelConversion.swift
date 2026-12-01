import Foundation

extension EditorSession {
    private var inputTrackFormat: TrackFormat { clip.channelCount == 1 ? .mono : .stereo }

    func previewMonoConversion() async throws -> AudioClip {
        halt()
        let range = selection.isEmpty ? 0..<clip.frameCount : selection
        let frames = min(range.count, Int(clip.sampleRate * 8))
        return try await Self.convertTrack(clip.sliced(range.lowerBound..<(range.lowerBound + frames)), from: inputTrackFormat, to: .mono)
    }

    func convertWholeSound(to format: TrackFormat) {
        guard !isBusy, clip.channelCount <= 2, inputTrackFormat != format else { return }
        let source = clip, from = inputTrackFormat, revision = waveformRevision
        let range = selection, frame = position
        runSelectionJob { [weak self] in
            let result = try await Self.convertTrack(source, from: from, to: format)
            try Task.checkCancellation()
            // Preview and conversion can involve asynchronous resampling. Apply finished channel
            // conversion only if the same source is still open in the editor.
            guard let self, waveformRevision == revision else { return }
            change(to: result, playhead: frame, selected: range, name: format == .mono ? "Mix Stereo to Mono" : "Make Stereo from Mono", selectAllChannels: true)
        }
    }

    @concurrent private static func convertTrack(_ source: AudioClip, from input: TrackFormat, to output: TrackFormat) async throws -> AudioClip {
        try source.convertedTrackAudio(from: input, to: output)
    }
}
