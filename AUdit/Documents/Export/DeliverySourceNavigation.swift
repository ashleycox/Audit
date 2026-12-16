import AppKit

@MainActor final class DeliverySourceNavigation {
    private(set) weak var document: NSDocument?
    private weak var waveform: EditorSession?
    private weak var timeline: TimelineSession?
    private let sampleIdentity: UUID?
    private let timelineRevision: UUID?

    init(document: NSDocument?) {
        let timeline = document?.activeTimeline
        // Capture the representation active at export time. A layered sound may later be displaying
        // its timeline or its waveform.
        let waveform = timeline == nil ? (document as? SoundDocument)?.session : nil
        self.document = document
        self.waveform = waveform
        self.timeline = timeline
        sampleIdentity = waveform?.clip.sampleIdentity
        timelineRevision = timeline?.revision
    }

    func canGo(to report: DeliveryVerification.Report) -> Bool {
        guard let frame = report.sourceFrame else { return false }
        if let timeline, document?.activeTimeline === timeline {
            return timeline.revision == timelineRevision && !timeline.busy && !timeline.recording && !timeline.captureStarting && !timeline.checkingInputs
                && frame < timeline.duration
                && (report.expectation.source.track.map { id in timeline.project.tracks.contains { $0.id == id } } ?? true)
        }
        guard let waveform, let sound = document as? SoundDocument, sound.activeTimeline == nil,
              sound.session === waveform else { return false }
        return !waveform.isBusy && waveform.clip.sampleIdentity == sampleIdentity && frame < waveform.clip.frameCount
    }

    func go(to report: DeliveryVerification.Report) -> Bool {
        guard canGo(to: report), let frame = report.sourceFrame else { return false }
        if let timeline {
            if let track = report.expectation.source.track { timeline.selectTrack(track) }
            timeline.seek(frame)
        } else if let waveform { waveform.seek(to: frame) }
        return true
    }
}
