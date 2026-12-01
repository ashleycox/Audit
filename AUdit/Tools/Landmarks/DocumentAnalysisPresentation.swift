import AppKit
import Observation

@MainActor @Observable final class DocumentAnalysisPresentation {
    var pane: AnalysisWorkspace?
    var findingsLane: AnalysisWorkspace?
    var focusRequest = 0
    nonisolated init() {}
}

extension NSDocument {
    var analysisPresentation: DocumentAnalysisPresentation? {
        (self as? SoundDocument)?.analysisPresentationState ?? (self as? TimelineDocument)?.analysisPresentationState
    }
}

/// The editor's current target is captured only when starting a contextual action.
/// Browsing an existing analysis must never change the editor's channel or track selection.
@MainActor struct AnalysisEditorTarget {
    let track: UUID?
    let channel: Int?
    let channels: Int
    let extent: Range<Int>
    let selection: Range<Int>
    let supportsSelectedChannels: Bool

    init(_ source: AnalysisSource, track requested: UUID? = nil, workspace: AnalysisWorkspace? = nil) {
        // Reuse an open workspace's scope when called without an explicit track. A track-specific
        // entry point resolves its own extent.
        if let workspace, requested == nil {
            track = workspace.track
            channel = workspace.channel
            channels = source.channelCount(track: workspace.track)
            let target = source.timeline?.project.tracks.first { $0.id == workspace.track }
            extent = 0..<(target?.duration ?? source.duration)
            supportsSelectedChannels = true
        } else if let session = source.timeline {
            let id = requested ?? (session.selectedTracks.count == 1 ? session.selectedTracks.first : nil)
            track = id
            let target = session.project.tracks.first { $0.id == id }
            channels = target.map { session.project.format(of: $0) == .mono ? 1 : 2 } ?? 2
            extent = 0..<(target?.duration ?? (track == nil ? session.duration : 0))
            // Reuse the current side only for the current multichannel target. Opening context actions from a
            // different lane starts from that lane's complete channel set.
            if channels > 1, requested.map(session.selectedTracks.contains) ?? true {
                channel = session.passageChannel == .left ? 0 : session.passageChannel == .right ? 1 : nil
            } else { channel = nil }
            supportsSelectedChannels = true
        } else {
            let editor = source.waveform
            let chosen = editor?.selectedChannels ?? []
            channels = editor?.clip.channelCount ?? 0
            track = nil
            channel = chosen.count == 1 && channels > 1 ? chosen.first : nil
            // | chosen.count == channels|The analysis source represents one channel or all channels. Keep
            // unsupported subset selections from silently expanding to every channel when applying a contextual
            // command.
            supportsSelectedChannels = chosen.count == 1 || chosen.count == channels
            extent = 0..<source.duration
        }
        selection = source.selection.clamped(to: extent)
    }

    func supports(_ command: EditorCommand, source: AnalysisSource) -> Bool {
        guard !extent.isEmpty, source.selection.isEmpty || !selection.isEmpty else { return false }
        if command.quickAnalysisMethod != nil { return true }
        if command == .compareAnalysisChannels { return channels >= 2 }
        guard supportsSelectedChannels else { return false }
        if command == .findSimilarSelection {
            return Self.hasSearchableAudio(outside: selection, duration: extent.upperBound, rate: source.rate)
        }
        return true
    }

    static func hasSearchableAudio(outside example: Range<Int>, duration: Int, rate: Double) -> Bool {
        guard rate > 0, example.lowerBound >= 0, example.upperBound <= duration else { return false }
        let seconds = Double(example.count) / rate
        let outside = max(example.lowerBound, duration - example.upperBound)
        return seconds >= 0.5 && Double(outside) / rate >= min(seconds, 3)
    }

    func configure(_ model: AnalysisWorkspace) {
        model.track = track
        model.channel = channel
        model.markedOnly = !selection.isEmpty && selection != extent
        model.synchronize()
    }
}

extension EditorCommand {
    var quickAnalysisMethod: AnalysisMethod? {
        switch self {
        case .analyseTranscript: .transcript
        case .analyseSpeechActivity: .speech
        case .analyseSounds: .sounds
        case .analyseQuality: .quality
        case .analysePlaybackReview: .review
        case .analyseMusic: .music
        case .analyseLoudness: .loudness
        default: nil
        }
    }
}
