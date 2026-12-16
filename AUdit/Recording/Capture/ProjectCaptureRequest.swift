import Foundation

/// Everything the hardware boundary needs to begin a project take. Freeze
/// these choices before releasing an input check or preparing a count-in.
/// In particular, a newly proposed track has an ID before it has any clips.
struct ProjectCaptureRequest: Sendable {
    typealias Start = @Sendable (isolated RecordingSession, ProjectCaptureRequest) async throws -> Void

    /// Validate all armed inputs again, including the ones expected to
    /// be skipped. Only the confirmed subset can enter the capture graph.
    let inputs: [ArmedInput]
    let plan: ProjectRecordingPlan
    let rate: Double
    let frame: Int
    let checking: Bool
    let mix: MonitorMix
    let cue: AudioClip?
    let captionLocale: Locale?
    let captionConfidence: Double
    let captionTrack: UUID?
    let warnings: RecordingWarningOptions
    let domain: ProjectPreferences.Domain?
    let destination: Data?
    let lead: RecordingLeadIn
    let cueStarted: RecordingLeadIn.CueStarted

    static let start: Start = { recorder, request in
        try await recorder.start(request.inputs, projectRate: request.rate, at: request.frame, checking: request.checking,
                                 mix: request.mix, cue: request.cue, captionLocale: request.captionLocale,
                                 soundConfidence: request.captionConfidence, captionTrack: request.captionTrack,
                                 warningOptions: request.warnings, projectDomain: request.domain, takeFolder: request.destination,
                                 leadIn: request.lead, cueStarted: request.cueStarted, projectPlan: request.plan)
    }
}
