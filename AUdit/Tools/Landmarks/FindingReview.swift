import Foundation

enum FindingReview: String, CaseIterable, Codable, Sendable {
    case toReview, keep, repaired, dismissed

    var title: String {
        switch self {
        case .toReview: "To Review"
        case .keep: "Keep"
        case .repaired: "Repaired"
        case .dismissed: "Dismissed"
        }
    }

    var symbol: String {
        switch self {
        case .toReview: "circle"
        case .keep: "bookmark"
        case .repaired: "checkmark.circle"
        case .dismissed: "minus.circle"
        }
    }

    var command: EditorCommand? {
        switch self {
        case .toReview: .markFindingToReview
        case .keep: .keepFinding
        case .repaired: .markFindingRepaired
        case .dismissed: nil
        }
    }
}

struct FindingReviewRecord: Codable, Equatable, Sendable {
    let state: FindingReview
    var range: Range<Int>
    let kind: AnalysisKind
    let trackID: UUID?

    init(_ state: FindingReview, finding: AnalysisFinding, sourceTrack: UUID?) {
        self.state = state
        range = finding.range
        kind = finding.kind
        // A finding can already identify its track. Use the workspace's track only as a fallback
        // when persisting review state.
        trackID = finding.trackID ?? sourceTrack
    }

    var dependsOnTranscript: Bool { kind == .word || kind == .speakerTurn }
}

extension EditorCommand {
    var findingReview: FindingReview? {
        switch self {
        case .markFindingToReview: .toReview
        case .keepFinding: .keep
        case .markFindingRepaired: .repaired
        default: nil
        }
    }
}
