import AppKit

/// Summarise the transition Restore will make. Duration uses each side’s
/// sample clock. A frame delta is meaningful only when the clocks agree.
struct HistoryDifference {
    typealias Snapshot = DocumentUndoHistory.AudioSnapshot
    let current: Snapshot
    let selected: Snapshot
    let passage: Range<Double>

    var summary: String {
        let delta = selected.historyDuration - current.historyDuration
        let frames = selected.historyFrameCount - current.historyFrameCount
        var parts = [String]()
        if delta == 0 { parts.append("Same duration") }
        else {
            let sign = delta > 0 ? "+" : "−"
            var length = sign + abs(delta).formatted(.number.precision(.fractionLength(0...6))) + " s"
            if selected.historySampleRate == current.historySampleRate {
                length += " (" + sign + abs(frames).formatted() + " frames)"
            }
            parts.append(length)
        }
        func compare(_ label: String, _ before: Int, _ after: Int) {
            if before != after { parts.append(label + " " + before.formatted() + " → " + after.formatted()) }
        }
        if current.historySampleRate != selected.historySampleRate {
            parts.append(current.historySampleRate.formatted() + " → " + selected.historySampleRate.formatted() + " Hz")
        }
        switch (current, selected) {
        case (.waveform(let live, _, _), .waveform(let next, _, _)):
            compare("Channels", live.channelCount, next.channelCount)
            compare("Markers", live.cuePoints.count, next.cuePoints.count)
            compare("Ranges", live.namedRanges.count, next.namedRanges.count)
            if live.sampleIdentity != next.sampleIdentity && frames == 0 { parts.append("Audio changed") }
            if live.cuePoints != next.cuePoints && live.cuePoints.count == next.cuePoints.count { parts.append("Markers changed") }
            if live.namedRanges != next.namedRanges && live.namedRanges.count == next.namedRanges.count { parts.append("Ranges changed") }
        case (.timeline(let live, _, _), .timeline(let next, _, _)):
            compare("Tracks", live.tracks.count, next.tracks.count)
            compare("Clips", live.tracks.reduce(0) { $0 + $1.regions.count }, next.tracks.reduce(0) { $0 + $1.regions.count })
            compare("Ranges", live.namedRanges.count, next.namedRanges.count)
            compare("Muted", live.tracks.filter(\.muted).count, next.tracks.filter(\.muted).count)
            compare("Solo", live.tracks.filter(\.solo).count, next.tracks.filter(\.solo).count)
            compare("Markers", live.projectCues.count, next.projectCues.count)
            let liveTracks = Dictionary(live.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if next.masterGainDB != live.masterGainDB || next.tracks.contains(where: { track in
                guard let previous = liveTracks[track.id] else { return false }
                return previous.gainDB != track.gainDB || previous.pan != track.pan || previous.depth != track.depth
            }) { parts.append("Mix levels or positions changed") }
            // Clip positions and fades are value metadata. No sample buffers
            // or plug-in state need to be rendered on the main actor.
            let changed = Set(live.tracks.flatMap(\.regions)).symmetricDifference(Set(next.tracks.flatMap(\.regions)))
            if !changed.isEmpty {
                let count = Set(changed.map(\.id)).count
                parts.append(count == 1 ? "One clip changed" : count.formatted() + " clips changed")
            }
        default:
            parts.append("Document type changes")
        }
        return parts.joined(separator: " · ")
    }

    var missingTail: String? {
        for (label, duration) in [("Selected", selected.historyDuration), ("Current", current.historyDuration)] {
            if duration < passage.upperBound {
                let end = Duration.seconds(duration).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3)))
                return label + " ends at " + end + ". The rest of the preview has no audio in this version."
            }
        }
        return nil
    }
}

extension DocumentUndoHistory.AudioSnapshot {
    /// Prepare an independent, unsaved document. Add it to the document
    /// controller only after the full snapshot has been installed.
    @MainActor func makeCopy(named name: String) throws -> NSDocument {
        switch self {
        case .waveform(let audio, let position, let selection):
            let document = SoundDocument()
            document.fileType = "com.microsoft.waveform-audio"
            document.displayName = name
            document.makeWindowControllers()
            guard let editor = document.session else {
                document.close()
                throw ToolFailure.problem("The copied audio could not be opened.")
            }
            editor.change(to: audio, playhead: min(audio.frameCount, max(0, position)),
                          selected: selection.clamped(to: 0..<audio.frameCount), name: "Copy Version")
            return document
        case .timeline(let project, let position, let selection):
            let document = TimelineDocument()
            document.fileType = SoundDocument.projectType
            document.displayName = name
            document.makeWindowControllers()
            guard let editor = document.session, editor.commit(project, action: "Copy Version") else {
                document.close()
                throw ToolFailure.problem("The copied project could not be opened.")
            }
            editor.selection = selection.clamped(to: 0..<project.duration)
            editor.seek(min(max(position, 0), project.duration), announce: false)
            return document
        }
    }
}
