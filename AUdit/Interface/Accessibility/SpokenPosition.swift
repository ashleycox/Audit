import Foundation

enum SpokenField: String, CaseIterable {
    case time, cue, track, channel
    var title: String { self == .cue ? "Marker" : rawValue.capitalized }
    var preference: String { "spokenContext." + rawValue }

    static var defaultOrder: String { allCases.map(\.rawValue).joined(separator: ",") }

    static func ordered(_ saved: String?) -> [Self] {
        var result: [Self] = []
        for value in (saved ?? "").split(separator: ",") {
            if let field = Self(rawValue: String(value)), !result.contains(field) { result.append(field) }
        }
        // Append fields missing from the saved preference so older settings also include
        // fields introduced later.
        return result + allCases.filter { !result.contains($0) }
    }
}

extension AudioClip {
    func namedCue(atOrBefore frame: Int, from start: Int = 0) -> String? {
        let cues = cuePoints
        var lower = 0, upper = cues.count
        // Find the upper bound in the sorted cue array. Its predecessor is the closest cue
        // at or before the frame.
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if cues[middle].frame <= frame { lower = middle + 1 } else { upper = middle }
        }
        guard lower > 0, cues[lower - 1].frame >= start else { return nil }
        let name = cues[lower - 1].name
        return name.isEmpty ? "Marker \(lower)" : "Marker \(name)"
    }
}
