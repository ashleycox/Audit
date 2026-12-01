import Foundation

enum AnalysisKind: String, Codable, CaseIterable, Sendable {
    case transcript, word, speech, sound, roomTone, retake, speakerTurn
    case beat, bar, phrase, segment, section, instrument, key, pace, loudness
    case recording, similar, topic, chapter
    case overload, dropout, levelChange, pause, imbalance, measurement

    var label: String {
        switch self {
        case .speakerTurn: "Speaker or track turn"
        case .roomTone: "Room tone"
        case .levelChange: "Level change"
        default: rawValue.capitalized
        }
    }
}

struct AnalysisFinding: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var kind: AnalysisKind
    var range: Range<Int>
    var title: String
    var detail: String = ""
    var confidence: Double? = nil
    /// Zero-based index in the source being analysed.
    var channel: Int? = nil
    var trackID: UUID? = nil
    /// For detected bars, distinguishes a complete span from a terminal downbeat with no known ending.
    var isCompleteBar: Bool? = nil

    var speakerTitle: String { detail.isEmpty ? title : detail + ", " + title }

    // Translate the finding from an analysis excerpt or clip into its containing timeline while
    // keeping its identity and metadata.
    func shifted(by offset: Int) -> Self {
        var copy = self
        copy.range = (range.lowerBound + offset)..<(range.upperBound + offset)
        return copy
    }

    func accessibleTitle(rate: Double) -> String {
        let start = EditorTime.string(frame: range.lowerBound, rate: rate)
        let end = EditorTime.string(frame: range.upperBound, rate: rate)
        let channelText = channel.map { ", channel " + String($0 + 1) } ?? ""
        return "\(title), \(kind.label), \(start) to \(end)\(channelText)"
    }
}
