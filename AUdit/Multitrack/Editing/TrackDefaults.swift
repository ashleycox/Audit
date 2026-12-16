import Foundation

enum ClipOverlap: String, CaseIterable {
    case mix = "Mix overlapping clips", prevent = "Prevent new overlaps", ripple = "Move later clips"
}

/// Defaults are read when creating material. Never infer them when decoding
/// existing tracks, duplicating regions or replaying a previous revision.
extension TimelineSession {
    func freshClip(_ source: TimelineRegion) -> TimelineRegion {
        var clip = source
        let fade = FadeDefaults(defaults: defaults)
        let count = source.source.count
        func frames(_ seconds: Double) -> Int {
            guard count > 1, seconds > 0 else { return 0 }
            let value = seconds * rate
            if value > Double(count), !fade.shorten { return 0 }
            return Int(min(Double(count), value.rounded()))
        }
        clip.fadeIn = frames(fade.fadeIn)
        clip.fadeOut = frames(fade.fadeOut)
        if clip.fadeIn > 0 && fade.logIn { clip.fadeInShape = .logarithmic }
        if clip.fadeOut > 0 && fade.logOut { clip.fadeOutShape = .logarithmic }
        if let name = defaults.string(forKey: "newClip.overlap"), let policy = ClipOverlap(rawValue: name), policy != .mix {
            clip.overlapBehaviour = name
        }
        return clip
    }
}

extension TimelineSession {
    /// A grouped import forms a new group. Individual new tracks can join
    /// the selected track's group without retroactively grouping old tracks.
    func freshTrack(_ track: TimelineTrack, index: Int, group: UUID?, automaticName: Bool) -> TimelineTrack {
        var result = track
        let prefix = (defaults.string(forKey: "newTrack.prefix") ?? "Track").trimmingCharacters(in: .whitespacesAndNewlines)
        if automaticName || defaults.bool(forKey: "newTrack.numberImports") {
            result.name = "\(prefix.isEmpty ? "Track" : prefix) \(index + 1)"
        }
        let height = defaults.double(forKey: "newTrack.height")
        if Self.trackHeightRange.contains(height) { result.height = height }
        if defaults.bool(forKey: "newTrack.linked") { result.editGroup = group ?? UUID() }
        if let name = defaults.string(forKey: "newTrack.interpolation"), let ramp = MixEnvelope.Ramp(rawValue: name) {
            result.automationInterpolation = ramp.rawValue
        }
        RecordingPreferences.applyDefault(to: &result, defaults: defaults)
        return result
    }

    var newTrackFormat: TrackFormat {
        defaults.string(forKey: "newTrack.format").flatMap(TrackFormat.init(rawValue:)) ?? .mono
    }

    func laneHeight(_ track: TimelineTrack, compact: Bool) -> CGFloat {
        if let height = trackLaneHeights[track.id] { return height }
        if let height = track.height, Self.trackHeightRange.contains(height) { return height }
        return compact ? 72 : Self.defaultTrackHeight
    }

    var canGroupSelection: Bool {
        guard editingAvailable, timelineNavigationAvailable, selectedTracks.count > 1 else { return false }
        let groups = Set(orderedSelection.compactMap(\.editGroup))
        return groups.count != 1 || orderedSelection.contains { $0.editGroup == nil }
    }

    var canUngroupSelection: Bool {
        editingAvailable && timelineNavigationAvailable && orderedSelection.contains { $0.editGroup != nil }
    }

    func groupSelection(_ linking: Bool) {
        guard linking ? canGroupSelection : canUngroupSelection else { return }
        var next = project
        let group = linking ? UUID() : nil
        for i in next.tracks.indices where selectedTracks.contains(next.tracks[i].id) {
            next.tracks[i].editGroup = group
        }
        commit(next, action: linking ? "Link Track Moves" : "Unlink Track Moves")
    }
}

extension TimelineTrack {
    var initialRamp: MixEnvelope.Ramp {
        automationInterpolation.flatMap(MixEnvelope.Ramp.init(rawValue:)) ?? .linear
    }
}
