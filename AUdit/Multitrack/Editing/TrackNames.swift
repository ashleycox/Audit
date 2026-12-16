import Foundation

/// Track numbers belong to the whole project. A filtered list, a closed
/// folder or a solo change must never renumber a track. Keep presentation
/// separate from editable names, project data, filenames and shortcut IDs.
struct TrackNames {
    private let duplicates: [UUID: Int]

    init(tracks: [TimelineTrack]) {
        // Visually different capitalisation and stray spaces sound the
        // same. Number every member of such a group, including the first.
        let keys = tracks.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var counts: [String: Int] = [:]
        for key in keys { counts[key, default: 0] += 1 }
        var numbers: [UUID: Int] = [:]
        for (index, track) in tracks.enumerated() where keys[index].isEmpty || counts[keys[index]] != 1 {
            numbers[track.id] = index + 1
        }
        duplicates = numbers
    }

    /// For commands, editable controls and announcements, qualify a name
    /// only when the name alone cannot identify the track.
    subscript(_ track: TimelineTrack) -> String {
        guard let number = duplicates[track.id] else { return track.name }
        return Self.numbered(track, number: number)
    }

    /// A rotor lists fields and buttons without their enclosing strip.
    /// Keep the channel identifiable there. Say the number alone for
    /// duplicate or empty names, which the strip has already read in full.
    func mixerChannel(_ track: TimelineTrack, number: Int) -> String {
        if duplicates[track.id] != nil { return "Track \(number)" }
        // A track named Master must not sound like the output. Likewise,
        // a track named Track 2 may no longer be in the second position.
        let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = name.lowercased()
        if key == "master" || (key.hasPrefix("track ") && Int(key.dropFirst("track ".count)) != nil) {
            return Self.numbered(track, number: number)
        }
        return name
    }

    /// Ordered lists and mixer groups always include the position. The
    /// factory name already does that until a track moves or is renamed.
    static func numbered(_ track: TimelineTrack, number: Int, compact: Bool = false) -> String {
        let prefix = "Track \(number)"
        let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.caseInsensitiveCompare(prefix) != .orderedSame else { return prefix }
        return compact ? "\(number). \(name)" : prefix + ", " + name
    }
}
