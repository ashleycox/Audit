import Foundation

struct SpectralSelection: Equatable, Sendable {
    let frames: Range<Int>
    let frequencies: ClosedRange<Double>

    func isValid(in clip: AudioClip) -> Bool {
        !frames.isEmpty && frames.lowerBound >= 0 && frames.upperBound <= clip.frameCount
            && frequencies.lowerBound.isFinite && frequencies.upperBound.isFinite
            && frequencies.lowerBound >= 0 && frequencies.lowerBound < frequencies.upperBound
            && frequencies.upperBound <= clip.sampleRate / 2
    }
}

struct SpectralAttenuation: Sendable {
    enum Audition: String, CaseIterable, Sendable {
        case original = "Original", processed = "Processed", removed = "Removed Signal"
        case solo = "Solo Selected", remainder = "Remainder"
    }

    static let decibelLimits = 0.1...60.0
    static let defaultDecibels = 18.0
    static let maximumPreviewSeconds = 30.0

    let selection: SpectralSelection
    let channel: Int
    let decibels: Double
    var repair = SpectralRepair()

    func isValid(in source: AudioClip) -> Bool {
        selection.isValid(in: source) && selection.frames.count > 2 && (0..<source.channelCount).contains(channel)
            && repair.valid(selection, in: source) && decibels.isFinite && Self.decibelLimits.contains(decibels)
    }

    @concurrent func apply(to source: AudioClip) async throws -> AudioClip {
        guard isValid(in: source) else { throw AudioEditError.invalidParameter }
        let replacement = try render(source, frames: selection.frames)
        try Task.checkCancellation()
        var output = try ChannelEditing.replacing(in: source, channels: [channel], range: selection.frames, with: replacement)
        // Attenuation keeps both duration and frame positions fixed, so preserve cues even within
        // the processed range.
        output.cuePoints = source.cuePoints
        return output
    }

    @concurrent func audition(_ mode: Audition, in source: AudioClip, frames: Range<Int>) async throws -> AudioClip {
        let listensToBand = mode == .solo || mode == .remainder
        let valid = listensToBand ? selection.isValid(in: source) && (0..<source.channelCount).contains(channel) : isValid(in: source)
        guard valid, !frames.isEmpty, frames.lowerBound >= selection.frames.lowerBound,
              frames.upperBound <= selection.frames.upperBound, Double(frames.count) / source.sampleRate <= Self.maximumPreviewSeconds else {
            throw AudioEditError.invalidParameter
        }
        try Task.checkCancellation()
        switch mode {
        case .original:
            let input = try source.sliced(frames).selectingChannels([channel])
            for start in stride(from: 0, to: input.frameCount, by: 8_192) {
                try Task.checkCancellation()
                guard input.interleaved(start..<min(input.frameCount, start + 8_192)).allSatisfy(\.isFinite) else {
                    throw AudioEditError.unreadableAudio
                }
            }
            return input
        case .processed:
            return try render(source, frames: frames)
        case .removed, .solo, .remainder:
            // Solo and remainder split the input independently of a repair's
            // attenuation, reconstruction, harmonic tracking and edge fades.
            // Their sum is the unprocessed channel at the same sample.
            let processed = try render(source, frames: frames, isolate: listensToBand)
            if mode == .remainder { return processed }
            let original = try source.sliced(frames).selectingChannels([channel])
            return try original.processing { samples, start in
                let retained = processed.interleaved(start..<(start + samples.count))
                for index in samples.indices {
                    let removed = samples[index] - retained[index]
                    guard removed.isFinite else { throw AudioEditError.unreadableAudio }
                    samples[index] = removed
                }
            }
        }
    }

    private func render(_ source: AudioClip, frames: Range<Int>, isolate: Bool = false) throws -> AudioClip {
        let size = SpectralRepair.size(for: source.sampleRate)
        let overlap = 4
        let hop = size / overlap
        // Anchor the FFT grid to the document so a preview excerpt agrees with Apply.
        let origin = !isolate && repair.follow ? selection.frames.lowerBound : frames.lowerBound
        let first = max(0, origin - size) / hop * hop
        let last = frames.upperBound + min(size, source.frameCount - frames.upperBound)
        let input = try source.sliced(first..<last).selectingChannels([channel])
        let filter = try SpectralProcessor(size: size, overlap: overlap)
        let filtered: AudioClip
        if isolate {
            // The filter maps 100 dB to a zero gain inside the selected band.
            filtered = try filter.attenuate(input, frequencies: selection.frequencies, decibels: 100)
        } else if repair == SpectralRepair() {
            filtered = try filter.attenuate(input, frequencies: selection.frequencies, decibels: decibels)
        } else {
            filtered = try repair.render(input, source: source, first: first, request: self, processor: filter)
        }
        let edited = filtered.sliced((frames.lowerBound - first)..<(frames.upperBound - first))
        if isolate { return edited }
        let original = input.sliced((frames.lowerBound - first)..<(frames.upperBound - first))
        let fadeFrames = max(1, Int((source.sampleRate * 0.010).rounded()))
        return try original.processing { samples, start in
            let output = edited.interleaved(start..<(start + samples.count))
            for index in samples.indices {
                guard samples[index].isFinite, output[index].isFinite else { throw AudioEditError.unreadableAudio }
                let frame = frames.lowerBound + start + index
                let edgeDistance = min(frame - selection.frames.lowerBound, selection.frames.upperBound - 1 - frame)
                if edgeDistance > 0 {
                    let progress = min(1, Double(edgeDistance) / Double(fadeFrames))
                    let blend = 0.5 - 0.5 * cos(.pi * progress)
                    let value = samples[index] * (1 - blend) + output[index] * blend
                    guard value.isFinite else { throw AudioEditError.unreadableAudio }
                    samples[index] = value
                }
            }
        }
    }
}
