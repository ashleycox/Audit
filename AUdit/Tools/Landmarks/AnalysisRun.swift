import Foundation

/// The original frame numbers and revision are immutable. Only the mapping
/// to the document now on screen is allowed to change after an edit.
struct AnalysisRun: Identifiable, Codable, Sendable {
    enum State: String {
        case current = "Current", historical = "Historical", changed = "Needs reanalysis"
    }

    var id = UUID()
    let method: AnalysisMethod
    let source: String
    let labels: String
    let track: UUID?
    let tracks: Set<UUID>
    let channel: Int?
    let rate: Double
    let revision: UUID
    let range: Range<Int>
    var mapped: Range<Int>?
    let recipe: AnalysisRecipe
    let recipeName: String
    let count: Int
    let rows: Set<UUID>
    let query: String?
    let example: Range<Int>?
    let summary: String
    let changedRecipe: Bool

    func state(on revision: UUID?) -> State {
        guard mapped != nil else { return .changed }
        return self.revision == revision ? .current : .historical
    }

    var scope: String {
        let boundaries = EditorTime.string(frame: range.lowerBound, rate: rate) + "–" + EditorTime.string(frame: range.upperBound, rate: rate)
        return [source, labels, boundaries, channel.map { "Channel \($0 + 1)" } ?? "All channels",
                recipe.stage.rawValue, "Rev " + revision.uuidString.prefix(8)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Do not translate stale coordinates to guessed positions. For a
    /// multitrack run every analysed track must agree on the translation.
    func relocated(_ move: (Range<Int>, UUID?) -> Range<Int>?) -> Self {
        guard let mapped else { return self }
        var updated = self
        if tracks.isEmpty { updated.mapped = move(mapped, track) }
        else {
            let locations = tracks.map { move(mapped, $0) }
            updated.mapped = Set(locations).count == 1 ? locations.first ?? nil : nil
        }
        return updated
    }
}

extension AnalysisWorkspace {
    /// Derived words and speaker turns use the parent transcription's
    /// provenance. A hand-written caption never borrows an unrelated run.
    func runForRow(_ id: UUID?, range: Range<Int>?, track: UUID?) -> AnalysisRun? {
        guard let id else { return nil }
        if let run = results.runs.last(where: { $0.rows.contains(id) }) { return run }
        guard let selected, selected.id == id, [.word, .speakerTurn].contains(selected.kind),
              let range, let caption = results.captions.first(where: {
            $0.range.overlaps(range) && $0.sourceTrack == track && $0.kind == .transcript
        }) else { return nil }
        return results.runs.last { $0.rows.contains(caption.id) }
    }

    /// A typed or imported caption has no detector recipe. Report its
    /// actual document scope rather than attributing it to the last check.
    var unattributedScope: String? {
        let range: Range<Int>
        let label: String?
        if tab == .captions, let row = results.captions.first(where: { $0.id == captionSelection }) {
            range = row.range
            label = row.sourceLabel
        } else if tab == .findings, let selected {
            range = selected.range
            label = source.timeline?.project.tracks.first { $0.id == selected.trackID }?.name
        } else { return nil }
        let sourceLabel = label ?? (source.timeline == nil ? "Waveform" : "Mix")
        let channels = channel.map { "Channel \($0 + 1)" } ?? "All channels"
        let revision = source.revision.map { "Rev " + $0.uuidString.prefix(8) } ?? ""
        return [sourceLabel, "Frames \(range.lowerBound)–\(range.upperBound)", channels, revision,
                "No saved criteria"].joined(separator: " · ")
    }

    var displayedRun: AnalysisRun? {
        switch tab {
        case .measurements:
            if measurement == .loudness { return results.runs.last { $0.method == .loudness } }
            return results.runs.last { $0.method == .quality || ($0.method == .review && !$0.recipe.quality.checks.isEmpty) }
        case .findings:
            if let selected { return runForRow(selected.id, range: selected.range, track: selected.trackID) }
        case .captions:
            if let row = results.captions.first(where: { $0.id == captionSelection }) {
                return runForRow(row.id, range: row.range, track: row.sourceTrack)
            }
            return results.runs.last { [.transcript, .tracks, .review, .sounds].contains($0.method) }
        case .playback:
            if let event = playbackEvents.first(where: { $0.range.contains(captionPosition) }) {
                return runForRow(event.id, range: event.range, track: event.trackID)
            }
        case .commands: return nil
        }
        return results.runs.last
    }

    func canReturn(to run: AnalysisRun) -> Bool {
        guard current, !busy, run.track == track, run.channel == channel, run.recipe.stage == stage,
              results.runs.contains(where: { $0.id == run.id && $0.mapped == run.mapped }),
              let mapped = run.mapped, !mapped.isEmpty, mapped.lowerBound >= 0, mapped.upperBound <= source.duration else { return false }
        return run.tracks.isSubset(of: Set(source.timeline?.project.tracks.map(\.id) ?? []))
    }

    func selectRun(_ run: AnalysisRun) {
        guard canReturn(to: run), let mapped = run.mapped else { return }
        if !run.tracks.isEmpty { source.timeline?.selectedTracks = run.tracks }
        source.setSelection(mapped, track: track, channel: channel)
        status = "Selected the measured passage."
    }

    /// A run with changed audio can only be repeated over a new explicit
    /// selection. Reference files must be chosen again and are never
    /// retained as paths or security-scoped bookmarks in analysis archives.
    func canRepeat(_ run: AnalysisRun, marked: Bool) -> Bool {
        guard current, !busy, run.method != .recording, AnalysisMethod.supported.contains(run.method) else { return false }
        if marked {
            guard !source.selection.isEmpty, run.track == track else { return false }
            return run.method != .tracks || !run.tracks.isEmpty && run.tracks.isSubset(of: Set(source.timeline?.project.tracks.map(\.id) ?? []))
        }
        return canReturn(to: run) && (run.method != .similar || run.revision == source.revision && run.example != nil)
    }

    func repeatRun(_ row: AnalysisRun, marked: Bool) {
        guard canRepeat(row, marked: marked) else { return }
        let bounds = marked ? source.selection : (row.method == .similar ? row.example : row.mapped)
        guard let bounds else { return }
        run(row.method, topic: row.query, bounds: bounds, tracks: row.tracks)
    }
}
