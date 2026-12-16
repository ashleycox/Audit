import Foundation

enum TimelineBrowserFilter: String, CaseIterable {
    case all, clips, cues

    var title: String {
        switch self {
        case .all: "Clips and markers"
        case .clips: "Clips"
        case .cues: "Markers"
        }
    }
}

enum TimelineBrowserOrder: String, CaseIterable {
    case position, track, name

    var title: String {
        switch self {
        case .position: "Start position"
        case .track: "Track order"
        case .name: "Name"
        }
    }
}

enum TimelineBrowserTime: String, CaseIterable {
    case time, frames

    var title: String { self == .time ? "Minutes and seconds" : "Sample frames" }

    func text(_ frames: Int, rate: Double) -> String {
        self == .time ? EditorTime.string(frame: frames, rate: rate) : frames.formatted() + " fr"
    }

    func spoken(_ frames: Int, rate: Double) -> String {
        EditorTime.spoken(frames, rate: rate, units: self == .frames ? "frames" : "seconds", precision: 6)
    }
}

struct TimelineBrowserEntry: Identifiable, Equatable {
    enum ID: Hashable {
        case clip(UUID)
        case projectCue(Int)
        case sourceCue(region: UUID, frame: Int)
    }

    let id: ID
    let name: String
    let trackName: String?
    let folderPath: String?
    let trackID: UUID?
    let regionID: UUID?
    let trackIndex: Int
    let start: Int
    let finish: Int?
    let locked: Bool
    let missing: Bool

    var isClip: Bool { finish != nil }
    var kind: String { isClip ? "Clip" : "Marker" }
    var location: String {
        guard let trackName else { return "Project" }
        return folderPath.map { $0 + " › " + trackName } ?? trackName
    }
    var states: [String] { [locked ? "Locked" : nil, missing ? "Missing media" : nil].compactMap { $0 } }
    var span: Range<Int>? { finish.map { start..<$0 } }
    var nameAndLocation: String {
        [name, trackName ?? "Project", folderPath.map { "Folder " + $0 }, kind].compactMap { $0 }.joined(separator: ", ")
    }

    func matches(_ words: [Substring]) -> Bool {
        let searchable = [name, location, kind] + states
        // Each search term may match a different field. All terms must be present somewhere in the
        // entry.
        return words.allSatisfy { word in searchable.contains { $0.localizedStandardContains(String(word)) } }
    }

    static func visible(_ entries: [Self], query: String, filter: TimelineBrowserFilter, order: TimelineBrowserOrder) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return entries.filter { entry in
            (filter == .all || entry.isClip == (filter == .clips)) && entry.matches(words)
        }.sorted {
            switch order {
            case .position: break
            case .track: if $0.trackIndex != $1.trackIndex { return $0.trackIndex < $1.trackIndex }
            case .name:
                let comparison = $0.name.localizedStandardCompare($1.name)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.trackIndex < $1.trackIndex
        }
    }
}

extension TimelineProject {
    func browserEntries(folderPath: (UUID) -> String) -> [TimelineBrowserEntry] {
        var entries: [TimelineBrowserEntry] = []
        var cueFrames: Set<Int> = []
        let end = duration
        let names = TrackNames(tracks: tracks)
        for cue in projectCues where (0...end).contains(cue.frame) && cueFrames.insert(cue.frame).inserted {
            entries.append(.init(id: .projectCue(cue.frame), name: cue.name.isEmpty ? "Unnamed marker" : cue.name,
                                 trackName: nil, folderPath: nil, trackID: nil, regionID: nil, trackIndex: -1,
                                 start: cue.frame, finish: nil, locked: false, missing: false))
        }
        for (index, track) in tracks.enumerated() {
            let folder = track.folderID.map(folderPath)
            for region in track.regions {
                let missing = assets[region.asset] == nil
                entries.append(.init(id: .clip(region.id), name: region.name.isEmpty ? "Unnamed clip" : region.name, trackName: names[track],
                                     folderPath: folder, trackID: track.id, regionID: region.id, trackIndex: index,
                                     start: region.start, finish: region.end, locked: track.locked, missing: missing))
                let media = assets[region.asset]
                let requirement = missingMedia[region.asset]
                let frames = media?.frameCount ?? requirement?.frames
                var seen: Set<Int> = []
                for cue in media?.cuePoints ?? requirement?.cues ?? [] {
                    guard region.source.contains(cue.frame) || (cue.frame == frames && cue.frame == region.source.upperBound),
                          seen.insert(cue.frame).inserted else { continue }
                    entries.append(.init(id: .sourceCue(region: region.id, frame: cue.frame),
                                         name: cue.name.isEmpty ? "Unnamed marker" : cue.name, trackName: names[track],
                                         folderPath: folder, trackID: track.id, regionID: region.id, trackIndex: index,
                                         start: region.start + (cue.frame - region.source.lowerBound), finish: nil,
                                         locked: track.locked, missing: missing))
                }
            }
        }
        return entries
    }
}
