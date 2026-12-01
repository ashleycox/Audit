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
        let moved = try original.snappedCuts(in: clip, seconds: silence.searchSeconds)
        return Self(frameCount: frames, endIndex: count, cuts: .regular(length: length, extra: extra, moved: moved))
    }

    private func snappedCuts(in clip: AudioClip, seconds: Double) throws -> [Int: Int] {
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
            let cut = try Self.nearbySilence(in: clip, toward: original, within: floor...ceiling)
            if cut != original { moved[index] = cut }
        }
        return moved
    }

    private static func nearbySilence(in clip: AudioClip, toward original: Int, within limits: ClosedRange<Int>) throws -> Int {
        let quietPeak = pow(10.0, -40.0 / 20)
        let quietFrames = Swift.max(2, Int((0.05 * clip.sampleRate).rounded(.up)))
        let before = quietFrames / 2
        let after = quietFrames - before
        let start = Swift.max(0, limits.lowerBound - before)
        let end = Swift.min(clip.frameCount, limits.upperBound + after)
        guard end - start >= quietFrames else { return original }
        var quietStart = start
        var nearest: Int?

        func considerQuietRun(ending frame: Int) {
            guard frame - quietStart >= quietFrames else { return }
            let lower = Swift.max(limits.lowerBound, quietStart + before)
            let upper = Swift.min(limits.upperBound, frame - after)
            guard lower <= upper else { return }
            let cut = Swift.min(Swift.max(original, lower), upper)
            if nearest.map({ abs(cut - original) < abs($0 - original) }) ?? true { nearest = cut }
        }

        let channels = clip.channelCount
        let blockFrames = Swift.max(1, 32_768 / channels)
        for first in stride(from: start, to: end, by: blockFrames) {
            try Task.checkCancellation()
            let range = first..<Swift.min(end, first + blockFrames)
            let samples = clip.interleaved(range)
            for frame in range {
                let offset = (frame - first) * channels
                let audible = samples[offset..<(offset + channels)].contains { !$0.isFinite || $0.magnitude > quietPeak }
                if audible {
                    considerQuietRun(ending: frame)
                    quietStart = frame + 1
                    if let nearest, frame >= original, abs(nearest - original) <= quietStart + before - original {
                        return nearest
                    }
                }
            }
        }
        considerQuietRun(ending: end)
        return nearest ?? original
    }
}
