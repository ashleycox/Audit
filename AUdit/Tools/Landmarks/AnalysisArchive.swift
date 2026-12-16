import CryptoKit
import Foundation

/// Captions and analyses may contain private speech. Write them only to a destination chosen by the editor.
struct AnalysisArchive: Codable {
    let version: Int
    let rate: Double
    let frames: Int
    let channels: Int
    let samples: Data
    let findings: [AnalysisFinding]
    let captions: [AudioLandmark]
    let quality: RecordingQualityReport?
    let reviews: [UUID: FindingReviewRecord]?

    @concurrent static func save(_ results: AnalysisResults, for clip: AudioClip, to url: URL) async throws {
        let archive = try await snapshot(results, for: clip)
        let data = try JSONEncoder().encode(archive)
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }

    @concurrent static func snapshot(_ results: AnalysisResults, for clip: AudioClip) async throws -> Self {
        let archive = try Self(version: 1, rate: clip.sampleRate, frames: clip.frameCount, channels: clip.channelCount,
                               samples: digest(clip), findings: results.rows, captions: results.captions, quality: results.quality,
                               reviews: results.reviews.isEmpty ? nil : results.reviews)
        try archive.validateRanges()
        return archive
    }

    @concurrent static func load(_ url: URL, for clip: AudioClip) async throws -> AnalysisResults {
        let archive = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        return try await archive.checked(for: clip)
    }

    @concurrent func checked(for clip: AudioClip) async throws -> AnalysisResults {
        let archive = self
        // Analysis frames can only be reused against compatible audio. Check header compatibility
        // before restoring findings and their review state.
        guard archive.version == 1, archive.rate == clip.sampleRate, archive.frames == clip.frameCount, archive.channels == clip.channelCount,
              try archive.samples == Self.digest(clip) else { throw ToolFailure.problem("This analysis belongs to different audio. Choose its original source, track and channels.") }
        try archive.validateRanges()
        return .init(rows: archive.findings, captions: archive.captions, quality: archive.quality, reviews: archive.reviews ?? [:])
    }

    private func validateRanges() throws {
        func valid(_ range: Range<Int>) -> Bool { !range.isEmpty && range.lowerBound >= 0 && range.upperBound <= frames }
        guard Set(findings.map(\.id)).count == findings.count,
              Set(captions.map(\.id)).count == captions.count,
              findings.allSatisfy({ valid($0.range) }),
              reviews?.values.allSatisfy({ valid($0.range) }) != false,
              captions.allSatisfy({ row in valid(row.range) && row.words.allSatisfy { valid($0.range) && $0.range.clamped(to: row.range) == $0.range } }) else {
            throw ToolFailure.problem("This analysis file contains invalid findings or caption times.")
        }
        if let report = quality {
            guard report.sampleRate == rate, report.findings.allSatisfy({ valid($0.range) }),
                  report.envelope.allSatisfy({ valid($0.range) && $0.peak.isFinite && $0.rms.isFinite && $0.peak >= 0 && $0.rms >= 0 }) else {
                throw ToolFailure.problem("The stored measurements contain invalid levels or times.")
            }
        }
    }

    private static func digest(_ clip: AudioClip) throws -> Data {
        var hash = SHA256()
        for base in stride(from: 0, to: clip.frameCount, by: 8192) {
            try Task.checkCancellation()
            let block = clip.interleaved(base..<(base + min(8192, clip.frameCount - base)))
            block.withUnsafeBytes { hash.update(bufferPointer: $0) }
        }
        return Data(hash.finalize())
    }
}
