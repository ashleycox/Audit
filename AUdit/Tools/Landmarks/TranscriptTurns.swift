import Foundation

enum TranscriptTurns {
    private struct Boundary {
        let frame: Int
        let starts: Bool
        let caption: AudioLandmark
        let track: UUID
    }

    /// Different microphones can overlap. Derive the active named tracks from their actual caption intervals.
    static func findings(in captions: [AudioLandmark]) -> [AnalysisFinding] {
        var boundaries: [Boundary] = []
        for row in captions where row.kind == .transcript && !row.range.isEmpty {
            guard let track = row.sourceTrack, let label = row.sourceLabel, !label.isEmpty else { continue }
            boundaries.append(.init(frame: row.range.lowerBound, starts: true, caption: row, track: track))
            boundaries.append(.init(frame: row.range.upperBound, starts: false, caption: row, track: track))
        }
        boundaries.sort { ($0.frame, $0.starts ? 1 : 0, $0.caption.id.uuidString) < ($1.frame, $1.starts ? 1 : 0, $1.caption.id.uuidString) }
        var active: [UUID: Int] = [:], labels: [UUID: String] = [:]
        var previous = Set<UUID>(), result: [AnalysisFinding] = [], index = 0
        while index < boundaries.count {
            let anchor = boundaries[index], start = anchor.frame
            repeat {
                let event = boundaries[index], track = event.track
                let count = (active[track] ?? 0) + (event.starts ? 1 : -1)
                if count > 0 { active[track] = count; labels[track] = event.caption.sourceLabel }
                else { active.removeValue(forKey: track) }
                index += 1
            // Process coincident starts and ends as one group before emitting a span, so no zero-
            // length speaker turn is created.
            } while index < boundaries.count && boundaries[index].frame == start
            guard index < boundaries.count else { break }
            let tracks = Set(active.keys), end = boundaries[index].frame
            if !tracks.isEmpty {
                if tracks == previous, let last = result.indices.last {
                    result[last].range = result[last].range.lowerBound..<end
                } else {
                    let names = tracks.compactMap { labels[$0] }.sorted()
                    result.append(.init(id: TranscriptSearch.wordID(in: anchor.caption.id, at: anchor.starts ? -1 : -2),
                                        kind: .speakerTurn, range: start..<end,
                                        title: names.joined(separator: " + "), detail: tracks.count > 1 ? "Overlapping microphone tracks" : "Microphone track",
                                        trackID: tracks.count == 1 ? tracks.first : nil))
                }
            }
            previous = tracks
        }
        return result
    }
}
