import AppKit
import Observation

enum AnalysisTab: String, CaseIterable {
    case findings = "Findings", captions = "Captions", playback = "Playback", measurements = "Measurements", commands = "Commands"
}

enum AnalysisMeasurement: String, CaseIterable {
    case recordingQuality = "Recording Quality"
    case loudness = "Loudness and True Peak"
}

enum AnalysisMethod: String, CaseIterable, Identifiable, Codable, Sendable {
    case transcript = "Transcribe Speech", tracks = "Transcribe Selected Tracks", speech = "Speech and Room Tone", sounds = "Recognise Sounds"
    case review = "Prepare Playback Review", quality = "Recording Quality", strongest = "Find Loudest Passage", music = "Musical Structure", similar = "Find Similar Sounds"
    case recording = "Match a Reference Recording", topic = "Find a Topic", takes = "Find Repeated Takes", chapters = "Suggest Chapters"
    case loudness = "Loudness and True Peak"
    var id: Self { self }

    static var quickCommands: [EditorCommand] {
        var commands: [EditorCommand] = [.analyseTranscript, .analyseSpeechActivity, .analyseSounds, .analyseQuality, .analysePlaybackReview, .analyseLoudness]
        if #available(macOS 27, *) { commands.append(.analyseMusic) }
        return commands
    }
    static var supported: [Self] {
        allCases.filter { method in
            if method == .music { if #available(macOS 27, *) { return true }; return false }
            return true
        }
    }
}

struct AnalysisResults {
    var rows: [AnalysisFinding] = []
    var captions: [AudioLandmark] = []
    var quality: RecordingQualityReport?
    var reviews: [UUID: FindingReviewRecord] = [:]
    var runs: [AnalysisRun] = []
    var loudness: LoudnessReport?

    // Keep findings, captions, and review records only when their source audio has a known destination.
    // The recording quality report describes the old measured span as a whole and is dropped on
    // relocation.
    func relocated(_ move: (Range<Int>, UUID?) -> Range<Int>?) -> Self {
        var rows = rows.compactMap { row -> AnalysisFinding? in
            guard let bounds = move(row.range, row.trackID) else { return nil }
            var kept = row; kept.range = bounds
            return kept
        }
        let captions = captions.flatMap { row -> [AudioLandmark] in
            guard let bounds = move(row.range, row.sourceTrack) else {
                // A cut or move can divide a sentence. Keep intact timed
                // words in contiguous groups and discard only missing words.
                guard row.kind == .transcript, !row.words.isEmpty else { return [] }
                var groups = [[TranscriptWord]]()
                var previous: Int?
                for var word in row.words {
                    guard let next = move(word.range, row.sourceTrack) else { previous = nil; continue }
                    let shift = next.lowerBound - word.range.lowerBound
                    if previous != shift { groups.append([]) }
                    word.range = next
                    groups[groups.count - 1].append(word)
                    previous = shift
                }
                return groups.compactMap { words in
                    guard let first = words.first, let last = words.last,
                          first.range.lowerBound < last.range.upperBound else { return nil }
                    var fragment = row
                    fragment.id = UUID()
                    fragment.range = first.range.lowerBound..<last.range.upperBound
                    fragment.words = words
                    fragment.text = words.map(\.text).joined(separator: " ")
                    fragment.alternatives = []
                    fragment.translation = nil
                    fragment.translationLanguage = nil
                    fragment.confidence = nil
                    rows += AnalysisWorkspace.rows([fragment])
                    return fragment
                }
            }
            let delta = bounds.lowerBound - row.range.lowerBound
            var kept = row; kept.range = bounds
            // The map accepts contiguous ranges with a single translation. Every timed word in the relocated
            // caption therefore moves by the same delta.
            kept.words = row.words.map { word in
                var next = word
                next.range = (word.range.lowerBound + delta)..<(word.range.upperBound + delta)
                return next
            }
            return [kept]
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        let movedReviews = reviews.compactMapValues { record -> FindingReviewRecord? in
            guard let bounds = move(record.range, record.trackID) else { return nil }
            var kept = record
            kept.range = bounds
            return kept
        }
        return .init(rows: rows, captions: captions, reviews: movedReviews, runs: runs.map { $0.relocated(move) })
    }
}

@MainActor @Observable final class AnalysisWorkspace {
    struct SourceKey: Hashable {
        let revision: UUID?
        let track: UUID?
        let channel: Int?
        var stage: AnalysisRecipe.Stage = .rendered
    }
    let source: AnalysisSource
    var stage = AnalysisRecipe.Stage.rendered
    var captionSelection: UUID?
    private var retainHistory: Bool { WorkPrivacy.enabled(WorkPrivacy.analysis, in: defaults) }
    let defaults: UserDefaults
    var track: UUID?
    var channel: Int?
    var method: AnalysisMethod = .transcript
    var markedOnly = false
    var query = "" { didSet { if oldValue != query { rebuildList() } } }
    var kind: AnalysisKind? { didSet { if oldValue != kind { rebuildList() } } }
    var reviewFilter: FindingReview? { didSet { if oldValue != reviewFilter { rebuildList() } } }
    var proposal: AnalysisRequest?
    var request = "" { didSet { proposal = nil } }
    @ObservationIgnored private var activity: DocumentActivity?
    var status = "Choose an analysis to begin." { didSet { activity?.update(status) } }
    var selectedID: UUID?
    private(set) var visible: [AnalysisFinding] = []
    private var visibleByTrack: [UUID?: [AnalysisFinding]] = [:]
    private var visibleIndices: [UUID: Int] = [:]
    private(set) var results = AnalysisResults() { didSet { indexNeedsUpdate = true } }
    @ObservationIgnored private var indexNeedsUpdate = true
    private(set) var turns: [AnalysisFinding] = []
    private(set) var playbackEvents: [AnalysisFinding] = []
    @ObservationIgnored private var playbackEnds: [Int] = []
    func playbackEventsAt(_ position: Int, end: Int) -> [AnalysisFinding] {
        // Use cumulative end frames to skip all events that have already ended, even when overlapping events
        // have different durations. The caller's end index bounds rows whose start has already been reached.
        let start = playbackEnds.partitioningIndex { $0 > position }
        guard start < end, end <= playbackEvents.count else { return [] }
        return playbackEvents[start..<end].filter { $0.range.contains(position) }
    }
    private(set) var busy = false
    private(set) var lastAnalysisMessage: String?
    private(set) var operationError: String?
    private(set) var previewing = false
    private(set) var previewPosition = 0
    var dialogueFocus = false
    var tab = AnalysisTab.findings
    var measurement = AnalysisMeasurement.recordingQuality
    var clippingRepair: AnalysisClippingRepair?
    let stagedEdits = StagedEdits()
    var loudnessReport: LoudnessReport? { results.loudness }
    /// Store the browsing context with the decision. Changing a filter
    /// between a decision and its undo must not strand the restored row.
    private struct ReviewScope {
        let query: String
        let kind: AnalysisKind?
        let filter: FindingReview?
    }
    private var reviewScope: ReviewScope { .init(query: query, kind: kind, filter: reviewFilter) }
    private struct Change {
        let action: String
        let results: AnalysisResults
        let selection: UUID?
        var editing: UUID?
        var review: ReviewScope?
    }
    // Group keystrokes only while one caption field retains focus. One
    // analysis undo should restore the spelling at the start of the edit.
    var captionTyping: UUID?
    private var undone: [Change] = []
    private var redone: [Change] = []
    var undoLabel: String { "Undo " + (undone.last?.action ?? "Analysis Change") }
    var redoLabel: String { "Redo " + (redone.last?.action ?? "Analysis Change") }
    var canUndoAnalysis: Bool { current && !busy && !undone.isEmpty }
    var canUndoDecision: Bool { canUndoAnalysis && undone.last?.review != nil }
    var canRedoAnalysis: Bool { current && !busy && !redone.isEmpty }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private let transport: any WaveformPlayback
    @ObservationIgnored private var operationID = UUID()
    @ObservationIgnored private var clip: AudioClip?
    @ObservationIgnored private var previousWaveform: AudioClip?
    @ObservationIgnored private var previousProject: TimelineProject?
    @ObservationIgnored private var waveSnapshots: [UUID: AudioClip] = [:]
    @ObservationIgnored private var projectSnapshots: [UUID: TimelineProject] = [:]
    @ObservationIgnored private var history: [(SourceKey, AnalysisResults)] = []
    private(set) var loadedKey: SourceKey?
    var key: SourceKey { .init(revision: source.revision, track: track, channel: channel, stage: stage) }
    var current: Bool { loadedKey == key && source.ready }
    var selectedIndex: Int? { selectedID.flatMap { visibleIndices[$0] } }
    var selected: AnalysisFinding? { selectedIndex.map { visible[$0] } }
    var captionPosition: Int { previewing ? previewPosition : source.position }
    var limit: Int { min(200, max(1, defaults.object(forKey: "analysis.resultLimit") as? Int ?? 24)) }

    var hasFindingFilters: Bool { kind != nil || !query.isEmpty || reviewFilter != nil }

    func clearFindingFilters() {
        kind = nil
        query = ""
        reviewFilter = nil
    }

    func reviewStatus(of id: UUID) -> FindingReview { results.reviews[id]?.state ?? .toReview }

    func findingValue(_ row: AnalysisFinding) -> String {
        let confidence = row.confidence.map { "confidence " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""
        return [row.detail, confidence, reviewStatus(of: row.id).title].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func canSetReview(_ review: FindingReview) -> Bool {
        guard current, !busy, let selected else { return false }
        return reviewStatus(of: selected.id) != review
    }

    var pendingCount: Int { visible.count { reviewStatus(of: $0.id) == .toReview } }

    var reviewPosition: String {
        let count = pendingCount
        let prefix = selectedIndex.map { "\($0 + 1) of \(visible.count) · " } ?? ""
        return prefix + "\(count) unresolved" + (hasFindingFilters ? " in filter" : "")
    }

    /// Capture the candidate order before the active filter removes the
    /// current row. After a repair both the row and its neighbours can be
    /// gone, so resolve these IDs against the refreshed list at completion.
    func pendingAfter(_ id: UUID) -> [UUID] {
        guard let index = visibleIndices[id] else { return [] }
        let order = visible[(index + 1)...] + visible[..<index]
        return order.compactMap { reviewStatus(of: $0.id) == .toReview ? $0.id : nil }
    }

    func resumeReview(_ candidates: [UUID], message: String) {
        let next = candidates.first { visibleIndices[$0] != nil && reviewStatus(of: $0) == .toReview }
        if let next { selectedID = next }
        let remaining = pendingCount
        let progress: String
        if remaining == 0 {
            progress = hasFindingFilters ? "No unresolved findings in this filter." : "Review complete."
        } else if let next, let index = visibleIndices[next] {
            progress = "Next, " + visible[index].title + ". " + reviewPosition + "."
        } else {
            progress = reviewPosition + "."
        }
        status = message + " " + progress
    }

    var canSkipFinding: Bool {
        guard current, !busy, let selectedID else { return false }
        return visible.contains { $0.id != selectedID && reviewStatus(of: $0.id) == .toReview }
    }

    func skipFinding() {
        guard current, !busy, let selected else { return }
        let candidates = pendingAfter(selected.id)
        guard !candidates.isEmpty else {
            status = "No other unresolved finding" + (hasFindingFilters ? " in this filter." : ".")
            return
        }
        stopPreview()
        resumeReview(candidates, message: "Skipped " + selected.title + ".")
    }

    func setReview(_ review: FindingReview, for id: UUID) {
        guard current, !busy, let index = visibleIndices[id], reviewStatus(of: id) != review else { return }
        let finding = visible[index]
        let wasSelected = selectedID == id
        let candidates = wasSelected ? pendingAfter(id) : []
        if wasSelected { stopPreview() }
        saveUndo("Finding Decision", decision: true)
        // A review change can affect the visible filter but leaves timed playback rows alone. Preserve the
        // existing index invalidation flag so changing review state does not invalidate the index by itself.
        let needsIndex = indexNeedsUpdate
        results.reviews[id] = review == .toReview ? nil : FindingReviewRecord(review, finding: finding, sourceTrack: track)
        indexNeedsUpdate = needsIndex
        if reviewFilter != nil {
            rebuildList()
            if wasSelected, !visible.isEmpty { selectedID = visible[min(index, visible.count - 1)].id }
        }
        let decision = "\(finding.title): \(review.title)."
        if wasSelected && review != .toReview { resumeReview(candidates, message: decision) }
        else { status = decision }
    }

    func laneRows(for track: UUID?, includesMix: Bool = false) -> [AnalysisFinding] {
        guard current else { return [] }
        guard let track else { return visible }
        let rows = visibleByTrack[track, default: []]
        return includesMix ? rows + visibleByTrack[nil, default: []] : rows
    }

    func selectInLane(_ id: UUID) {
        guard current, !busy, let index = visibleIndices[id] else { return }
        selectedID = id
        status = visible[index].accessibleTitle(rate: source.rate)
    }

    func preference(_ key: String, default fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let value = defaults.object(forKey: key) as? NSNumber, range.contains(value.doubleValue) else { return fallback }
        return value.doubleValue
    }

    init(document: NSDocument, defaults: UserDefaults = .standard, transport: any WaveformPlayback = AudioTransport()) {
        source = AnalysisSource(document: document)
        self.defaults = defaults
        self.transport = transport
        stage = AnalysisRecipe(defaults).stage
        dialogueFocus = defaults.bool(forKey: "analysis.dialogueFocus")
        synchronize()
    }

    func synchronize() {
        restoreReview()
        if let track, source.timeline?.project.tracks.contains(where: { $0.id == track }) != true {
            self.track = nil
            channel = nil
        }
        if let channel, channel < 0 || channel >= source.channelCount(track: track) { self.channel = nil }
        let latest = key
        // Source identity and scope determine whether existing analysis can be reused. Synchronize
        // only when that key changes.
        guard loadedKey != latest else { return }
        cancel()
        stopPreview()
        clippingRepair = nil
        if !retainHistory {
            // This setting concerns automatic in-memory recall. Explicitly
            // saved analyses and the open editor's undo stack are separate.
            history.removeAll()
            waveSnapshots.removeAll()
            projectSnapshots.removeAll()
        } else if let loadedKey {
            history.removeAll { $0.0 == loadedKey }
            history.append((loadedKey, results))
            // Keep every source in the current revision, plus the last six earlier revisions.
            let revisions = history.reversed().reduce(into: [UUID?]()) { keys, entry in
                if !keys.contains(entry.0.revision) { keys.append(entry.0.revision) }
            }
            let keep = Set(revisions.prefix(7)).union([latest.revision])
            history.removeAll { !keep.contains($0.0.revision) }
            if let id = loadedKey.revision {
                waveSnapshots[id] = previousWaveform
                projectSnapshots[id] = previousProject
            }
            waveSnapshots = waveSnapshots.filter { keep.contains($0.key) }
            projectSnapshots = projectSnapshots.filter { keep.contains($0.key) }
        }
        let oldKey = loadedKey
        // An exact match restores findings for a revisited revision and scope. Otherwise try relocating from
        // the most recent stored results for the same track and channel using the old and new source
        // snapshots.
        if let saved = history.last(where: { $0.0 == latest }) { results = saved.1 }
        else if let (older, stored) = history.last(where: { $0.0.channel == channel && $0.0.track == track && $0.0.stage == stage }), let revision = older.revision {
            if let before = waveSnapshots[revision], let after = source.waveform?.clip, before.sampleRate == after.sampleRate {
                let map = AnalysisSpanMap(from: before, to: after)
                results = stored.relocated { range, _ in map.relocated(range) }
            } else if let before = projectSnapshots[revision], let after = source.timeline?.project {
                // One results snapshot can contain findings from several tracks. Build each remap once, using the
                // row's source track when present, and reuse it for all of that track's ranges.
                var maps: [UUID?: TimelineAnalysisSpanMap] = [:]
                results = stored.relocated { range, sourceTrack in
                    let id = sourceTrack ?? track
                    if maps[id] == nil { maps[id] = TimelineAnalysisSpanMap(from: before, to: after, track: id) }
                    return maps[id]?.relocated(range)
                }
            } else { results = AnalysisResults() }
        } else { results = AnalysisResults() }
        lastAnalysisMessage = nil
        operationError = nil
        if oldKey != nil { status = "Source changed. Run analysis to update changed passages." }
        previousWaveform = retainHistory ? source.waveform?.clip : nil
        previousProject = retainHistory ? source.timeline?.project : nil
        loadedKey = latest
        clip = nil
        proposal = nil
        undone.removeAll(); redone.removeAll()
        rebuildList()
    }

    func rebuildList() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if indexNeedsUpdate {
            turns = TranscriptTurns.findings(in: results.captions)
            playbackEvents = (results.rows.filter { [.transcript, .sound, .overload, .dropout, .imbalance, .pause, .levelChange].contains($0.kind) } + turns)
                .sorted { ($0.range.lowerBound, $0.title) < ($1.range.lowerBound, $1.title) }
            // Rows are ordered by their start frames. Store the maximum end seen so far at every index to give
            // the playback lookup a monotonic boundary for overlapping rows.
            var lastEnd = 0
            playbackEnds = playbackEvents.map { lastEnd = max(lastEnd, $0.range.upperBound); return lastEnd }
            indexNeedsUpdate = false
        }
        var rows = results.rows + turns
        if kind == .word && needle.isEmpty {
            rows = results.captions.flatMap { row in row.words.enumerated().map { index, word in
                AnalysisFinding(id: TranscriptSearch.wordID(in: row.id, at: index), kind: .word, range: word.range, title: word.text,
                                detail: row.sourceLabel ?? "", confidence: word.confidence, trackID: row.sourceTrack)
            } }
        }
        if let kind { rows = rows.filter { $0.kind == kind } }
        if !needle.isEmpty {
            rows = rows.filter { ($0.title + " " + $0.detail + " " + $0.kind.label).localizedStandardContains(needle) }
            if kind == nil || kind == .word || kind == .transcript {
                // Phrase hits come from timed words and can span captions. Merge them with title and detail matches
                // so literal filtering still finds non-transcript rows.
                rows = TranscriptSearch.phrases(needle, in: results.captions) + rows
            }
        }
        if let reviewFilter { rows = rows.filter { reviewStatus(of: $0.id) == reviewFilter } }
        let order = results.runs.last?.recipe.order ?? .time
        visible = rows.sorted { left, right in
            switch order {
            case .category where left.kind != right.kind: return left.kind.label < right.kind.label
            case .confidence where left.confidence != right.confidence: return (left.confidence ?? -1) > (right.confidence ?? -1)
            default: return (left.range.lowerBound, left.kind == .word ? 0 : 1, left.title) <
                (right.range.lowerBound, right.kind == .word ? 0 : 1, right.title)
            }
        }
        visibleIndices = Dictionary(visible.indices.map { (visible[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        visibleByTrack = Dictionary(grouping: visible) { $0.trackID ?? track }
        if selectedIndex == nil { selectedID = visible.first?.id }
    }

    func interpret() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        work("Interpreting request") { [self] in
            let result = try await AnalysisLanguage.interpret(text)
            try validateOperation()
            // Interpretation completes asynchronously. Leave newer input alone if the request was
            // edited while the model was working.
            guard text == request.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            proposal = result
            status = result.title
        }
    }

    func showMeasured(_ measurement: AnalysisFinding) {
        var finding = measurement
        finding.channel = finding.channel ?? channel
        finding.trackID = finding.trackID ?? track
        removeFindings { $0.kind == .measurement && $0.title == finding.title }
        results.rows.append(finding)
        query = ""; kind = .measurement
        rebuildList()
        selectedID = finding.id
        source.seek(finding.range.lowerBound, track: finding.trackID, channel: finding.channel)
        status = finding.detail
    }

    private func saveUndo(_ action: String = "Analysis Change", editing: UUID? = nil, decision: Bool = false) {
        if let editing, undone.last?.editing == editing, undone.last?.action == action, redone.isEmpty { return }
        undone.append(Change(action: action, results: results, selection: selectedID, editing: editing, review: decision ? reviewScope : nil))
        if undone.count > 20 { undone.removeFirst() }
        redone.removeAll()
    }

    private func removeFindings(where predicate: (AnalysisFinding) -> Bool) {
        var removed: Set<UUID> = []
        results.rows.removeAll { row in
            guard predicate(row) else { return false }
            removed.insert(row.id)
            return true
        }
        if !removed.isEmpty { results.reviews = results.reviews.filter { !removed.contains($0.key) } }
    }

    func undoAnalysis() {
        guard canUndoAnalysis, let previous = undone.popLast() else { return }
        redone.append(Change(action: previous.action, results: results, selection: selectedID,
                              review: previous.review == nil ? nil : reviewScope))
        results = previous.results
        if let scope = previous.review { query = scope.query; kind = scope.kind; reviewFilter = scope.filter }
        selectedID = previous.selection
        rebuildList()
        status = "Undid " + previous.action + "."
    }

    func redoAnalysis() {
        guard canRedoAnalysis, let next = redone.popLast() else { return }
        undone.append(Change(action: next.action, results: results, selection: selectedID,
                              review: next.review == nil ? nil : reviewScope))
        results = next.results
        if let scope = next.review { query = scope.query; kind = scope.kind; reviewFilter = scope.filter }
        selectedID = next.selection
        rebuildList()
        status = "Redid " + next.action + "."
    }

    func rename(_ row: AnalysisFinding, as name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current, !busy, !name.isEmpty, [.section, .segment, .phrase, .chapter].contains(row.kind),
              let i = results.rows.firstIndex(where: { $0.id == row.id }), results.rows[i].title != name else { return }
        saveUndo("Rename Finding")
        results.rows[i].title = name
        rebuildList()
        status = "Renamed finding."
    }

    func addCueHere(_ name: String) {
        let start = source.position
        addCues([.init(kind: .chapter, range: start..<start, title: name)])
    }

    func captionFrameCount(for caption: AudioLandmark) -> Int {
        guard let timeline = source.timeline else { return source.duration }
        let tracks = timeline.project.tracks
        let scopeEnd = track.map { id in tracks.first { $0.id == id }?.duration ?? 0 } ?? source.duration
        guard let id = caption.sourceTrack, id != track else { return scopeEnd }
        return min(scopeEnd, tracks.first { $0.id == id }?.duration ?? 0)
    }

    func movePassage(_ move: TimelinePassageMove) throws {
        guard let timeline = source.timeline, current, !busy, move.targets == timeline.selectedTracks,
              move.input == source.selection else { throw AudioEditError.invalidRange }
        let project = try move.applying(to: timeline.project)
        let updated = results.relocated { span, speaker in move.relocated(span, on: speaker ?? track) }
        stopPreview()
        guard timeline.commit(project, action: "Move Spoken Passage") else { throw AudioEditError.invalidRange }
        timeline.selection = move.output
        timeline.position = move.output.lowerBound
        synchronize()
        results = updated
        rebuildList()
        status = "Moved the passage to frame " + String(move.output.lowerBound) + "."
        timeline.speech.speak(status)
    }

    func editCaptions(_ captions: [AudioLandmark]) {
        guard current, !busy, results.captions != captions else { return }
        // Revalidate timing only when bounds or source track change. Existing captions can still be corrected
        // in place without revalidating their original timing.
        let previous = Dictionary(uniqueKeysWithValues: results.captions.map { ($0.id, $0) })
        guard captions.allSatisfy({ row in
            if let old = previous[row.id], row.range == old.range, row.sourceTrack == old.sourceTrack { return true }
            return !row.range.isEmpty && row.range.lowerBound >= 0 && row.range.upperBound <= captionFrameCount(for: row)
        }) else {
            status = "Caption bounds must fit the source recording."
            return
        }
        let timing = captions.contains { previous[$0.id]?.range != $0.range }
        let wording = captions.contains { previous[$0.id]?.text != $0.text }
        let action = timing ? "Change Caption Timing" : (wording ? "Correct Caption Text" : "Change Translation")
        saveUndo(action, editing: timing ? nil : captionTyping)
        let next = Dictionary(uniqueKeysWithValues: captions.map { ($0.id, $0) })
        let changed = Set(previous.keys).union(next.keys).filter { id in
            let old = previous[id], new = next[id]
            return old?.text != new?.text || old?.words != new?.words || old?.range != new?.range ||
                old?.sourceTrack != new?.sourceTrack || old?.sourceLabel != new?.sourceLabel || old?.kind != new?.kind
        }
        results.captions = captions
        if !changed.isEmpty {
            // Use both old and new caption locations. A moved or deleted caption can invalidate derived findings
            // and review records at frames no longer present in the updated list.
            let affected = changed.flatMap { id in [previous[id], next[id]].compactMap { $0 } }
            let transcriptEdits = affected.filter { $0.kind == .transcript }.map(\.range)
            let trackEdits = affected.filter { $0.kind == .transcript }
            results.reviews = results.reviews.filter { id, review in
                guard !changed.contains(id) else { return false }
                return !review.dependsOnTranscript || !trackEdits.contains { caption in
                    (review.trackID == nil || caption.sourceTrack == nil || review.trackID == caption.sourceTrack) &&
                        caption.range.overlaps(review.range)
                }
            }
            removeFindings { row in
                if changed.contains(row.id) { return true }
                if row.kind == .retake { return !transcriptEdits.isEmpty }
                return (row.kind == .topic || row.kind == .chapter) && transcriptEdits.contains(where: { $0.overlaps(row.range) })
            }
            results.rows += Self.rows(captions.filter { changed.contains($0.id) })
        }
        rebuildList()
        status = timing ? "Caption timing changed. Audio is unchanged." :
            (wording ? "Caption corrected. Timing and audio are unchanged." : "Translation updated. Timing and audio are unchanged.")
    }

    /// The edit has committed, but the recorder may still be closing its input.
    func importRecording(_ incoming: [AudioLandmark]) {
        synchronize()
        let valid = incoming.filter { !$0.range.isEmpty && $0.range.lowerBound >= 0 && $0.range.upperBound <= source.duration }
        guard !valid.isEmpty else { return }
        // Merge recorded findings into the project-wide view and each affected track view. Update the visible
        // state immediately only when its key matches the destination.
        let tracks = Set(valid.map(\.sourceTrack)).union([nil])
        for track in tracks {
            let target = SourceKey(revision: source.revision, track: track, channel: nil)
            let relevant = valid.filter { track == nil || $0.sourceTrack == track }
            let index = history.firstIndex { $0.0 == target }
            var merged = target == key ? results : (index.map { history[$0].1 } ?? AnalysisResults())
            var seen = Set(merged.rows.map(\.id))
            let added = relevant.filter { seen.insert($0.id).inserted }
            merged.rows += Self.rows(added)
            merged.captions += added
            merged.captions.sort { $0.range.lowerBound < $1.range.lowerBound }
            if target == key {
                results = merged
                if !added.isEmpty { status = "Added recorded captions and sounds." }
                rebuildList()
            } else if retainHistory {
                if let index { history[index].1 = merged }
                else { history.append((target, merged)) }
            }
        }
    }

    nonisolated static func rows(_ landmarks: [AudioLandmark]) -> [AnalysisFinding] {
        landmarks.compactMap { row in
            guard let kind = AnalysisKind(rawValue: row.kind.rawValue) else { return nil }
            return .init(id: row.id, kind: kind, range: row.range, title: row.text, detail: row.sourceLabel ?? "", confidence: row.confidence, trackID: row.sourceTrack)
        }
    }

    func run(_ method: AnalysisMethod, reference: URL? = nil, find queryAfter: String? = nil, topic: String? = nil,
             bounds: Range<Int>? = nil, tracks requestedTracks: Set<UUID>? = nil) {
        guard !busy else { return }
        let recipe = AnalysisRecipe(defaults)
        let recipeName = SavedAnalysisRecipe.label(recipe, in: defaults)
        let changed = results.runs.last(where: { $0.method == method }).map { $0.recipe != recipe } ?? false
        if method == .tracks { track = nil; channel = nil }
        let resolved = recipe.channels.resolve(channel)
        if let resolved, resolved >= source.channelCount(track: track) {
            status = "The recipe requests a channel that this source does not have."
            return
        }
        stage = recipe.stage
        channel = resolved
        synchronize()
        let requested = bounds ?? source.selection
        // Capture the requested range and filter before work begins. Similar-sound search always uses the
        // mark as its example and searches the full source extent.
        let restricted = markedOnly || bounds != nil
        let query = topic ?? self.query
        let limit = recipe.limit
        let chosenTracks = requestedTracks ?? source.timeline?.selectedTracks ?? []
        let sourceName = source.document?.displayName ?? (source.timeline == nil ? "Waveform" : "Project")
        if method == .similar && requested.isEmpty { status = "Mark an example in the editor first."; return }
        let original = key
        work("Running " + method.rawValue, announceResult: true, retry: { [weak self] in
            // A retry may follow a new selection. Use the original range and
            // microphone tracks only while the same source remains current.
            guard let self, current, !busy, key == original else { return false }
            run(method, reference: reference, find: queryAfter, topic: query,
                bounds: restricted || method == .similar ? requested : nil, tracks: chosenTracks)
            return busy
        }) { [self] in
            let trackDuration = source.timeline?.project.tracks.first(where: { $0.id == track })?.duration
            let extent = 0..<(trackDuration ?? source.duration)
            let range = restricted && method != .similar ? requested.clamped(to: extent) : extent
            guard !range.isEmpty else { throw ToolFailure.problem("This range contains no audio.") }
            if [.topic, .takes, .chapters].contains(method),
               !results.captions.contains(where: { $0.kind == .transcript && $0.range.overlaps(range) }) {
                throw ToolFailure.problem("Transcribe speech in this range first.")
            }
            var findings: [AnalysisFinding]
            var analysedTracks: Set<UUID> = []
            var landmarks: [AudioLandmark] = []
            var report: RecordingQualityReport?
            var notices: [String] = []
            let replaced: Set<AnalysisKind>
            @MainActor func record(_ found: [AnalysisFinding], summary: String = "", count: Int? = nil) {
                guard let revision = source.revision else { return }
                let labels = source.timeline?.project.tracks.filter { $0.id == track || analysedTracks.contains($0.id) }.map(\.name) ?? []
                let scope = labels.isEmpty ? (source.timeline == nil ? "Waveform" : "Mix") : labels.joined(separator: ", ")
                let run = AnalysisRun(method: method, source: sourceName, labels: scope, track: track,
                                      tracks: analysedTracks, channel: channel, rate: source.rate, revision: revision,
                                      range: range, mapped: range, recipe: recipe, recipeName: recipeName,
                                      count: count ?? found.count, rows: Set(found.map(\.id)),
                                      query: method == .topic ? query : nil, example: method == .similar ? requested : nil,
                                      summary: summary, changedRecipe: changed)
                results.runs.append(run)
                // Retain all runs referenced by findings and the latest runs
                // even if they produced no results or have been superseded.
                if results.runs.count > 64 {
                    let live = Set(results.rows.map(\.id))
                    let recent = Set(results.runs.suffix(64).map(\.id))
                    let latest = Set(Dictionary(grouping: results.runs, by: \.method).values.compactMap { $0.last?.id })
                    results.runs.removeAll { !recent.contains($0.id) && !latest.contains($0.id) && $0.rows.isDisjoint(with: live) }
                }
            }
            switch method {
            case .tracks:
                guard let timeline = source.timeline else { throw ToolFailure.problem("Choose microphone tracks in a project first.") }
                let tracks = timeline.project.tracks.filter { chosenTracks.contains($0.id) && $0.duration > range.lowerBound }
                guard !tracks.isEmpty else { throw ToolFailure.problem("Select one or more tracks that contain audio in this range.") }
                analysedTracks = Set(tracks.map(\.id))
                for (index, track) in tracks.enumerated() {
                    try validateOperation()
                    activity?.update(completed: index, total: tracks.count)
                    status = "Transcribing " + track.name + "…"
                    if let channel, channel >= source.channelCount(track: track.id) {
                        throw ToolFailure.problem("The selected channel is missing from " + track.name + ".")
                    }
                    let recording = try await source.snapshot(track: track.id, channel: channel, stage: stage)
                    let interval = range.clamped(to: 0..<recording.frameCount)
                    guard !interval.isEmpty else { continue }
                    let recognised = try await SpeechLandmarks.transcribe(recording, range: interval, locale: recipe.locale)
                    landmarks += recognised.map { entry in
                        var row = entry; row.sourceLabel = track.name; row.sourceTrack = track.id
                        return row
                    }
                }
                replaced = [.transcript]; findings = Self.rows(landmarks)
            case .transcript:
                let audio = try await audio()
                landmarks = try await SpeechLandmarks.transcribe(audio, range: range, locale: recipe.locale)
                replaced = [.transcript]; findings = Self.rows(landmarks)
            case .speech:
                let audio = try await audio()
                landmarks = try await SpeechLandmarks.detectSpeech(audio, range: range, sensitivity: recipe.sensitivity, locale: recipe.locale, roomToneCeilingDB: recipe.quality.roomToneCeilingDB)
                replaced = [.speech, .roomTone]; findings = Self.rows(landmarks)
            case .sounds:
                let audio = try await audio()
                landmarks = try await SoundLandmarks.classify(audio, range: range, minimumConfidence: recipe.minimumConfidence)
                replaced = [.sound]; findings = Self.rows(landmarks)
            case .strongest:
                let recording = try await audio()
                let finding = try await PassageLoudness.strongest(recording, range: range, seconds: recipe.window)
                try validateOperation()
                saveUndo(method.rawValue)
                showMeasured(finding)
                record([finding], summary: finding.detail)
                return
            case .loudness:
                let audio = try await audio()
                let report = try await LoudnessReport.measure(audio, range: range)
                try validateOperation()
                saveUndo(method.rawValue)
                results.loudness = report
                let reading = report.integrated.map { $0.formatted(.number.precision(.fractionLength(1))) + " LUFS" } ?? "Unavailable"
                record([], summary: "Integrated " + reading + " · " + recipe.targetReading(report.integrated),
                       count: report.windows.count + report.truePeaks.count)
                measurement = .loudness
                tab = .measurements
                status = "Measured loudness and true peak."
                return
            case .quality, .review:
                let audio = try await audio()
                var categories = recipe.quality.checks
                if method == .review, recipe.enabled.contains(.transcript) {
                    status = "Transcribing playback captions…"
                    do {
                        landmarks += try await SpeechLandmarks.transcribe(audio, range: range, locale: recipe.locale)
                        categories.insert(.transcript)
                    } catch {
                        try validateOperation()
                        notices.append("Speech: " + error.localizedDescription)
                    }
                }
                if method == .review, recipe.enabled.contains(.sound) {
                    status = "Finding playback sound events…"
                    do {
                        landmarks += try await SoundLandmarks.classify(audio, range: range, minimumConfidence: recipe.minimumConfidence)
                        categories.insert(.sound)
                    } catch {
                        try validateOperation()
                        notices.append("Sound recognition: " + error.localizedDescription)
                    }
                }
                guard !categories.isEmpty else {
                    throw ToolFailure.problem(notices.isEmpty ? "Enable at least one check in Analysis settings." : notices.joined(separator: " "))
                }
                if recipe.quality.checks.isEmpty {
                    replaced = categories
                    findings = Self.rows(landmarks)
                    break
                }
                status = "Measuring recording quality…"
                // Use the newly recognized captions when recognition succeeds. If that stage fails, existing captions
                // can still correlate speech with the fresh recording quality measurements.
                let evidence = categories.contains(.transcript) ? landmarks : results.captions
                let timedWords = evidence.flatMap { row in row.words.map { word in
                    AnalysisFinding(kind: .word, range: word.range, title: word.text, trackID: row.sourceTrack)
                } }
                let speech = Self.rows(evidence) + timedWords
                let measured = try await RecordingQualityAnalysis.analyse(audio, range: range, channels: Array(0..<audio.channelCount), settings: recipe.quality, channelLabels: channel.map { [$0] })
                report = measured.correlatingSpeech(with: speech)
                replaced = categories; findings = (report?.findings ?? []) + Self.rows(landmarks)
            case .music:
                let audio = try await audio()
                if #available(macOS 27, *) {
                    findings = try await MediaAnalysis.music(audio.sliced(range)).map { $0.shifted(by: range.lowerBound) }
                } else { throw ToolFailure.problem("Music analysis requires macOS 27.") }
                replaced = [.beat, .bar, .phrase, .segment, .section, .instrument, .key, .pace, .loudness]
            case .similar:
                let audio = try await audio()
                findings = try await MediaAnalysis.similar(audio, example: requested.clamped(to: extent), limit: limit, minimumSimilarity: recipe.soundSimilarity,
                                                          processor: SoundFeatureProcessor(rawValue: recipe.processor) ?? .automatic)
                replaced = [.similar]
            case .recording:
                let audio = try await audio()
                guard let reference else { throw ToolFailure.problem("Choose the reference recording.") }
                let other = try await Self.read(reference)
                findings = try await MediaAnalysis.matches(audio.sliced(range), reference: other, name: reference.lastPathComponent).map { $0.shifted(by: range.lowerBound) }
                replaced = [.recording]
            case .takes:
                findings = try await RepeatedTakes.find(in: results.captions, range: range, minimumWords: recipe.words); replaced = [.retake]
            case .topic, .chapters:
                let excerpts = results.rows.filter { $0.kind == .transcript && $0.range.overlaps(range) }.sorted { $0.range.lowerBound < $1.range.lowerBound }
                if method == .topic {
                    findings = try await MediaAnalysis.topics(query, transcript: excerpts, language: recipe.locale.language.languageCode?.identifier ?? "en", limit: limit, minimumSimilarity: recipe.topicSimilarity)
                    replaced = [.topic]
                } else { findings = try await AnalysisLanguage.chapters(in: excerpts); replaced = [.chapter] }
            }
            try validateOperation()
            if restricted && (method == .chapters || method == .topic) {
                for i in findings.indices { findings[i].range = findings[i].range.clamped(to: range) }
                findings.removeAll { $0.range.isEmpty }
            }
            if !results.rows.isEmpty || !results.runs.isEmpty { saveUndo(method.rawValue) }
            // Limit result replacement to the categories and frames covered by this run. Multi-track
            // transcription leaves findings belonging to unprocessed tracks in place.
            func replacing(_ kind: AnalysisKind, _ interval: Range<Int>, _ track: UUID?) -> Bool {
                replaced.contains(kind) && interval.overlaps(range) &&
                    (method != .tracks || track == nil || track.map { analysedTracks.contains($0) } == true)
            }
            removeFindings { row in
                replacing(row.kind, row.range, row.trackID) ||
                    (replaced.contains(.transcript) && [.topic, .chapter, .retake].contains(row.kind) && row.range.overlaps(range))
            }
            if replaced.contains(.transcript) {
                results.reviews = results.reviews.filter { _, review in
                    !review.dependsOnTranscript || !replacing(.transcript, review.range, review.trackID)
                }
            }
            if let channel {
                for index in findings.indices { findings[index].channel = channel }
            }
            if let track, let label = source.timeline?.project.tracks.first(where: { $0.id == track })?.name {
                for i in findings.indices where findings[i].trackID == nil {
                    findings[i].trackID = track
                    findings[i].detail = [label, findings[i].detail].filter { !$0.isEmpty }.joined(separator: " · ")
                }
                for i in landmarks.indices { landmarks[i].sourceTrack = track; landmarks[i].sourceLabel = label }
            }
            results.rows += findings
            if let report { results.quality = report }
            results.captions.removeAll { replacing(AnalysisKind(rawValue: $0.kind.rawValue) ?? .word, $0.range, $0.sourceTrack) }
            results.captions += landmarks
            results.captions.sort { $0.range.lowerBound < $1.range.lowerBound }
            record(findings, summary: report?.summary ?? notices.joined(separator: " "))
            if changed { notices.append("Recipe changed since the previous run.") }
            self.query = queryAfter ?? ""
            self.kind = replaced.count == 1 ? replaced.first : nil
            rebuildList()
            if let first = findings.first, visible.contains(where: { $0.id == first.id }) { selectedID = first.id }
            let count = findings.count == 1 ? "1 finding." : findings.count.formatted() + " findings."
            status = ([count] + notices).joined(separator: " ")
        }
    }

    @concurrent private static func read(_ url: URL) async throws -> AudioClip { try SoundFileTools.read(url) }

    func audio() async throws -> AudioClip {
        if let clip, key == loadedKey { return clip }
        let originalKey = key
        let rendered = try await source.snapshot(track: track, channel: channel, stage: stage)
        try Task.checkCancellation()
        // Rendering can suspend. Check that the result still belongs to the same source key before
        // using its samples.
        guard originalKey == key, current else { throw ToolFailure.problem("The audio changed during analysis.") }
        clip = rendered
        return rendered
    }

    func validateOperation() throws {
        try Task.checkCancellation()
        guard current else { throw ToolFailure.problem("The audio changed. Run the analysis again.") }
    }

    func work(_ label: String, announceResult: Bool = false, destination: URL? = nil, trackActivity: Bool = true,
              retry: (() -> Bool)? = nil, _ body: @escaping @MainActor () async throws -> Void) {
        guard !busy, current else { return }
        // The operation ID protects completion handling across cancellation and replacement. A stale task may
        // finish after its replacement starts, but only the current action can clear the busy flag or publish
        // a status.
        let id = UUID()
        operationID = id
        operationError = nil
        if announceResult { lastAnalysisMessage = nil }
        let row = trackActivity ? ActivityLedger.shared.begin(.analysis, label, document: source.document,
                                                              destination: destination) { [weak self] in
            guard self?.operationID == id else { return }
            self?.cancel()
        } : nil
        activity = row
        busy = true; status = label + "…"
        task = Task { [weak self] in
            // Always conclude this row, even when a new operation owns
            // the workspace. Only the new task may change its status.
            do {
                try Task.checkCancellation()
                try await body()
                if destination == nil { try Task.checkCancellation() }
                row?.finish(.completed, row?.stage ?? "Finished.", outputs: destination.map { [$0] } ?? [])
            } catch {
                row?.failed(error, recovery: "Check the source and analysis options before trying again.", retry: retry)
                if let self, id == operationID {
                    status = Task.isCancelled ? "Cancelled" : error.localizedDescription
                    operationError = status
                }
            }
            if let self, id == operationID {
                activity = nil
                task = nil
                busy = false
                if announceResult {
                    lastAnalysisMessage = status
                    AnalysisWindows.announceResult(self)
                }
            }
        }
    }

    private func verifyScope(_ restored: AnalysisResults) throws {
        guard restored.runs.allSatisfy({ $0.track == track && $0.channel == channel && $0.recipe.stage == stage }) else {
            throw ToolFailure.problem("Choose the original source, channels and processing stage before opening this analysis.")
        }
    }

    func archive(to url: URL, saving: Bool) {
        work(saving ? "Saving analysis" : "Opening analysis", destination: saving ? url : nil) { [self] in
            let audio = try await audio()
            if saving {
                try await AnalysisArchive.save(results, for: audio, to: url)
                // Publication succeeded even if the editor changed during the write.
                if current && !Task.isCancelled { status = "Saved analysis." }
            } else {
                let restored = try await AnalysisArchive.load(url, for: audio)
                try validateOperation()
                try verifyScope(restored)
                saveUndo("Open Analysis")
                results = restored
                clearFindingFilters(); rebuildList()
                status = "Opened analysis."
            }
        }
    }

    func projectAnalysis(saving: Bool) {
        guard let timeline = source.timeline else { return }
        if !saving, let saved = timeline.project.attachedAnalysis {
            guard saved.track.map({ id in timeline.project.tracks.contains { $0.id == id } }) ?? true else {
                status = "Restore the saved source track before opening this analysis."
                return
            }
            track = saved.track
            channel = saved.channel
            stage = saved.archive.runs?.last?.recipe.stage ?? .rendered
            synchronize()
        }
        work(saving ? "Storing analysis" : "Checking project analysis") { [self] in
            let audio = try await audio()
            if saving {
                let snapshot = try await AnalysisArchive.snapshot(results, for: audio)
                try validateOperation()
                timeline.storeAnalysis(.init(track: track, channel: channel, archive: snapshot))
                status = "Stored the current analysis, including private text. Save the project to keep it."
            } else if let saved = timeline.project.attachedAnalysis {
                let restored = try await saved.archive.checked(for: audio)
                try validateOperation()
                try verifyScope(restored)
                saveUndo("Open Analysis")
                results = restored
                clearFindingFilters()
                rebuildList()
                status = "Opened project analysis."
            }
        }
    }

    func waitForOperation() async { await task?.value }

    func cancel() {
        operationID = UUID()
        activity = nil
        task?.cancel()
        task = nil
        if busy { status = "Cancelled"; operationError = status }
        busy = false
    }

    func audition(_ row: AnalysisFinding, loop: Bool = false) {
        audition(row.range, loop: loop, trackID: row.trackID, channelID: row.channel)
    }

    func audition(_ range: Range<Int>, loop: Bool = false, trackID: UUID? = nil, channelID: Int? = nil) {
        guard !busy, current, !range.isEmpty else { return }
        work("Preparing audition", trackActivity: false) { [self] in
            let audio: AudioClip
            let targetTrack = trackID ?? track, targetChannel = channelID ?? channel
            // Reuse the cached multichannel render when the finding only narrows its channel. An explicitly
            // different track or an incompatible channel scope requires a new snapshot.
            if targetTrack == track && channel == nil, let targetChannel {
                audio = try await ChannelEditing.selected(self.audio(), channels: [targetChannel])
            } else if targetTrack != track || targetChannel != channel {
                audio = try await source.snapshot(track: targetTrack, channel: targetChannel, stage: stage)
            } else { audio = try await self.audio() }
            let range = range.clamped(to: 0..<audio.frameCount)
            guard !range.isEmpty else { throw AudioEditError.invalidRange }
            let settings = AuditionContext(.finding, defaults)
            let span = settings.span(around: range, in: 0..<audio.frameCount, rate: audio.sampleRate)
            // An explicit Loop command isolates the exact finding. The
            // ordinary audition may repeat its configured surroundings.
            let lo = loop ? range.lowerBound : span.range.lowerBound
            let hi = loop ? range.upperBound : span.range.upperBound
            let listening = dialogueFocus ? try await DialogueFocus.preview(audio.sliced(lo..<hi)) : audio
            try validateOperation()
            // Dialogue Focus renders a sliced clip whose first frame is zero. Keep the document-frame offset so
            // caption highlighting follows playback in the original coordinates.
            let origin = dialogueFocus ? lo : 0
            let playbackRange = (lo - origin)..<(hi - origin)
            let sequence = try settings.sequence(for: playbackRange, rate: audio.sampleRate, looping: loop || settings.loop)
            let state = sequence == nil ? "Auditioning" : "Looping selected passage"
            try startAnalysisPlayback(listening, range: playbackRange, origin: origin, sequence: sequence,
                                      message: !loop && span.shortened ? state + " · Context shortened at file edge" : state)
        }
    }

    func startAnalysisPlayback(_ audio: AudioClip, range: Range<Int>, origin: Int, sequence: PlaybackSequence?,
                               sourceClock: PlaybackSequence? = nil, message: String) throws {
        UndoHistoryWindows.stopAuditions()
        source.stop()
        AnalysisWindows.stopAuditions(except: self)
        stopPreview()
        try transport.start(audio, at: range.lowerBound, rate: 1, until: range.upperBound, selectedChannels: nil, sequence: sequence)
        previewing = true; previewPosition = origin + range.lowerBound
        status = message
        ticker = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard transport.isRunning else { stopPreview(); return }
                // A playback sequence reports transport time across repeated passes. Map it to the current source
                // segment before adding the document-frame origin.
                let elapsed = transport.elapsedFrames
                previewPosition = sourceClock?.segment(at: elapsed).lowerBound
                    ?? origin + (sequence?.segment(at: elapsed).lowerBound ?? transport.currentFrame)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stopPreview() {
        ticker?.cancel(); ticker = nil
        if previewing { transport.stop(); previewing = false; status = "Audition stopped" }
    }

    func step(_ delta: Int) {
        guard current, !visible.isEmpty else { return }
        let index = selectedIndex ?? (delta > 0 ? -1 : visible.count)
        let next = min(visible.count - 1, max(0, index + delta))
        selectedID = visible[next].id
        let row = visible[next]
        status = row.accessibleTitle(rate: source.rate) + ". " + reviewStatus(of: row.id).title + "."
    }

    func addCues(_ rows: [AnalysisFinding]) {
        guard current, !busy else { return }
        // Adding markers leaves the underlying samples unchanged. Keep the existing analysis even when
        // committing project cues advances the document's revision.
        let saved = results
        let count = source.addCues(rows)
        if loadedKey != key {
            synchronize()
            results = saved
            rebuildList()
        }
        switch count {
        case 0: status = "No new markers."
        case 1: status = "Added 1 marker."
        default: status = "Added \(count.formatted()) markers."
        }
    }
}
