import Foundation

/// Explicit opt-in. A project has one attached snapshot and may have
/// independent analysis files for other versions, channels and mixes.
struct ProjectAnalysis: Codable, Sendable {
    var track: UUID?
    var channel: Int?
    var archive: AnalysisArchive
}
