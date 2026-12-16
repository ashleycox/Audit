import SwiftUI
import AppKit

/// Resolve a clip exactly as Clip Settings does. Capture the revision so a
/// render can never be installed over an edit that arrived while it ran.
@MainActor struct ClipEditTarget {
    let session: TimelineSession
    let track: UUID
    let region: TimelineRegion
    let asset: AudioClip
    let revision: UUID
    var clip: AudioClip { asset.sliced(region.source) }

    init?(_ session: TimelineSession, at frame: Int) {
        guard case .ready(let target) = Self.resolve(session, at: frame) else { return nil }
        self = target
    }

    enum Resolution {
        case ready(ClipEditTarget)
        case unavailable(String)
    }

    private init(session: TimelineSession, track: UUID, region: TimelineRegion, asset: AudioClip) {
        self.session = session
        self.region = region
        self.track = track
        self.asset = asset
        revision = session.revision
    }

    /// Keep guidance and dispatch on the same focused lane, including when the
    /// keyboard focus differs from the set of tracks selected for range edits.
    static func resolve(_ session: TimelineSession, at frame: Int) -> Resolution {
        guard session.editingAvailable, !session.captureStarting else {
            return .unavailable("Finish the current project operation before editing a clip.")
        }
        guard let track = session.clipNavigationTrack() else { return .unavailable(CommandGuidance.track) }
        guard !track.locked else { return .unavailable(CommandGuidance.unlock(track)) }
        guard !track.regions.isEmpty else { return .unavailable("Import a recording into " + track.name + " or focus a track with a clip.") }
        guard let region = session.clipNavigation(.selectClipRange, at: frame, on: track.id)?.target else {
            return .unavailable("Put the playhead inside a clip on " + track.name + ".")
        }
        guard let audio = session.project.assets[region.asset] else {
            return .unavailable("Relink the recording for " + region.name + ".")
        }
        return .ready(Self(session: session, track: track.id, region: region, asset: audio))
    }

    func replace(with output: AudioClip, start: Int, action: String) throws {
        var project = session.project
        guard session.revision == revision, session.editingAvailable,
              let t = project.tracks.firstIndex(where: { $0.id == track && !$0.locked }),
              let r = project.tracks[t].regions.firstIndex(where: { $0.id == region.id }) else {
            throw TimelineFailure.invalid("The clip changed. Reopen the editor.")
        }
        var new = TimelineRegion(id: region.id, asset: UUID(), name: region.name, start: start, source: 0..<output.frameCount)
        new.gainDB = region.gainDB
        new.fadeIn = min(region.fadeIn, output.frameCount)
        new.fadeOut = min(region.fadeOut, output.frameCount - new.fadeIn)
        project.assets[new.asset] = output
        project.tracks[t].regions[r] = new
        project.tracks[t].regions.sort { $0.start < $1.start }
        guard session.commit(project, action: action) else { throw TimelineFailure.invalid("Could not install the corrected clip.") }
        session.selection = new.start..<new.end
        session.selectedRegion = new.id
        session.seek(new.start, announce: false)
    }
}

@MainActor @Observable final class TimingEditor {
    struct Reference: Identifiable {
        let id: UUID
        let title: String
        let audio: AudioClip
        let start: Int
    }
    let alignment: Bool
    let audio: AudioClip
    let waveform: EditorSession?
    let clip: ClipEditTarget?
    let preview: EditPreviewPlayer
    let auditionContext: AuditionContext
    var title: String { alignment ? "Align Recording" : "Restore Speed" }
    var references = [Reference]()
    var referenceID: UUID?
    var reference: Reference? { references.first { $0.id == referenceID } }
    var channel = 0
    var otherChannel = 0
    var frequency = 3150.0
    var search = 1.0
    var interval = 5.0
    var invert = false
    var anchors = [TimingAnchor]()
    var speeds = [SpeedPoint]()
    private var measuredSummary = ""
    private(set) var page = 0
    private let pageSize = 200
    var lastPage: Int { max(0, rowCount - 1) / pageSize }
    var visibleSpeeds: ArraySlice<SpeedPoint> {
        let start = min(page * pageSize, speeds.count)
        return speeds[start..<min(start + pageSize, speeds.count)]
    }

    // Keep SwiftUI's identity lookups and the accessibility tree bounded,
    // even when the measured trace has millions of entries.
    func showPage(_ number: Int) {
        page = min(lastPage, max(0, number))
        selected = alignment ? visibleAnchors.first?.id : displayedSpeeds.first?.id
        select()
    }

    private func insertionIndex(_ frame: Int) -> Int {
        var low = 0, high = speeds.count
        while low < high {
            let mid = low + (high - low) / 2
            if speeds[mid].frame < frame { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func findFrame() {
        guard hasRows, (0...Double(audio.frameCount)).contains(position) else {
            issue = "Enter a frame within the recording."
            return
        }
        issue = ""
        if alignment {
            if let index = anchors.indices.min(by: { abs(anchors[$0].source - position) < abs(anchors[$1].source - position) }) { reveal(index) }
            return
        }
        let frame = Int(position.rounded())
        var index = min(speeds.count - 1, insertionIndex(frame))
        if index > 0, frame - speeds[index - 1].frame <= speeds[index].frame - frame { index -= 1 }
        reveal(index)
    }

    func removeSelected() {
        guard let selected else { return }
        if alignment, let index = anchors.firstIndex(where: { $0.id == selected }) {
            remember()
            removedSources.insert(anchors.remove(at: index).source)
        } else if !alignment, let index = selectedSpeedIndex {
            remember()
            removedSources.insert(Double(speeds.remove(at: index).frame))
            measuredSummary = ""
        } else { return }
        manual.remove(selected)
        rebuildFilter()
        showPage(page)
    }
    var selected: UUID?
    var position = 0.0
    var value = 0.0
    var issue = ""
    var report = ""
    var task: Task<Void, Never>?
    var hasPoints: Bool { alignment ? anchors.contains(where: \.enabled) : !speeds.isEmpty }
    private let revision: UInt64?
    private let selection: Range<Int>

    init(command: EditorCommand, source: AudioClip, defaults: UserDefaults, waveform: EditorSession? = nil, clip: ClipEditTarget? = nil) {
        revision = waveform?.waveformRevision
        self.waveform = waveform
        self.clip = clip
        alignment = command == .alignRecording
        selection = waveform.flatMap { $0.selection.isEmpty ? nil : $0.selection } ?? 0..<source.frameCount
        audio = source.sliced(selection)
        preview = EditPreviewPlayer(defaults: defaults)
        let context = AuditionContext(.timing, defaults)
        auditionContext = context
        value = alignment ? 0 : 100
        let requested = defaults.integer(forKey: "timing.channel")
        channel = max(0, min(audio.channelCount - 1, max(1, requested) - 1))
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let saved = defaults.object(forKey: key) as? Double, range.contains(saved) else { return fallback }
            return saved
        }
        frequency = number("timing.frequency", SpeedMeasurement.referenceRange, 3150)
        search = number("timing.search", 0.001...30, 1)
        interval = number("timing.interval", 0.1...600, 5)
        confidence = number("timing.confidence", 0...1, 0.55)
        loopPoint = context.loop
        if requested > audio.channelCount { issue = "The saved channel is unavailable. Using channel \(channel + 1)." }
        if !alignment && frequency > audio.sampleRate * 0.45 {
            frequency = max(200, audio.sampleRate * 0.45)
            issue = "The saved frequency is too high for this rate. Check Reference (Hz) before measuring."
        }
        if let clip {
            for track in clip.session.project.tracks {
                for item in track.regions where item.id != clip.region.id {
                    guard let asset = clip.session.project.assets[item.asset] else { continue }
                    references.append(.init(id: item.id, title: track.name + " · " + item.name, audio: asset.sliced(item.source), start: item.start))
                }
            }
            referenceID = references.first?.id
        }
    }

    func show(defaults: UserDefaults) {
        AudioEditSheet.show(title, size: .init(width: 928, height: 680), defaults: defaults) {
            TimingEditorView(model: self, dismiss: $0)
        }
    }

    private func resetPoints() {
        filter = .all
        manual.removeAll()
        removedSources.removeAll()
        speedIndexes = nil
        preview.stop()
        anchors.removeAll()
        speeds.removeAll()
        measuredSummary = ""
        page = 0
        invert = false
        selected = nil
        issue = ""
        report = ""
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        issue = ""
        preview.stop()
        task = WorkingFolders.task(in: clip?.session.defaults ?? waveform?.defaults ?? .standard) { [self] in
            defer { task = nil }
            do { try await operation() }
            catch is CancellationError {}
            catch { issue = error.localizedDescription }
        }
    }

    func chooseReference() {
        let panel = NSOpenPanel()
        panel.title = "Choose Reference Recording"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run {
            let sound = try await Self.read(url, rate: self.audio.sampleRate)
            try Task.checkCancellation()
            let id = UUID()
            self.references.append(.init(id: id, title: url.lastPathComponent, audio: sound, start: self.clip?.region.start ?? 0))
            self.changeReference(id)
        }
    }

    @concurrent private static func read(_ url: URL, rate: Double) async throws -> AudioClip {
        let sound = try AudioFiles.read(url)
        return try sound.converted(toSampleRate: rate, channels: sound.channelCount)
    }

    func measure(merging: Bool = false) {
        run { [self] in
            if alignment {
                guard let reference else { throw TimelineFailure.invalid("Choose a reference recording.") }
                let points = try await RecordingMatch.measure(audio, against: reference.audio, channel: channel,
                    referenceChannel: otherChannel, search: search, interval: interval, minimumConfidence: confidence)
                try Task.checkCancellation()
                replaceMeasurements(points, merging: merging)
            } else {
                let curve = try await SpeedPoint.measure(audio, channel: channel, reference: frequency)
                let summary = await Self.speedReport(curve)
                try Task.checkCancellation()
                replaceSpeeds(curve, merging: merging, summary: summary)
            }
        }
    }

    var summary: String {
        if alignment {
            let active = anchors.filter(\.enabled).sorted { $0.source < $1.source }
            guard let first = active.first, let last = active.last else {
                return anchors.isEmpty ? "Choose a reference or enter matching frames." : "No reliable matches. Check the highlighted anchors."
            }
            let drift = (last.delay - first.delay) / max(1, last.target - first.target) * 1e6
            return "\(active.count) active · \(anchors.count - active.count) excluded · Drift \(String(format: "%+.2f", drift)) ppm"
        }
        if speeds.isEmpty { return "Measure a reference tone or enter the transfer speed at each point." }
        if !measuredSummary.isEmpty { return "Before · " + measuredSummary }
        return speeds.count == 1 ? "1 speed point" : "\(speeds.count.formatted()) speed points"
    }

    @concurrent private static func speedReport(_ points: [SpeedPoint]) async -> String {
        let mean = points.reduce(0) { $0 + $1.percent } / Double(max(1, points.count))
        let rms = sqrt(points.reduce(0) { $0 + pow($1.percent - mean, 2) } / Double(max(1, points.count)))
        return String(format: "%.3f%% speed · %.4f%% RMS variation", mean, rms)
    }

    func select() {
        if let anchor = anchors.first(where: { $0.id == selected }) {
            position = anchor.source
            value = anchor.target
        } else if let index = selectedSpeedIndex {
            let speed = speeds[index]
            position = Double(speed.frame)
            value = speed.percent
        }
    }

    // Preserve point identity, the reference and the review position. Opening
    // an Undo snapshot never applies audio or rewrites another document.
    private struct Snapshot {
        let anchors: [TimingAnchor]
        let speeds: [SpeedPoint]
        let manual: Set<UUID>
        let removed: Set<Double>
        let reference: UUID?
        let referenceChannel: Int
        let invert: Bool
        let summary: String
        let page: Int
        let selected: UUID?
        let filter: Filter
    }

    private var snapshot: Snapshot {
        Snapshot(anchors: anchors, speeds: speeds, manual: manual, removed: removedSources, reference: referenceID,
                 referenceChannel: otherChannel, invert: invert, summary: measuredSummary,
                 page: page, selected: selected, filter: filter)
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    private(set) var manual = Set<UUID>()
    // A merge must respect removals and moved anchors as well as additions.
    // Otherwise measuring again silently restores a rejected point.
    private var removedSources = Set<Double>()
    var confidence = 0.55
    var policy = TimingBoundary.Policy.undecided
    var loopPoint = false
    var filter = Filter.all
    enum Filter: String, CaseIterable {
        case all = "All points"
        case weak = "Weak matches"
        case excluded = "Excluded"
        case manual = "Manual"
        case inverted = "Inverted"
        case suspect = "Check these"
    }

    private func remember() {
        undoStack.append(snapshot)
        // A long tone trace can have millions of points. Bound the local
        // history by its backing storage as well as its number of operations.
        let cost = max(1, anchors.count * MemoryLayout<TimingAnchor>.stride + speeds.count * MemoryLayout<SpeedPoint>.stride)
        let capacity = min(100, max(2, (128 * 1024 * 1024) / cost))
        if undoStack.count > capacity { undoStack.removeFirst(undoStack.count - capacity) }
        redoStack.removeAll()
        invalidateReview()
    }

    private func invalidateReview() {
        preview.stop()
        preview.issue = nil
        issue = ""
        report = ""
        policy = .undecided
    }

    func undo(redo: Bool = false) {
        guard task == nil, let saved = redo ? redoStack.popLast() : undoStack.popLast() else { return }
        if redo { undoStack.append(snapshot) } else { redoStack.append(snapshot) }
        invalidateReview()
        anchors = saved.anchors
        speeds = saved.speeds
        manual = saved.manual
        removedSources = saved.removed
        referenceID = saved.reference
        otherChannel = saved.referenceChannel
        invert = saved.invert
        measuredSummary = saved.summary
        page = saved.page
        selected = saved.selected
        filter = saved.filter
        rebuildFilter()
        select()
    }

    func changeReference(_ id: UUID?) {
        guard id != referenceID else { return }
        remember()
        resetPoints()
        referenceID = id
        otherChannel = 0
    }

    func clear() {
        guard hasRows else { return }
        remember()
        resetPoints()
    }

    var hasRows: Bool { !anchors.isEmpty || !speeds.isEmpty }

    // Reject a crossed or implausible segment before it can displace another
    // match. Disabled matches remain available for individual correction.
    private func conflict(in list: [TimingAnchor]) -> String? {
        var previous: TimingAnchor?
        for point in list where point.enabled {
            if let previous {
                let slope = (point.target - previous.target) / (point.source - previous.source)
                if point.source <= previous.source || !(0.25...4).contains(slope) {
                    return "Check source frames \(previous.source.formatted()) and \(point.source.formatted()). The reference must move forward at 25% to 400% of the original rate."
                }
            }
            previous = point
        }
        return nil
    }

    func enable(_ id: UUID, _ enabled: Bool) {
        guard let index = anchors.firstIndex(where: { $0.id == id }), anchors[index].enabled != enabled else { return }
        var updated = anchors
        updated[index].enabled = enabled
        if enabled, let conflict = conflict(in: updated) { issue = conflict; return }
        remember()
        anchors = updated
        manual.insert(id)
        rebuildFilter()
        if let index = reviewedAnchors.firstIndex(where: { $0.id == id }) {
            page = index / pageSize
            selected = id
        } else { showPage(page) }
    }

    func replaceMeasurements(_ points: [TimingAnchor], merging: Bool) {
        var result = merging ? anchors.filter { manual.contains($0.id) } : []
        let fixed = Set(result.map(\.source))
        result += points.filter { !fixed.contains($0.source) && (!merging || !removedSources.contains($0.source)) }
        result.sort { $0.source < $1.source }
        // A new measurement must not override a decision by hand. Exclude
        // conflicting automatic matches and keep them in the review list.
        var following: TimingAnchor?
        for i in result.indices.reversed() where result[i].enabled {
            let point = result[i]
            if manual.contains(point.id) { following = point }
            else if let following, conflict(in: [point, following]) != nil { result[i].enabled = false }
        }
        var previous: TimingAnchor?
        for i in result.indices where result[i].enabled {
            let point = result[i]
            if let previous, !manual.contains(point.id), conflict(in: [previous, point]) != nil {
                result[i].enabled = false
            } else { previous = point }
        }
        if let conflict = conflict(in: result) { issue = conflict; return }
        remember()
        let keepPolarity = merging && hasRows
        if !merging { manual.removeAll(); removedSources.removeAll() }
        anchors = result
        let good = result.filter(\.enabled)
        if !keepPolarity { invert = good.filter(\.inverted).count * 2 > good.count }
        filter = .all
        selected = result.first(where: { !$0.enabled })?.id ?? result.first?.id
        select()
    }

    func replaceSpeeds(_ points: [SpeedPoint], merging: Bool, summary: String) {
        let retained = merging ? speeds.filter { manual.contains($0.id) } : []
        let fixed = Set(retained.map(\.frame))
        remember()
        if !merging { manual.removeAll(); removedSources.removeAll() }
        if retained.isEmpty && removedSources.isEmpty {
            speeds = points
            measuredSummary = summary
        } else {
            let automatic = points.filter { !fixed.contains($0.frame) && !removedSources.contains(Double($0.frame)) }
            speeds = (retained + automatic).sorted { $0.frame < $1.frame }
            measuredSummary = ""
        }
        filter = .all
        speedIndexes = nil
        showPage(0)
    }

    func setPoint(update: Bool) {
        guard (0...Double(audio.frameCount)).contains(position), value.isFinite else {
            issue = "Enter a frame within the recording."
            return
        }
        if update && selected == nil { return }
        let id = (update ? selected : nil) ?? UUID()
        if alignment {
            guard (0...Double(reference?.audio.frameCount ?? audio.frameCount)).contains(value) else {
                issue = "Enter a frame within the reference."
                return
            }
            if anchors.contains(where: { $0.id != id && $0.source == position }) {
                issue = "An anchor already uses source frame \(position.formatted()). Select it to update it."
                return
            }
            let current = anchors.first { $0.id == id }
            guard !update || current != nil else { return }
            var result = anchors.filter { $0.id != id }
            result.append(.init(id: id, source: position, target: value, inverted: current?.inverted ?? invert))
            result.sort { $0.source < $1.source }
            if let conflict = conflict(in: result) { issue = conflict; return }
            remember()
            if let current, current.source != position { removedSources.insert(current.source) }
            removedSources.remove(position)
            anchors = result
        } else {
            guard (25...400).contains(value) else { issue = "Enter a speed from 25 to 400 percent."; return }
            let frame = Int(position.rounded())
            let occupied = insertionIndex(frame)
            if occupied < speeds.count, speeds[occupied].frame == frame, speeds[occupied].id != id {
                issue = "A speed point already uses frame \(frame). Select it to update it."
                return
            }
            let old = update ? selectedSpeedIndex : nil
            guard !update || old != nil else { return }
            remember()
            if let old { removedSources.insert(Double(speeds.remove(at: old).frame)) }
            removedSources.remove(Double(frame))
            let index = insertionIndex(frame)
            speeds.insert(SpeedPoint(id: id, frame: frame, percent: value), at: index)
            page = index / pageSize
            measuredSummary = ""
        }
        manual.insert(id)
        selected = id
        filter = .all
        speedIndexes = nil
        select()
    }

    /// Keep the measured trace in source order. Filtering and confidence
    /// sorting affect the presentation only, never the renderer.
    var reviewedAnchors: [TimingAnchor] {
        switch filter {
        case .all: return anchors
        case .weak: return anchors.filter { $0.confidence < confidence }.sorted { $0.confidence < $1.confidence }
        case .excluded: return anchors.filter { !$0.enabled }
        case .manual: return anchors.filter { manual.contains($0.id) }
        case .inverted: return anchors.filter(\.inverted)
        case .suspect: return anchors.filter(suspect).sorted { $0.confidence < $1.confidence }
        }
    }

    private func suspect(_ point: TimingAnchor) -> Bool {
        !point.enabled || point.inverted || point.confidence < confidence
    }

    private func suspectSpeed(at index: Int) -> Bool {
        let point = speeds[index]
        if abs(point.percent - 100) >= 5 { return true }
        return index > 0 && abs(speeds[index - 1].percent - point.percent) >= 1
    }

    // Compute filtered speed indexes once when the filter or trace changes.
    // Keep page navigation and selection changes independent of trace size.
    private(set) var speedIndexes: [Int]?
    private func rebuildFilter() {
        if alignment || filter == .all { speedIndexes = nil }
        else if filter == .manual { speedIndexes = speeds.indices.filter { manual.contains(speeds[$0].id) } }
        else { speedIndexes = speeds.indices.filter { suspectSpeed(at: $0) } }
    }

    func filterBy(_ choice: Filter) {
        filter = choice
        rebuildFilter()
        showPage(0)
    }

    var visibleAnchors: ArraySlice<TimingAnchor> {
        let points = reviewedAnchors
        let start = min(page * pageSize, points.count)
        return points[start..<min(start + pageSize, points.count)]
    }

    var displayedSpeeds: [SpeedPoint] {
        guard let speedIndexes else { return Array(visibleSpeeds) }
        return speedIndexes.dropFirst(page * pageSize).prefix(pageSize).map { speeds[$0] }
    }

    private var rowCount: Int { alignment ? reviewedAnchors.count : speedIndexes?.count ?? speeds.count }

    func nextSuspect(backwards: Bool = false) {
        let count = alignment ? anchors.count : speeds.count
        guard count > 0 else { return }
        let selectedIndex = alignment ? anchors.firstIndex { $0.id == selected } : selectedSpeedIndex
        let start = selectedIndex ?? (backwards ? 0 : count - 1)
        for offset in 1...count {
            let index = (start + (backwards ? count - offset : offset)) % count
            if alignment ? suspect(anchors[index]) : suspectSpeed(at: index) {
                reveal(index)
                return
            }
        }
        issue = "No points need checking."
    }

    private var selectedSpeedIndex: Int? {
        if let speedIndexes {
            return speedIndexes.dropFirst(page * pageSize).prefix(pageSize).first { speeds[$0].id == selected }
        }
        return visibleSpeeds.firstIndex { $0.id == selected }
    }

    private func reveal(_ index: Int) {
        filter = .all
        speedIndexes = nil
        page = index / pageSize
        selected = alignment ? anchors[index].id : speeds[index].id
        issue = ""
        select()
    }

    var boundary: TimingBoundary? {
        guard alignment, hasPoints, let map = try? TimingMap(anchors) else { return nil }
        if let result = try? bounds(for: map) { return result }
        // A source that would be trimmed away entirely still needs an
        // actionable review. Only the preserve choice may be applied.
        return try? TimingBoundary(map: map, frames: audio.frameCount, rate: audio.sampleRate,
                                   location: clip?.region.start ?? selection.lowerBound,
                                   reference: clip == nil ? nil : reference?.start,
                                   clip: clip != nil, policy: .preserve)
    }

    var canApply: Bool {
        guard hasPoints, task == nil else { return false }
        guard alignment else { return true }
        guard let map = try? TimingMap(anchors) else { return false }
        return (try? bounds(for: map).allowed) == true
    }

    private func bounds(for map: TimingMap) throws -> TimingBoundary {
        try TimingBoundary(map: map, frames: audio.frameCount, rate: audio.sampleRate,
                           location: clip?.region.start ?? selection.lowerBound,
                           reference: alignment && clip != nil ? reference?.start : nil,
                           clip: clip != nil, policy: policy)
    }

    func neighbours(_ boundary: TimingBoundary) -> String {
        if let clip, let track = clip.session.project.tracks.first(where: { $0.id == clip.track }) {
            let affected = track.regions.filter { $0.id != clip.region.id && $0.start < boundary.result.upperBound && $0.end > boundary.result.lowerBound }
            return affected.isEmpty ? "No overlapping clips on this track." : "Overlaps " + affected.map(\.name).joined(separator: ", ")
        }
        let frames = boundary.result.count - boundary.original.count
        guard frames != 0, selection.upperBound < (waveform?.clip.frameCount ?? 0) else { return "No following audio moves." }
        return "Following audio moves \(abs(frames)) frames \(frames > 0 ? "later" : "earlier")."
    }

    /// Audition the same event in each clock domain. The corrected clip may
    /// begin before or after the reference, hence the output origin adjustment.
    func listen(_ sound: AudioClip, at point: Double) {
        guard selected != nil, loopPoint || auditionContext.source != .standard else { preview.play(sound); return }
        let frame = min(sound.frameCount, max(0, Int(exactly: point.rounded()) ?? 0))
        let span = auditionContext.span(around: frame..<frame, in: 0..<sound.frameCount, rate: sound.sampleRate)
        guard !span.range.isEmpty else { preview.issue = "Increase the audition context to hear this point."; return }
        preview.play(sound, range: span.range, loop: loopPoint, pause: auditionContext.pause)
        if preview.issue == nil { preview.issue = span.message }
    }

    func listenOriginal() { listen(audio, at: selectedSource) }
    func listenReference() {
        if let reference { listen(reference.audio, at: anchors.first { $0.id == selected }?.target ?? 0) }
    }
    private var selectedSource: Double {
        if alignment { return anchors.first { $0.id == selected }?.source ?? 0 }
        return selectedSpeedIndex.map { Double(speeds[$0].frame) } ?? 0
    }

    @concurrent private static func speedMap(_ points: [SpeedPoint], frames: Int) async throws -> TimingMap {
        try SpeedPoint.curve(points, frames: frames)
    }

    func process(apply: Bool, dismiss: @escaping () -> Void) {
        run { [self] in
            let map = try alignment ? TimingMap(anchors) : await Self.speedMap(speeds, frames: audio.frameCount)
            let review = try bounds(for: map)
            guard review.allowed || !apply else { throw TimelineFailure.invalid("Choose how to handle the lead-in before applying.") }
            let origin = review.origin
            let output = try await map.render(audio, inverted: alignment && invert, origin: origin)
            try Task.checkCancellation()
            if !apply {
                if !alignment {
                    if let after = try? await SpeedPoint.measure(output, channel: channel, reference: frequency) {
                        report = "After · " + (await Self.speedReport(after))
                    } else { report = "No continuous reference tone in the result." }
                }
                try Task.checkCancellation()
                listen(output, at: map.target(Int(selectedSource.rounded())) - Double(origin))
                return
            }
            if let clip { try clip.replace(with: output, start: review.result.lowerBound, action: title) }
            if let waveform {
                guard !waveform.isBusy, waveform.waveformRevision == revision, waveform.clip.frameCount >= selection.upperBound else { throw AudioEditError.invalidRange }
                let edited = try waveform.clip.replacing(selection, with: output, includingEndCue: true)
                waveform.change(to: edited, playhead: selection.lowerBound,
                                selected: selection.lowerBound..<(selection.lowerBound + output.frameCount), name: title)
            }
            dismiss()
        }
    }
}

struct TimingEditorView: View {
    @Bindable var model: TimingEditor
    let dismiss: () -> Void
    @State private var replacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                HStack {
                    Text(model.title).font(.title2.bold())
                    Spacer()
                    Text("\(model.audio.frameCount) frames · \(model.audio.channelCount) channels").foregroundStyle(.secondary)
                    Button("Undo") { model.undo() }.disabled(!model.canUndo)
                    Button("Redo") { model.undo(redo: true) }.disabled(!model.canRedo)
                }
                analysis
                HStack {
                    Text(model.summary)
                    Spacer()
                    if !model.report.isEmpty { Text(model.report) }
                }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                navigation
                TimingPlot(model: model)
                points
                editing
                if model.alignment { boundary }
                playback
            }.disabled(model.task != nil)
            Divider()
            HStack {
                if model.task != nil { ProgressView().controlSize(.small) }
                Text(model.preview.issue ?? model.issue).foregroundStyle(.primary).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button("Cancel") { model.task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { model.process(apply: true, dismiss: dismiss) }
                    .disabled(!model.canApply)
            }
        }.padding(16)
            .onDisappear { model.preview.stop(); model.task?.cancel() }
            .confirmationDialog("Measure again?", isPresented: $replacing) {
                Button("Keep Manual Changes and Merge") { model.measure(merging: true) }
                Button("Replace All Points", role: .destructive) { model.measure() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Merging keeps the points you edited and replaces the other measurements. You can undo either choice.")
            }
    }

    private func measure() {
        if model.hasRows { replacing = true } else { model.measure() }
    }

    @ViewBuilder private var analysis: some View {
        HStack {
            channels("Channel", count: model.audio.channelCount, selection: $model.channel)
            if model.alignment {
                Picker("Reference", selection: Binding(get: { model.referenceID }, set: { model.changeReference($0) })) {
                    Text("None").tag(UUID?.none)
                    ForEach(model.references) { Text($0.title).tag(Optional($0.id)) }
                }
                Button("Choose File…") { model.chooseReference() }
                channels("Reference channel", count: model.reference?.audio.channelCount ?? 1, selection: $model.otherChannel)
            } else {
                number("Reference (Hz)", $model.frequency)
                Spacer()
                Button("Measure Tone") { measure() }
            }
        }
        if model.alignment {
            HStack {
                number("Search ± (s)", $model.search, width: 70)
                number("Interval (s)", $model.interval, width: 70)
                number("Minimum confidence", $model.confidence, width: 70)
                Spacer()
                Button("Match Audio") { measure() }.disabled(model.reference == nil)
            }
        }
    }

    private var navigation: some View {
        HStack {
            Picker("Review", selection: Binding(get: { model.filter }, set: { model.filterBy($0) })) {
                ForEach(TimingEditor.Filter.allCases, id: \.self) { choice in
                    if model.alignment || [.all, .manual, .suspect].contains(choice) { Text(choice.rawValue).tag(choice) }
                }
            }.frame(maxWidth: 208)
            Button("Previous Suspect") { model.nextSuspect(backwards: true) }
            Button("Next Suspect") { model.nextSuspect() }
            Button("Find Nearest Point") { model.findFrame() }
            Spacer()
            if model.lastPage > 0 {
                Button("Previous Page") { model.showPage(model.page - 1) }.disabled(model.page == 0)
                Text("\(model.page + 1) / \(model.lastPage + 1)").monospacedDigit()
                Button("Next Page") { model.showPage(model.page + 1) }.disabled(model.page == model.lastPage)
            }
        }.disabled(!model.hasRows).controlSize(.small)
    }

    private var editing: some View {
        HStack {
            number("Source frame", $model.position)
            number(model.alignment ? "Reference frame" : "Speed (%)", $model.value)
            Spacer()
            Button("Add") { model.setPoint(update: false) }
            Button("Update") { model.setPoint(update: true) }.disabled(model.selected == nil)
            Button("Remove") { model.removeSelected() }.disabled(model.selected == nil)
            Button("Clear") { model.clear() }.disabled(!model.hasRows)
        }
    }

    @ViewBuilder private var boundary: some View {
        if let review = model.boundary {
            VStack(alignment: .leading, spacing: 4) {
                Text(review.describe(rate: model.audio.sampleRate)).monospacedDigit().textSelection(.enabled)
                Text(model.neighbours(review)).lineLimit(2)
                if review.atRisk > 0 {
                    HStack {
                        Picker("Lead-in", selection: $model.policy) {
                            ForEach(TimingBoundary.Policy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.fixedSize()
                        if review.shift > 0 && model.policy != .preserve {
                            Text("The entire recording would be lost. Choose Keep lead-in to use the timing shown.")
                        } else if review.shift > 0 { Text("Preserves the lead-in. Shifts alignment by \(review.shift) frames.") }
                        else {
                            Text("Alignment would discard \(review.atRisk) source frames (\((Double(review.atRisk) / model.audio.sampleRate).formatted()) s).")
                        }
                    }
                }
            }.font(.callout).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        } else if model.hasPoints {
            Text("Check the active anchors. The correction would exceed the available time range.")
        }
    }

    private var playback: some View {
        HStack {
            Button("Play Original") { model.listenOriginal() }
            Button("Play Corrected") { model.process(apply: false, dismiss: dismiss) }.disabled(!model.hasPoints)
            if model.alignment {
                Button("Play Reference") { model.listenReference() }.disabled(model.reference == nil)
                Toggle("Invert polarity", isOn: $model.invert)
            }
            Toggle("Loop at point", isOn: $model.loopPoint).disabled(model.selected == nil)
                .onChange(of: model.loopPoint) { model.preview.stop() }
            Spacer()
            Button("Stop") { model.preview.stop() }
        }
    }

    private var points: some View {
        // Keep the heading outside the table. On a full page, a section header
        // can cause AppKit to request rows again while it is still measuring them.
        VStack(alignment: .leading, spacing: 4) {
            pointHeading
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { reader in
                List(selection: $model.selected) {
                    if model.alignment {
                        ForEach(model.visibleAnchors) { anchor in
                            anchorRow(anchor).tag(anchor.id)
                        }
                    } else {
                        ForEach(model.displayedSpeeds) { speed in
                            HStack {
                                Text("Frame \(speed.frame)")
                                if model.manual.contains(speed.id) { Text("Manual").foregroundStyle(.secondary) }
                                Spacer()
                                Text("\(speed.percent.formatted(.number.precision(.fractionLength(4))))%")
                            }.tag(speed.id)
                        }
                    }
                }.monospacedDigit().accessibilityLabel(model.alignment ? "Alignment anchors" : "Speed points")
                    .frame(minHeight: 98)
                    .overlay {
                        if !model.hasRows { Text(model.alignment ? "Match audio or add an anchor below." : "Measure a tone or add a speed point below.").foregroundStyle(.secondary) }
                        else if model.alignment ? model.visibleAnchors.isEmpty : model.displayedSpeeds.isEmpty {
                            Text("No points match this filter.").foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: model.selected) {
                        model.preview.stop()
                        model.select()
                        if let id = model.selected { reader.scrollTo(id) }
                    }
            }
        }
    }

    @ViewBuilder private var pointHeading: some View {
        if model.alignment {
            HStack {
                Text("Use").frame(width: 50)
                columns("Source frame", "Reference frame", "Delay (frames)", "Polarity", "Confidence", "Review")
            }
        } else {
            Text("Source frame and speed")
        }
    }

    private func columns(_ source: String, _ target: String, _ delay: String, _ polarity: String, _ confidence: String, _ state: String) -> some View {
        HStack {
            Text(source).frame(maxWidth: .infinity, alignment: .leading)
            Text(target).frame(maxWidth: .infinity, alignment: .leading)
            Text(delay).frame(maxWidth: .infinity, alignment: .leading)
            Text(polarity).frame(width: 84)
            Text(confidence).frame(width: 100)
            Text(state).frame(width: 122, alignment: .trailing)
        }.lineLimit(1).minimumScaleFactor(0.72)
    }

    private func anchorRow(_ anchor: TimingAnchor) -> some View {
        let check = !anchor.enabled || anchor.confidence < model.confidence
        let status = [model.manual.contains(anchor.id) ? "Manual" : "", check ? "Check" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack {
            Toggle("Use", isOn: Binding(get: { anchor.enabled }, set: { model.enable(anchor.id, $0) }))
                .labelsHidden().frame(width: 50).accessibilityLabel("Use frame \(anchor.source.formatted())")
            columns(anchor.source.formatted(), anchor.target.formatted(), anchor.delay.formatted(),
                    anchor.inverted ? "Inverted" : "Normal",
                    anchor.confidence.formatted(.percent.precision(.fractionLength(1))), status)
        }
    }

    private func number(_ title: String, _ value: Binding<Double>, width: CGFloat = 112) -> some View {
        HStack {
            Text(title)
            TextField(title, value: value, format: .number.grouping(.never).precision(.fractionLength(0...6)))
                .frame(width: width).shortcutField(title)
        }
    }

    private func channels(_ label: String, count: Int, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(0..<count, id: \.self) { Text(String($0 + 1)) }
        }.fixedSize()
    }
}

/// Plot just the current page. Confidence order in the list never connects
/// samples out of chronological order on the graph.
private struct TimingPlot: View {
    let model: TimingEditor
    private struct Point {
        let id: UUID
        let frame: Double
        let value: Double
        let excluded: Bool
    }

    private var points: [Point] {
        if model.alignment {
            return model.visibleAnchors.map {
                Point(id: $0.id, frame: $0.source, value: $0.delay, excluded: !$0.enabled)
            }.sorted { $0.frame < $1.frame }
        }
        return model.displayedSpeeds.map { Point(id: $0.id, frame: Double($0.frame), value: $0.percent, excluded: false) }
    }

    var body: some View {
        let data = points
        if let first = data.first, let last = data.last {
            let top = data.map(\.value).max() ?? 0
            let bottom = data.map(\.value).min() ?? 0
            let unit = model.alignment ? "f" : "%"
            GeometryReader { geometry in
                let size = geometry.size
                let locations = data.map { point -> CGPoint in
                    let x = last.frame == first.frame ? 0.5 : (point.frame - first.frame) / (last.frame - first.frame)
                    let y = top == bottom ? 0.5 : (top - point.value) / (top - bottom)
                    return CGPoint(x: 96 + x * max(1, size.width - 108), y: 8 + y * (size.height - 16))
                }
                Canvas { context, size in
                    context.draw(Text("\(top.formatted()) \(unit)").font(.caption), at: .init(x: 85, y: 9), anchor: .trailing)
                    if top != bottom {
                        context.draw(Text("\(bottom.formatted()) \(unit)").font(.caption), at: .init(x: 85, y: size.height - 9), anchor: .trailing)
                    }
                    var trace = Path()
                    for (index, point) in data.enumerated() where !point.excluded {
                        if trace.isEmpty { trace.move(to: locations[index]) } else { trace.addLine(to: locations[index]) }
                    }
                    context.stroke(trace, with: .color(.accentColor), lineWidth: 1.5)
                    for (index, point) in data.enumerated() {
                        let p = locations[index]
                        let box = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
                        context.fill(point.excluded ? Path(box) : Path(ellipseIn: box), with: .color(point.excluded ? .orange : .primary))
                        if point.id == model.selected {
                            context.stroke(Path(ellipseIn: box.insetBy(dx: -3, dy: -3)), with: .color(.accentColor), lineWidth: 2)
                        }
                    }
                }.contentShape(Rectangle()).onTapGesture { location in
                    func distance(_ index: Int) -> CGFloat {
                        hypot(locations[index].x - location.x, locations[index].y - location.y)
                    }
                    if let index = locations.indices.min(by: { distance($0) < distance($1) }) { model.selected = data[index].id }
                }
            }.frame(height: 48).background(.background, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.alignment ? "Delay in frames" : "Speed in percent")
                .accessibilityValue("\(data.count) points, minimum \(bottom.formatted()), maximum \(top.formatted())")
                .accessibilityAdjustableAction { direction in
                    let index = data.firstIndex(where: { $0.id == model.selected }) ?? 0
                    model.selected = data[min(data.count - 1, max(0, index + (direction == .increment ? 1 : -1)))].id
                }
        }
    }
}
