import AVFAudio
import Foundation
import ShazamKit

extension MediaAnalysis {
    /// The reference stays in a custom in-memory catalogue. Every query matches on this Mac.
    @concurrent static func matches(_ clip: AudioClip, reference: AudioClip, name: String = "Reference recording") async throws -> [AnalysisFinding] {
        let catalog = SHCustomCatalog()
        let minimum = catalog.minimumQuerySignatureDuration
        let referenceSeconds = Double(reference.frameCount) / reference.sampleRate
        let clipSeconds = Double(clip.frameCount) / clip.sampleRate
        let queryDuration = min(max(8, minimum), clipSeconds, referenceSeconds, catalog.maximumQuerySignatureDuration)
        guard queryDuration >= minimum, let target = Int(exactly: (queryDuration * clip.sampleRate).rounded(.up)), target > 0 else {
            throw ToolFailure.problem("Both recordings need at least \(minimum.formatted()) seconds for a fingerprint match.")
        }
        let window = min(target, clip.frameCount)
        try catalog.addReferenceSignature(signature(reference), representing: [SHMediaItem(properties: [.title: name])])
        let session = SHSession(catalog: catalog)
        var findings: [AnalysisFinding] = []
        var previousAlignment: Double?
        var start = 0
        while true {
            try Task.checkCancellation()
            let range = start..<(start + window)
            let sample = try signature(clip.sliced(range))
            switch await session.result(from: sample) {
            case .match(let match):
                if let hit = match.mediaItems.first, hit.matchOffset.isFinite {
                    // ShazamKit can recognise a partial window and return a negative offset for leading audio.
                    let referenceStart = Double(start) / clip.sampleRate - hit.matchOffset
                    guard let bounds = frames(from: referenceStart, to: referenceStart + referenceSeconds, in: clip) else { break }
                    let matched = range.clamped(to: bounds)
                    guard !matched.isEmpty else { break }
                    let alignment = referenceStart * clip.sampleRate
                    let tolerance = clip.sampleRate * 0.3
                    // Overlapping analysis windows can identify the same reference occurrence.
                    // Merge them when both the range and alignment agree.
                    if let previousAlignment, let last = findings.last, last.range.upperBound >= matched.lowerBound,
                       abs(alignment - previousAlignment) <= tolerance {
                        findings[findings.count - 1].range = last.range.lowerBound..<max(last.range.upperBound, matched.upperBound)
                    } else {
                        let offset = max(0, Double(matched.lowerBound) / clip.sampleRate - referenceStart)
                        findings.append(.init(kind: .recording, range: matched, title: name,
                                              detail: "Reference position " + offset.formatted(.number.precision(.fractionLength(1))) + " seconds",
                                              confidence: Double(hit.confidence)))
                    }
                    previousAlignment = alignment
                }
            case .noMatch: break
            case .error(let error, _): throw error
            }
            if range.upperBound == clip.frameCount { break }
            start = min(start + max(1, window / 2), clip.frameCount - window)
        }
        try Task.checkCancellation()
        return findings
    }

    private static func signature(_ clip: AudioClip) throws -> SHSignature {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else { throw AudioEditError.invalidFormat }
        let reader = try ConvertedPCMReader(clip: clip, format: format)
        let buffer = try reader.makeBuffer()
        let generator = SHSignatureGenerator()
        while try reader.read(into: buffer) { try generator.append(buffer, at: nil) }
        return generator.signature()
    }
}
