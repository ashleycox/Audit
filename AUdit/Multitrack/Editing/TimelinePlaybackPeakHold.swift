import Foundation

struct TimelinePlaybackPeakHold {
    private(set) var master: [Int: MeterHold] = [:]
    private(set) var tracks: [UUID: MeterHold] = [:]
    var input = RecordingMeters()
    private(set) var profiles = TimelineMeterProfiles()
    private(set) var live = TimelineMeterLevels()

    var isEmpty: Bool { master.isEmpty && tracks.isEmpty }

    mutating func update(_ levels: TimelineMeterLevels, at time: TimeInterval, profiles: TimelineMeterProfiles) {
        // Never retain a number in a different measurement system.
        if self.profiles.master != profiles.master { master = [:] }
        if self.profiles.track != profiles.track { tracks = [:] }
        self.profiles = profiles
        live = levels
        for (channel, level) in levels.master.enumerated() {
            master[channel, default: MeterHold()].update(level, overloaded: levels.masterOverloads.contains(channel),
                                                        at: time, profile: profiles.master)
        }
        for (track, level) in levels.tracks {
            tracks[track, default: MeterHold()].update(level, overloaded: levels.trackOverloads.contains(track),
                                                       at: time, profile: profiles.track)
        }
    }

    mutating func stop() {
        live = TimelineMeterLevels()
        for channel in master.keys { master[channel]?.stop(profiles.master) }
        for track in tracks.keys { tracks[track]?.stop(profiles.track) }
        if profiles.master.resetWhenStopped { master = master.filter(\.value.clipped) }
        if profiles.track.resetWhenStopped { tracks = tracks.filter(\.value.clipped) }
    }

    mutating func reset() { tracks = [:]; master = [:] }
    /// A strip shows either the input or the post-gain playback signal.
    /// Reset only that signal, preserving the other for the next mode.
    func held(track: UUID, monitoringInput: Bool) -> MeterHold? {
        monitoringInput ? input.held[track] : tracks[track]
    }

    mutating func reset(track: UUID, monitoringInput: Bool = false) {
        if monitoringInput { input.reset(track: track) }
        else { tracks[track] = nil }
    }

    mutating func reset(channel: Int) { master[channel] = nil }

    mutating func removeMissingTracks(in ids: Set<UUID>) {
        tracks = tracks.filter { ids.contains($0.key) }
    }
}
