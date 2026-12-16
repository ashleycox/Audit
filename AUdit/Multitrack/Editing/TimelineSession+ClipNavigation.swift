import Foundation

extension TimelineSession {
    struct ClipLocation {
        let track: TimelineTrack
        let clips: [TimelineRegion]
        let target: TimelineRegion?
    }

    func clipNavigationTrack(_ trackID: UUID? = nil) -> TimelineTrack? {
        if let trackID { return project.tracks.first { $0.id == trackID } }
        return project.tracks.first { $0.id == keyboardFocusTrack } ?? selectedTrack
    }

    func clipNavigation(_ command: EditorCommand, at frame: Int, on trackID: UUID? = nil) -> ClipLocation? {
        guard let track = clipNavigationTrack(trackID), !track.regions.isEmpty || (command == .readClipAtPlayhead && duration > 0) else { return nil }
        let atFrame = track.regions.filter { ($0.start..<$0.end).contains(frame) }
        let target: TimelineRegion?
        switch command {
        case .previousClip, .nextClip:
            let ordered = track.regions.sorted { $0.start < $1.start }
            let forward = command == .nextClip
            // There may be several clips beginning at the same frame. Use the selected clip ID to
            // advance through them.
            if let index = ordered.firstIndex(where: { $0.id == selectedRegion && $0.start == frame }) {
                let next = index + (forward ? 1 : -1)
                target = ordered.indices.contains(next) ? ordered[next] : nil
            } else {
                target = forward ? ordered.first { $0.start >= frame } : ordered.last { $0.start <= frame }
            }
        case .readClipAtPlayhead:
            return ClipLocation(track: track, clips: atFrame, target: nil)
        case .selectClipRange:
            target = atFrame.first { $0.id == selectedRegion } ?? atFrame.last
        default: return nil
        }
        guard let target else { return nil }
        return ClipLocation(track: track, clips: atFrame, target: target)
    }

    func clipSettingsTarget(at frame: Int, on trackID: UUID? = nil) -> TrackDialog? {
        guard editingAvailable, trackDialog == nil,
              let location = clipNavigation(.selectClipRange, at: frame, on: trackID),
              !location.track.locked, let clip = location.target, project.assets[clip.asset] != nil else { return nil }
        return .clipSettings(track: location.track.id, region: clip)
    }

    @discardableResult func openClipSettings(at frame: Int, on trackID: UUID? = nil) -> Bool {
        guard let target = clipSettingsTarget(at: frame, on: trackID) else { return false }
        trackDialog = target
        return true
    }

    func navigateClip(_ command: EditorCommand, at frame: Int) -> Bool {
        guard let location = clipNavigation(command, at: frame) else { return false }
        func time(_ value: Int) -> String {
            EditorTime.spoken(value, rate: rate, units: defaults.string(forKey: "spokenTimeUnits") ?? "seconds",
                              precision: defaults.object(forKey: "spokenPrecision") as? Int ?? 3)
        }
        func describe(_ region: TimelineRegion) -> String {
            "\(region.name), \(time(region.start)) to \(time(region.end))"
        }
        let track = location.track
        if command == .readClipAtPlayhead {
            if frame == duration {
                speech.speak("\(trackNames[track]), end of project, \(time(frame)).")
            } else if location.clips.isEmpty {
                let previousEnd = track.regions.lazy.map(\.end).filter { $0 <= frame }.max() ?? 0
                let nextStart = track.regions.lazy.map(\.start).filter { $0 > frame }.min() ?? duration
                speech.speak("\(trackNames[track]), gap from \(time(previousEnd)) to \(time(nextStart)).")
            } else {
                let overlap = location.clips.count > 1 ? "\(location.clips.count) overlapping clips. " : ""
                speech.speak(trackNames[track] + ". " + overlap + location.clips.map(describe).joined(separator: ". "))
            }
            return true
        }

        guard let clip = location.target else { return false }
        selectedRegion = clip.id
        if command == .selectClipRange {
            selection = clip.start..<clip.end
            speech.speak("Selected clip range. \(trackNames[track]), \(describe(clip))")
        } else {
            seek(clip.start, announce: false)
            speech.speak("\(trackNames[track]), \(describe(clip))")
        }
        return true
    }
}
