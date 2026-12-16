import Foundation
import Observation

extension DocumentUndoHistory.AudioSnapshot {
    var historyFrameCount: Int {
        switch self {
        case let .waveform(clip, _, _): clip.frameCount
        case let .timeline(project, _, _): project.duration
        }
    }

    var historySampleRate: Double {
        switch self {
        case let .waveform(clip, _, _): clip.sampleRate
        case let .timeline(project, _, _): project.sampleRate
        }
    }

    var historyDuration: Double { Double(historyFrameCount) / historySampleRate }

    var historyPosition: Int {
        switch self {
        case let .waveform(_, position, _), let .timeline(_, position, _): position
        }
    }

    var historySelection: Range<Int> {
        switch self {
        case let .waveform(_, _, selection), let .timeline(_, _, selection): selection.clamped(to: 0..<historyFrameCount)
        }
    }
}

@MainActor @Observable
final class HistoryPreview {
    enum Side: Equatable { case selected, current }

    nonisolated static let maximumSeconds = 8.0

    private(set) var side: Side?
    private(set) var isPreparing = false
    private(set) var playbackTime: Double?
    private(set) var error: String?

    @ObservationIgnored private let playback: AuditionPlayback
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var playingPassage: Range<Double>?

    init(player: any WaveformPlayback = AudioTransport()) { playback = AuditionPlayback(player) }

    nonisolated static func defaultPassage(for snapshot: DocumentUndoHistory.AudioSnapshot) -> Range<Double> {
        let end = snapshot.historyDuration
        guard end.isFinite, end > 0 else { return 0..<maximumSeconds }
        let selection = snapshot.historySelection
        let rate = snapshot.historySampleRate
        if !selection.isEmpty, selection.count < snapshot.historyFrameCount {
            let start = Double(selection.lowerBound) / rate
            return start..<min(Double(selection.upperBound) / rate, start + maximumSeconds)
        }
        let position = min(end, max(0, Double(snapshot.historyPosition) / rate))
        let start = position < end ? position : max(0, end - maximumSeconds)
        // Leave time beyond the selected version's end available for comparison with a longer current version.
        return start..<(start + maximumSeconds)
    }

    // Each snapshot converts the shared time interval using its own sample rate, then clips
    // it to the available audio.
    nonisolated static func frameRange(for snapshot: DocumentUndoHistory.AudioSnapshot, passage: Range<Double>) -> Range<Int> {
        let rate = snapshot.historySampleRate
        guard rate.isFinite, rate > 0, !passage.isEmpty,
              passage.lowerBound.isFinite, passage.upperBound.isFinite else { return 0..<0 }
        let start = max(0, passage.lowerBound)
        let end = min(passage.upperBound, start + maximumSeconds)
        guard end > start, start < snapshot.historyDuration else { return 0..<0 }
        // Preserve half-open frame boundaries when converting from another snapshot's sample rate.
        func frames(_ time: Double) -> Int {
            Int(exactly: (time * rate).rounded()).map { min(snapshot.historyFrameCount, $0) } ?? snapshot.historyFrameCount
        }
        let lower = frames(start)
        let upper = max(lower, frames(end))
        return lower..<upper
    }

    @concurrent static func render(_ snapshot: DocumentUndoHistory.AudioSnapshot, range: Range<Int>) async throws -> AudioClip {
        try Task.checkCancellation()
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= snapshot.historyFrameCount else {
            throw ToolFailure.problem("This version has no audio at the preview time.")
        }
        switch snapshot {
        case let .waveform(clip, _, _): return clip.sliced(range)
        case let .timeline(project, _, _): return try await TimelineMixer.render(project, within: range)
        }
    }

    // A change of side can reuse the time inside the same passage. Stop the document
    // transport before handing the snapshot to the audition player.
    func play(_ side: Side, snapshot: DocumentUndoHistory.AudioSnapshot, passage: Range<Double>, stopDocumentPlayback: () -> Void) {
        let range = Self.frameRange(for: snapshot, passage: passage)
        guard !range.isEmpty else { return }
        let offset = playingPassage == passage && self.side != side ? playback.position : nil
        stop()
        // Switching versions uses the same absolute sample time. Never
        // restart at zero if the shorter recording has already ended.
        if let offset, offset >= Double(range.count) / snapshot.historySampleRate {
            error = "This version ends before the listening position. Choose an earlier Preview Start."
            return
        }
        UndoHistoryWindows.stopAuditions(except: self)
        stopDocumentPlayback()
        AnalysisWindows.stopAuditions()
        self.side = side
        playingPassage = passage
        isPreparing = true
        error = nil
        let origin = Double(range.lowerBound) / snapshot.historySampleRate

        task = Task { [weak self] in
            do {
                let clip = try await Self.render(snapshot, range: range)
                try Task.checkCancellation()
                try self?.start(clip, at: origin, continuingAt: offset)
                while self?.updatePlaybackTime(origin: origin) == true {
                    try await Task.sleep(for: .milliseconds(50))
                    try Task.checkCancellation()
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                if !(error is CancellationError) { self?.error = error.localizedDescription }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        playback.player.stop()
        playingPassage = nil
        side = nil
        isPreparing = false
        playbackTime = nil
        error = nil
    }

    private func start(_ clip: AudioClip, at origin: Double, continuingAt offset: Double?) throws {
        let length = Double(clip.frameCount) / clip.sampleRate
        let offset = offset.flatMap { $0 < length ? $0 : nil }
        try playback.start(clip, continuing: offset != nil, loop: false, fallbackTime: offset)
        isPreparing = false
        playbackTime = origin + (offset ?? 0)
    }

    private func updatePlaybackTime(origin: Double) -> Bool {
        if let elapsed = playback.position {
            playbackTime = origin + elapsed
            return true
        }
        let interrupted = playback.player.interrupted
        stop()
        if interrupted { error = "The audio output stopped. Check the output device and try the preview again." }
        return false
    }

    isolated deinit {
        task?.cancel()
        playback.player.stop()
    }
}
