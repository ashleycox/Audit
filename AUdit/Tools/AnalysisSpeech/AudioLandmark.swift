import CoreMedia
import Foundation

struct TranscriptWord: Codable, Equatable, Sendable {
    var text: String
    var range: Range<Int>
    var confidence: Double?
}

struct AudioLandmark: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case transcript, speech, sound, roomTone }

    var id = UUID()
    var kind: Kind
    var range: Range<Int>
    var text: String
    var confidence: Double?
    var words: [TranscriptWord] = []
    var alternatives: [String] = []
    var sourceLabel: String?
    var sourceTrack: UUID?
    var sourceLanguage: String?
    var translation: String?
    var translationLanguage: String?

    var isTimedCaption: Bool { kind == .transcript || kind == .sound }

    func attributedToSource(_ caption: String) -> String {
        guard let sourceLabel, !sourceLabel.isEmpty else { return caption }
        return sourceLabel + ": " + caption
    }

    mutating func correct(_ replacement: String) {
        guard text != replacement else { return }
        text = replacement
        // Recognition timings and scores describe the previous wording.
        words = []
        alternatives = []
        confidence = nil
        translation = nil
        translationLanguage = nil
    }
}

/// Recognition times are relative to the PCM stream supplied for analysis.
/// Clip the model's padding at either end to the original, half-open selection.
struct AnalysisFrameClock: Sendable {
    let range: Range<Int>
    let sampleRate: Double

    init(clip: AudioClip, range: Range<Int>) throws {
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= clip.frameCount else {
            throw AudioEditError.invalidRange
        }
        self.range = range
        sampleRate = clip.sampleRate
    }

    func frames(_ time: CMTimeRange) -> Range<Int>? {
        // Framework results can carry invalid or indefinite times. Convert only numeric endpoints
        // into source coordinates.
        guard time.isValid, time.start.isNumeric, time.end.isNumeric else { return nil }
        return frames(from: time.start.seconds, to: time.end.seconds)
    }

    func frames(from start: Double, to end: Double) -> Range<Int>? {
        guard start.isFinite, end.isFinite, start < end else { return nil }
        func bound(_ seconds: Double) -> Int {
            let value = (seconds * sampleRate).rounded()
            if value <= 0 { return range.lowerBound }
            guard value < Double(range.count), let count = Int(exactly: value) else { return range.upperBound }
            return range.lowerBound + count
        }
        let lower = bound(start), upper = bound(end)
        return lower < upper ? lower..<upper : nil
    }
}
