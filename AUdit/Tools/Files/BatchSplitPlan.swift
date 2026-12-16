import Foundation

/// Preview and export use the same frame ranges. Regular splits keep only their
/// dimensions and any cuts that moved, even for a recording with many pieces.
struct BatchSplitPlan: RandomAccessCollection, Sendable, Equatable {
    private enum Cuts: Sendable, Equatable {
        case regular(length: Int, extra: Int, moved: [Int: Int])
        case cues([Int])
    }

    let frameCount: Int
    let endIndex: Int
    var startIndex: Int { 0 }
    private let cuts: Cuts
    private var userAdjustments: [Int: Int] = [:]

    var hasUserAdjustments: Bool { !userAdjustments.isEmpty }

    subscript(index: Int) -> Range<Int> {
        precondition(indices.contains(index))
        return boundary(index)..<boundary(index + 1)
    }

    private func boundary(_ index: Int) -> Int {
        userAdjustments[index] ?? plannedBoundary(index)
    }

    private func plannedBoundary(_ index: Int) -> Int {
        if index == 0 { return 0 }
        if index == endIndex { return frameCount }
        switch cuts {
        case .regular(let length, let extra, let moved):
            // Compute evenly divided cut positions lazily. A manually moved cut overrides just that
            // boundary.
            return moved[index] ?? index * length + Swift.min(index, extra)
        case .cues(let frames):
            return frames[index - 1]
        }
    }

    /// The first cut follows the first piece. Both neighboring pieces must retain audio.
    func allowedFrames(forCut cut: Int) -> ClosedRange<Int>? {
        guard cut > 0, cut < endIndex else { return nil }
        // Keep at least one sample frame on either side of an adjusted cut so every output piece
        // remains nonempty.
        return (boundary(cut - 1) + 1)...(boundary(cut + 1) - 1)
    }

    func movingCut(_ cut: Int, toFrame frame: Int) throws -> Self {
        guard let allowed = allowedFrames(forCut: cut) else { throw ToolFailure.problem("Choose a cut to adjust.") }
        guard allowed.contains(frame) else {
            throw ToolFailure.problem("Choose a frame that leaves audio in both adjacent pieces.")
        }
        var adjusted = self
        adjusted.userAdjustments[cut] = frame == plannedBoundary(cut) ? nil : frame
        return adjusted
    }

    static func make(_ criterion: BatchSplit.Criterion, silence: BatchSplit.SilenceSnap? = nil, clip: AudioClip) throws -> Self {
        try Task.checkCancellation()
        let frames = clip.frameCount
        guard frames > 0 else { throw ToolFailure.problem("The file contains no audio.") }
        let count: Int
        let length: Int
        let extra: Int
        switch criterion {
        case .pieceCount(let requested):
            guard requested >= 2 else { throw ToolFailure.problem("Enter at least two pieces.") }
            guard frames >= requested else {
                throw ToolFailure.problem("The file has fewer sample frames than the requested number of pieces.")
            }
            count = requested
            length = frames / count
            extra = frames % count
        case .duration(let seconds):
            guard seconds.isFinite, seconds > 0 else { throw ToolFailure.problem("Enter a duration greater than zero.") }
            let target = (seconds * clip.sampleRate).rounded()
            guard target >= 1 else { throw ToolFailure.problem("The duration is shorter than one sample frame.") }
            guard let duration = Int(exactly: target), duration < frames else {
                throw ToolFailure.problem("The file is too short to make two pieces at the selected duration.")
            }
            count = (frames - 1) / duration + 1
            length = duration
            extra = 0
        case .cues:
            let cues = clip.cueFrames.filter { $0 > 0 && $0 < frames }
            guard !cues.isEmpty else { throw ToolFailure.problem("The file has no saved markers inside the audio.") }
            return Self(frameCount: frames, endIndex: cues.count + 1, cuts: .cues(cues))
        }

        let original = Self(frameCount: frames, endIndex: count, cuts: .regular(length: length, extra: extra, moved: [:]))
        guard let silence else { return original }
        let detection = silence.detection ?? DetectionTool.split.factory
        guard detection.isValid(for: .split) else { throw AudioEditError.invalidParameter }
        let channels = detection.indices(in: Array(0..<clip.channelCount))
        guard !channels.isEmpty else { throw ToolFailure.problem("The recording has no channel \(detection.channel).") }
        let source = try clip.selectingChannels(channels)
        let moved = try original.snappedCuts(in: source, seconds: silence.searchSeconds, detection: detection)
        return Self(frameCount: frames, endIndex: count, cuts: .regular(length: length, extra: extra, moved: moved))
    }

    private func snappedCuts(in clip: AudioClip, seconds: Double, detection: DetectionOptions) throws -> [Int: Int] {
        guard seconds.isFinite, seconds > 0 else { throw ToolFailure.problem("Enter a maximum shift greater than zero.") }
        let requested = (seconds * clip.sampleRate).rounded(.down)
        let radius = requested >= Double(frameCount) ? frameCount : Int(requested)
        guard radius > 0 else { return [:] }

        var moved: [Int: Int] = [:]
        for index in 1..<endIndex {
            try Task.checkCancellation()
            let original = boundary(index)
            let prior = boundary(index - 1)
            let next = boundary(index + 1)
            // Neighbouring cuts search on opposite sides of their midpoint.
            // Every cut stays in order and leaves at least one frame in each piece.
            let lower = index == 1 ? 1 : prior + (original - prior) / 2 + 1
            let upper = index == endIndex - 1 ? frameCount - 1 : original + (next - original) / 2
            let floor = Swift.max(lower, original - radius)
            let ceiling = Swift.min(upper, original + radius)
            guard floor < ceiling else { continue }
            let cut = try Self.nearbySilence(in: clip, toward: original, within: floor...ceiling, settings: detection)
            if cut != original { moved[index] = cut }
        }
        return moved
    }

    private static func nearbySilence(in clip: AudioClip, toward original: Int, within limits: ClosedRange<Int>,
                                      settings: DetectionOptions) throws -> Int {
        let rate = clip.sampleRate
        let minimum = Swift.max(2, Int((settings.minimum * rate).rounded(.up)))
        // Padding reserves additional quiet frames on each side. It
        // never widens the permitted shift or reorders neighbouring cuts.
        let before = minimum / 2 + Int((settings.leading * rate).rounded())
        let after = minimum - minimum / 2 + Int((settings.trailing * rate).rounded())
        let start = Swift.max(0, limits.lowerBound - before)
        let end = limits.upperBound + Swift.min(clip.frameCount - limits.upperBound, after)
        guard end - start >= before + after else { return original }
        var nearest: Int?
        var detector = PassageDetector(settings, rate: rate, bounds: start..<end, quiet: true)
        try detector.scan(clip, channels: Array(0..<clip.channelCount)) { run in
            let lower = Swift.max(limits.lowerBound, run.lowerBound + before)
            let upper = Swift.min(limits.upperBound, run.upperBound - after)
            guard lower <= upper else { return }
            let cut = Swift.min(Swift.max(original, lower), upper)
            if nearest.map({ abs(cut - original) < abs($0 - original) }) ?? true { nearest = cut }
        }
        return nearest ?? original
    }
}
