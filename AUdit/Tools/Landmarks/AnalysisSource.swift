import AppKit

/// A tool stays attached to the document from which it was opened, even if another editor becomes key.
@MainActor final class AnalysisSource {
    weak var document: NSDocument?
    var waveform: EditorSession? { timeline == nil ? (document as? SoundDocument)?.session : nil }
    var timeline: TimelineSession? { document?.activeTimeline }
    var duration: Int { timeline?.duration ?? waveform?.clip.frameCount ?? 0 }
    var rate: Double { timeline?.rate ?? waveform?.clip.sampleRate ?? 1 }
    var position: Int { timeline?.position ?? waveform?.position ?? 0 }
    var selection: Range<Int> { timeline?.selection ?? waveform?.selection ?? 0..<0 }
    var revision: UUID? { timeline?.revision ?? waveform?.clip.sampleIdentity }
    var ready: Bool { duration > 0 && (timeline?.editingAvailable ?? waveform.map { !$0.isBusy } ?? false) }

    init(document: NSDocument) { self.document = document }

    func channelCount(track: UUID?) -> Int {
        if let waveform { return waveform.clip.channelCount }
        if let project = timeline?.project, let selected = project.tracks.first(where: { $0.id == track }) {
            return project.format(of: selected) == .mono ? 1 : 2
        }
        return 2
    }

    // Capture the audio for this document and source scope before a tool starts analysis. Callers
    // use the source revision to guard eventual results.
    func snapshot(track id: UUID?, channel: Int?, stage: AnalysisRecipe.Stage = .rendered) async throws -> AudioClip {
        let clip: AudioClip
        if let timeline {
            var mix = timeline.project
            // This copy retains clip edits, automation, pan and gain. It
            // bypasses the effect chains without modifying the project or
            // asking for plug-ins that will not participate in this render.
            if stage == .bypass {
                mix.masterInserts.removeAll()
                for i in mix.tracks.indices { mix.tracks[i].inserts.removeAll() }
            }
            if let id {
                guard var track = mix.tracks.first(where: { $0.id == id }), track.duration > 0 else {
                    throw ToolFailure.problem("The selected track contains no audio.")
                }
                // A selected stem represents the track itself, including when the track is muted in the mix. Use a
                // copy with the master chain removed so rendering the stem leaves the open project untouched.
                track.muted = false
                track.isolateOutput()
                mix.tracks = [track]
                mix.masterGainDB = 0
                mix.masterInserts = []
                try mix.requireExportPlugins(timeline.unavailablePlugins)
                clip = try await TimelineMixer.renderStem(mix, within: 0..<track.duration)
            } else {
                try mix.requireExportPlugins(timeline.unavailablePlugins)
                clip = try await TimelineMixer.render(mix, within: 0..<mix.duration)
            }
        } else if let waveform {
            let current = waveform.clip
            if stage == .bypass, let dry = current.rack?.dry {
                guard dry.sampleRate == current.sampleRate, dry.channelCount == current.channelCount,
                      dry.frameCount == current.frameCount else {
                    throw ToolFailure.problem("The rack changes the recording’s length or format. Analyse with effects to keep the frame positions aligned.")
                }
                clip = dry
            } else { clip = current }
        }
        else { throw ToolFailure.problem("The source document has closed.") }
        try Task.checkCancellation()
        // Select the requested channel after rendering. For a project, the channel selection describes the
        // rendered stem or mix output.
        if let channel { return try await ChannelEditing.selected(clip, channels: [channel]) }
        return clip
    }

    private func focus(track: UUID?, channel: Int?) {
        if let timeline {
            if let track, timeline.selectedTracks != [track] { timeline.selectTrack(track) }
            if let channel, (0...1).contains(channel) {
                let mono = track.flatMap { id in timeline.project.tracks.first { $0.id == id } }.map { timeline.project.format(of: $0) == .mono } ?? false
                timeline.passageChannel = mono ? .both : (channel == 0 ? .left : .right)
            }
        } else if let waveform, let channel, (0..<waveform.clip.channelCount).contains(channel) {
            waveform.setChannelScope(IndexSet(integer: channel))
        }
    }

    func setSelection(_ range: Range<Int>, track: UUID?, channel: Int? = nil) {
        guard ready, range.lowerBound >= 0, range.upperBound <= duration else { return }
        focus(track: track, channel: channel)
        if let timeline { timeline.selection = range } else { waveform?.select(range) }
    }

    func seek(_ frame: Int, track: UUID? = nil, channel: Int? = nil) {
        guard ready else { return }
        focus(track: track, channel: channel)
        if let timeline { timeline.seek(frame) } else { waveform?.seek(to: frame) }
    }

    func stop() {
        if let timeline { timeline.halt() } else { waveform?.halt() }
    }

    func addCues(_ findings: [AnalysisFinding]) -> Int {
        guard ready else { return 0 }
        let existing = timeline?.project.mixCues ?? waveform?.clip.cuePoints ?? []
        // Seed the occupied frames from existing cues, then reserve each new frame as it is accepted. This
        // also suppresses duplicates in a batch of findings.
        var used = Set(existing.map(\.frame))
        let cues = findings.compactMap { row -> AudioClip.Cue? in
            let frame = row.range.lowerBound
            guard (0...duration).contains(frame), used.insert(frame).inserted else { return nil }
            return .init(frame: frame, name: row.title)
        }
        guard !cues.isEmpty else { return 0 }
        if let timeline {
            var project = timeline.project
            project.projectCues.append(contentsOf: cues)
            project.projectCues.sort { $0.frame < $1.frame }
            guard timeline.commit(project, action: "Add Analysis Markers") else { return 0 }
        } else if let waveform {
            waveform.setCuePoints((existing + cues).sorted { $0.frame < $1.frame }, action: "Add Analysis Markers")
        }
        return cues.count
    }
}
