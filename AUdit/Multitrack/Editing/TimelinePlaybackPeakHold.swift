import Foundation

struct TimelinePlaybackPeakHold {
    private(set) var master: [Int: MeterHold] = [:]
    private(set) var tracks: [UUID: MeterHold] = [:]

    var isEmpty: Bool { master.isEmpty && tracks.isEmpty }

    mutating func update(_ levels: TimelinePlaybackSource.Levels, at time: TimeInterval, seconds: Int) {
        // Track hold expiry independently for each output channel and for each track ID.
        for (channel, level) in levels.master.enumerated() {
            master[channel, default: MeterHold()].update(level, at: time, seconds: seconds)
        }
        for (track, level) in levels.tracks {
            tracks[track, default: MeterHold()].update(level, at: time, seconds: seconds)
        }
    }

    mutating func removeMissingTracks(in ids: Set<UUID>) {
        tracks = tracks.filter { ids.contains($0.key) }
    }
}
