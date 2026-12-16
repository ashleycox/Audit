import AppKit
import Observation

enum TimelineNavigationDialog: Hashable, Identifiable {
    case selectionEnds
    case position, selection, cutMeasurements, namedRanges
    case nameRange(Range<Int>)
    var id: Self { self }
}

struct TrackFocusRequest: Equatable {
    let id = UUID()
    let track: UUID
}

@MainActor @Observable
final class TimelineSession {
    private(set) var project = TimelineProject() {
        didSet {
            cachedDuration = nil
            cachedCueIndex = nil
            cachedBrowserEntries = nil
            cachedTrackNames = nil
            playbackPeakHold.removeMissingTracks(in: Set(project.tracks.map(\.id)))
        }
    }
    @ObservationIgnored private var cachedCueIndex: (frames: [Int], names: [Int: [String]])?
    @ObservationIgnored private var cachedBrowserEntries: (rows: [TimelineBrowserEntry], byID: [TimelineBrowserEntry.ID: TimelineBrowserEntry])?

    // A meter refresh can touch every header and mixer strip. Build the
    // name index once for this project snapshot and share it between them.
    @ObservationIgnored private var cachedTrackNames: TrackNames?
    var trackNames: TrackNames {
        let tracks = project.tracks
        if let cachedTrackNames { return cachedTrackNames }
        let names = TrackNames(tracks: tracks)
        cachedTrackNames = names
        return names
    }

    var browserEntries: [TimelineBrowserEntry] { browserIndex.rows }
    func browserEntry(_ id: TimelineBrowserEntry.ID) -> TimelineBrowserEntry? { browserIndex.byID[id] }

    private var browserIndex: (rows: [TimelineBrowserEntry], byID: [TimelineBrowserEntry.ID: TimelineBrowserEntry]) {
        let snapshot = project
        // Reuse the index across filter and focus updates. Its lifetime follows the current
        // project.
        if let cachedBrowserEntries { return cachedBrowserEntries }
        let rows = snapshot.browserEntries(folderPath: folderPath)
        let index = (rows: rows, byID: Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        cachedBrowserEntries = index
        return index
    }

    var cueIndex: (frames: [Int], names: [Int: [String]]) {
        if let cachedCueIndex { return cachedCueIndex }
        let tracks = selectedTracks.isEmpty ? project.audibleTracks : project.tracks.filter { selectedTracks.contains($0.id) }
        let grouped = Dictionary(grouping: project.cues(in: tracks), by: \.frame)
        let index: (frames: [Int], names: [Int: [String]]) = (grouped.keys.sorted(), grouped.mapValues { cues in
            var seen = Set<String>()
            return cues.compactMap { $0.name.isEmpty || !seen.insert($0.name).inserted ? nil : $0.name }
        })
        cachedCueIndex = index
        return index
    }
    var selectedTracks: Set<UUID> = [] {
        didSet {
            if selectedTracks != oldValue {
                if previewingEdit { halt() }
                cachedCueIndex = nil
                passageChannel = .both
            }
        }
    }
    var passageChannel = StereoEditTarget.both {
        didSet { if oldValue != passageChannel && previewingEdit { halt() } }
    }
    var trackDialog: TrackDialog?
    let browser = TimelineBrowserState()
    var crossfadePreviewError: String?
    var collapsedFolders: Set<UUID> = []
    var trackSelectionAnchor: UUID?
    var selectedRegion: UUID?
    var keyboardFocusTrack: UUID?
    private(set) var keyboardFocusRequest: TrackFocusRequest?
    var navigationDialog: TimelineNavigationDialog?
    var showsEditComparison = false
    var cutMeasurement: PreviewMeasurementView.Work?
    var position = 0
    var selection = 0..<0 {
        didSet { if oldValue != selection && previewingEdit { halt() } }
    }
    var visibleRange = 0..<0
    var previousTimelineViewport: Range<Int>?
    @ObservationIgnored var holdsTimelineViewport = false
    let panels = TimelinePanels()
    var trackHeadersVisible = true
    var trackLaneHeights: [UUID: CGFloat] = [:]
    var rulerScrubEnabled = false
    @ObservationIgnored var rulerScrubTracking = false
    var auditionPosition: Int?
    var status = "Stopped" {
        didSet { if oldValue != status, !rulerScrubTracking { speech.report(.transport, state: speechState, text: status) } }
    }
    var speechState: SpeechTransport { recording ? .recording : SpeechTransport(label: status) }
    let notices = EditorNotices()
    var errorMessage: String? {
        get { notices.latest }
        set {
            if let newValue { warn(newValue) }
            else { notices.dismiss() }
        }
    }

    func warn(_ message: String, playback: Bool = false) {
        if notices.add(message, playback: playback) { speech.warning(message, in: analysisDocument) }
    }
    var captureStarting = false
    // A first recording has a route and live meters before there is
    // anything to save, select or undo in the project.
    var firstRecordingTrack: TimelineTrack?
    var cueSchedule: RecordingLeadIn.Schedule?
    // Preserve exactly which inputs were reviewed at the Record command
    // while a level check shuts down and while the count-in prepares.
    @ObservationIgnored var recordAfterCheck: ProjectRecordingPlan?
    var activeRecordingPlan: ProjectRecordingPlan?
    @ObservationIgnored let prepareLead: RecordingLeadIn.Preparation
    var recording = false
    var recordingSeconds = 0.0
    var recordingSource: String?
    var finishingRecording = false
    var busy = false
    var liveWarnings: [String] = []
    var liveCaption: String?
    var recentRecordingWarnings: (review: RecordingWarningReview, revision: UUID)?
    var inputPeak: Float = 0
    var checkingInputs = false
    private(set) var unavailablePlugins = Set<PluginDescriptor>()
    @ObservationIgnored private(set) var pluginCheck: Task<Set<PluginDescriptor>, Error>?
    @ObservationIgnored private var checkedPlugins = Set<PluginDescriptor>()
    var monitorStatus: String?
    var masterLevels: [Float] = []
    var trackLevels: [UUID: Float] = [:]
    var playbackPeakHold = TimelinePlaybackPeakHold()
    @ObservationIgnored var liveEditors: [UUID: NSWindowController] = [:]
    // nil means discovery has not finished yet. An empty result, including
    // one after a failed scan, cannot confirm any assigned input route.
    private(set) var discoveredInputs: [InputChoice]?
    @ObservationIgnored var inputRefreshToken: UUID?
    @ObservationIgnored private(set) var inputRevision: UInt64 = 0
    var availableInputs: [InputChoice] {
        get { discoveredInputs ?? [] }
        set {
            inputRevision &+= 1
            if discoveredInputs != newValue { discoveredInputs = newValue }
        }
    }

    /// The recording path also polls for app audio and channel changes.
    /// Never replace a newer scan, including the one read at capture start.
    func acceptPathInputs(_ inputs: [InputChoice], since revision: UInt64) {
        guard inputRevision == revision, inputRefreshToken == nil, recordingInventory == nil else { return }
        availableInputs = EquipmentRole.inputChoices(defaults) + inputs
    }
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored weak var undoHistory: DocumentUndoHistory?
    @ObservationIgnored weak var analysisDocument: NSDocument?
    @ObservationIgnored var documentAllowsEdits: () -> Bool = { true }
    @ObservationIgnored var finishTrackPresentation: (() -> Void)?
    @ObservationIgnored var onRelink: (() -> Void)?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onCaptureInOpenUndoGroup: (() -> Void)?
    @ObservationIgnored let pausedWinding = PausedWinding()
    @ObservationIgnored let transport: any TimelinePlayback
    @ObservationIgnored let preferences: ProjectPreferences?
    @ObservationIgnored let recoverySchedule = ProjectRecoverySchedule()
    @ObservationIgnored var projectSettings: SettingsWindowController?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let speech: EditorSpeech
    @ObservationIgnored let recorder = RecordingSession()
    @ObservationIgnored var auditionSpan: PlaybackSpan?
    @ObservationIgnored var playbackOrigin: Int?
    @ObservationIgnored var playsSequence = false
    @ObservationIgnored var pendingContinuation: Task<Void, Never>?
    // Audition controls observe this transition, including the preparation phase.
    var playbackPurpose = TimelinePlaybackPurpose.play
    @ObservationIgnored var activeMeterRead: (@Sendable (Int) -> TimelinePlaybackSource.Levels)?
    @ObservationIgnored var playing = false
    @ObservationIgnored var speed = 1.0
    @ObservationIgnored var slowPlaybackHeld = false
    @ObservationIgnored var forwardPlayback: TimelineForwardPlayback?
    @ObservationIgnored var cachedPlayback: TimelinePlaybackSource?
    @ObservationIgnored var recentAudio: TimelinePlaybackSource.RecentAudio?
    @ObservationIgnored var frozenTracks: [UUID: FrozenTrack] = [:]
    @ObservationIgnored var ticker: Task<Void, Never>?
    @ObservationIgnored var operation: Task<Void, Never>?
    @ObservationIgnored var playbackRequest: Task<Void, Never>?
    @ObservationIgnored var meterRead: Task<Void, Never>?
    @ObservationIgnored var recordTask: Task<Void, Never>?
    @ObservationIgnored var captureTransition: Task<Bool, Never>?
    // An isolated recording session can supply its own device inventory,
    // source and take writer without consulting the Mac's inputs.
    @ObservationIgnored let recordingInventory: RecordingPathInventory?
    @ObservationIgnored let startCapture: ProjectCaptureRequest.Start
    @ObservationIgnored let finishCapture: @Sendable (isolated RecordingSession) async throws -> CaptureResult
    @ObservationIgnored var anchor = 0
    @ObservationIgnored var recordOrigin = 0
    @ObservationIgnored var recordingToLanes = false
    @ObservationIgnored var alignmentMeasured = false
    /// Only an arrangement still owned by an audio file needs a save reminder.
    /// This belongs to the open document, never the project or its undo stack.
    var showsMixSaveNotice = false
    @ObservationIgnored var revisionDidChange: (() -> Void)?
    var revision = UUID() { didSet { revisionDidChange?() } }
    @ObservationIgnored var recoveryFolders: Set<URL> = []
    init(speech: EditorSpeech? = nil, defaults: UserDefaults = .standard, transport: (any TimelinePlayback)? = nil,
         preferences: ProjectPreferences? = nil,
         prepareLead: @escaping RecordingLeadIn.Preparation = RecordingLeadIn.preparation,
         recordingInventory: RecordingPathInventory? = nil,
         startCapture: @escaping ProjectCaptureRequest.Start = ProjectCaptureRequest.start,
         finishCapture: @escaping @Sendable (isolated RecordingSession) async throws -> CaptureResult = { try await $0.finish() }) {
        self.preferences = preferences
        let defaults = preferences?.defaults ?? defaults
        self.defaults = defaults
        self.transport = transport ?? AudioTransport(defaults: defaults)
        self.speech = speech ?? EditorSpeech(defaults: defaults)
        self.prepareLead = prepareLead
        self.recordingInventory = recordingInventory
        self.startCapture = startCapture
        self.finishCapture = finishCapture
        preferences?.changed = { [weak self] data in
            guard let self, project.preferences != data else { return }
            project.preferences = data
            // A new override also needs a project destination when a sound
            // has just been promoted, without changing its audio revision.
            revisionDidChange?()
            onChange?()
            analysisDocument?.updateChangeCount(.changeDone)
        }
        self.speech.positionContext = { [weak self] frame, field in self?.spokenContext(at: frame, field: field) }
    }

    /// Synchronise a setting included in a successful Save As snapshot.
    /// The package on disk already contains the change, so this must not
    /// register a new edit or fire a second document change notification.
    func acceptSavedPreferences(_ data: Data?) {
        project.preferences = data
        preferences?.load(data)
    }

    private func spokenContext(at frame: Int, field: SpokenField) -> String? {
        switch field {
        case .time: return nil
        case .channel: return passageChannel.title
        case .track:
            let names = project.tracks.filter { selectedTracks.contains($0.id) }.map { trackNames[$0] }
            return names.isEmpty ? nil : names.joined(separator: ", ")
        case .cue:
            let index = cueIndex
            guard let offset = index.frames.lastIndex(where: { $0 <= frame }) else { return nil }
            let names = index.names[index.frames[offset]] ?? []
            return names.isEmpty ? "Marker \(offset + 1)" : names.map { "Marker " + $0 }.joined(separator: ", ")
        }
    }

    var selectedTrack: TimelineTrack? { project.tracks.first { selectedTracks.contains($0.id) } }
    var selectedInsertChain: [PluginInsert] { selectedTrack?.inserts ?? [] }
    var masterInsertChain: [PluginInsert] { project.masterInserts }
    // Playhead ticks, meter refreshes and command validation all read
    // duration. Scan the clips once per project instead of once per read.
    // Reading project on a hit keeps the observation dependency intact.
    @ObservationIgnored private var cachedDuration: Int?
    var duration: Int {
        let snapshot = project
        if let cachedDuration { return cachedDuration }
        let end = snapshot.duration
        cachedDuration = end
        return end
    }

    var rate: Double { project.sampleRate }
    var editingAvailable: Bool {
        // Buttons, context menus and assigned keys must honour the same
        // capture transition, including the interval before the first sample.
        !busy && !captureStarting && !finishingRecording && !recording && !checkingInputs
            && project.missingMedia.isEmpty && documentAllowsEdits()
    }

    func editSelectedTrackEffects() {
        guard selectedTracks.count == 1, let track = selectedTrack else { return }
        editTrackEffects(track.id)
    }

    func editTrackEffects(_ id: UUID) {
        guard editingAvailable, let track = project.tracks.first(where: { $0.id == id }), !track.locked else { return }
        let format = project.format(of: track), original = track.inserts
        PluginWindows.shared.edit(original, title: trackNames[track] + " Effects", owner: analysisDocument, channelInserts: format == .stereo, defaults: defaults, onClose: finishTrackPresentation) { [weak self] chain in
            guard let self, chain != original else { return }
            guard self.editingAvailable, let current = self.project.tracks.first(where: { $0.id == id }),
                  !current.locked, self.project.format(of: current) == format, current.inserts == original else {
                self.errorMessage = "The track or its effects changed. Reopen Track Effects before applying these settings."
                return
            }
            self.updateTrack(id, action: "Track Effects") { $0.inserts = chain }
        }
    }

    func setMasterInsertChain(_ chain: [PluginInsert]) {
        guard editingAvailable else { return }
        var next = project
        next.masterInserts = chain
        commit(next, action: "Master Effects")
    }

    func setMasterGain(_ gain: Double) {
        guard editingAvailable, (-96...24).contains(gain) else { return }
        var next = project
        next.masterGainDB = gain
        commit(next, action: "Master Gain")
    }

    func checkPlugins(force: Bool = false) {
        let descriptors = project.pluginDescriptors
        // | descriptors != checkedPlugins else | Rescan when the project uses a different set of
        // component identities or when the user explicitly refreshes availability. A scan
        // invalidates cached playback built with previous availability.
        guard force || descriptors != checkedPlugins else { return }
        pluginCheck?.cancel()
        checkedPlugins = descriptors
        unavailablePlugins.formIntersection(descriptors)
        meterRead?.cancel()
        cachedPlayback = nil
        frozenTracks.removeAll()
        recentAudio = nil
        guard !descriptors.isEmpty else { pluginCheck = nil; return }
        pluginCheck = Task { [weak self] in
            let missing = try await PluginCatalog.unavailable(in: descriptors)
            try Task.checkCancellation()
            self?.unavailablePlugins = missing
            return missing
        }
    }

    func load(_ snapshot: TimelineProject) {
        halt()
        playbackPeakHold = TimelinePlaybackPeakHold()
        browser.reset()
        collapsedFolders.removeAll()
        trackLaneHeights = trackLaneHeights.filter { id, _ in snapshot.tracks.contains { $0.id == id } }
        holdsTimelineViewport = false
        previousTimelineViewport = nil
        trackSelectionAnchor = nil
        passageChannel = .both
        preferences?.load(snapshot.preferences)
        panels.pin = nil
        trackHeadersVisible = defaults.object(forKey: "newTrack.headers") as? Bool ?? true
        project = snapshot
        checkPlugins(force: true)
        revision = UUID()
        meterRead?.cancel()
        cachedPlayback = nil
        frozenTracks.removeAll()
        recentAudio = nil
        selectedTracks = defaults.bool(forKey: "timelineEditAllTracks")
            ? Set(snapshot.tracks.map(\.id)) : Set(snapshot.tracks.prefix(1).map(\.id))
        requestTrackFocus(selectedTrack?.id)
        position = 0
        selection = 0..<duration
        visibleRange = FollowPlayhead.openingRange(duration: duration, rate: snapshot.sampleRate, defaults: defaults)
        status = "Stopped"
    }

    func relink(_ id: UUID, to url: URL) {
        guard !busy, project.missingMedia[id] != nil else { return }
        repair { try await TimelineArchive.relink(id, in: $0, to: url) }
    }

    var relinkIssue: String?

    func relink(_ review: MediaReview, completion: @escaping @MainActor () -> Void) {
        guard !busy, review.sources.contains(where: { $0.selected != nil }) else { return }
        repair(completion: completion) { try await TimelineArchive.relink(review, in: $0) }
    }

    private func repair(completion: (@MainActor () -> Void)? = nil,
                        load: @escaping @MainActor (TimelineProject) async throws -> TimelineProject) {
        busy = true
        relinkIssue = nil
        let original = project
        operation = WorkingFolders.task(in: defaults) { [weak self] in
            defer { self?.busy = false }
            do {
                var repaired = try await load(original)
                try Task.checkCancellation()
                guard let self else { return }
                repaired.preferences = self.project.preferences
                self.project = repaired
                self.onChange?()
                self.onRelink?()
                completion?()
            } catch is CancellationError {} catch {
                let issue = OperationIssue(error, context: .relink)
                guard !issue.cancelled else { return }
                if completion != nil { self?.relinkIssue = issue.explanation }
                else { self?.errorMessage = issue.explanation }
            }
        }
    }

    func showProjectSettings(_ pane: SettingsPane? = nil, setting: SettingEntry? = nil) {
        guard let preferences else { return }
        let controller = projectSettings ?? SettingsWindowController(defaults: defaults, project: preferences)
        projectSettings = controller
        if let pane { controller.navigation.open(pane, setting: setting) }
        controller.attach(self)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        inputRefreshToken = nil
        panels.close()
        panels.mixer?.close()
        panels.mixer = nil
        recoverySchedule.close()
        projectSettings?.attach(nil)
        projectSettings?.close()
        projectSettings = nil
        meterRead?.cancel()
        pluginCheck?.cancel()
        closeLiveEditors()
        halt()
        operation?.cancel()
        captureTransition?.cancel()
        recordTask?.cancel()
        let capture = recorder
        Task { await capture.discardActiveResources() }
    }

    private struct EditPosition {
        let frame: Int
        let interval: Range<Int>
        let view: Range<Int>
        let tracks: Set<UUID>
        let region: UUID?
        let focus: UUID?
        let trackAnchor: UUID?
        let channel: StereoEditTarget
        let revision: UUID
    }

    /// Review metadata is editable during playback. Publish a value snapshot
    /// without stopping transport or invalidating a sample-based analysis.
    func storeReview(_ review: ProjectEditReview?, versions: [ProjectEditReview.Version]) {
        project.review = review
        project.reviewVersions = versions
        onChange?()
        analysisDocument?.updateChangeCount(.changeDone)
    }

    /// Opt in per project. A checkpoint can keep unused takes on disk.
    /// Changing this setting does not change the mix or playback revision.
    func setEditHistory(_ enabled: Bool) {
        guard editingAvailable, !captureStarting, enabled != project.keepsEditHistory else { return }
        project.keepsEditHistory = enabled
        onChange?()
        analysisDocument?.updateChangeCount(.changeDone)
    }

    /// This is an explicitly chosen snapshot, independent of the current
    /// scope. Opening it verifies the sample digest again after any edit.
    func storeAnalysis(_ attachment: ProjectAnalysis?) {
        let previous = project.attachedAnalysis
        undoManager?.registerUndo(withTarget: self) { $0.storeAnalysis(previous) }
        undoManager?.setActionName(attachment == nil ? "Remove Project Analysis" : "Store Analysis in Project")
        project.attachedAnalysis = attachment
        onChange?()
        if undoManager == nil { analysisDocument?.updateChangeCount(.changeDone) }
    }

    @discardableResult func commit(_ next: TimelineProject, action: String) -> Bool {
        install(next, action: action, restoring: nil)
    }

    @discardableResult private func install(_ next: TimelineProject, action: String, restoring cursor: EditPosition?) -> Bool {
        let old = project
        var next = next
        next.preferences = old.preferences
        // Coordinates belong to the captured arrangement. An unrelated edit
        // preserves that review as a checkpoint instead of silently rebasing it.
        if cursor == nil, next.appliedReview == old.appliedReview {
            next.appliedReview = nil
        }
        if cursor == nil, let active = old.review, next.review?.id == active.id {
            next.reviewVersions.append(.init("Before " + action, project: old))
            next.review = nil
        }
        // Ordinary edits share the version list with explicit checkpoints.
        // Never evict a named version or the source of an applied review.
        // Reaching a previous undo position must not create another checkpoint.
        if cursor != nil {
            next.keepsEditHistory = old.keepsEditHistory
            next.preserveNamedVersions(from: old)
        }
        if cursor == nil, old.keepsEditHistory, next.reviewVersions.count == old.reviewVersions.count {
            next.reviewVersions.append(.init("Before " + action, project: old, automatic: true))
            let automatic = next.reviewVersions.filter { $0.automatic == true }
            if automatic.count > 50 {
                let expired = Set(automatic.dropLast(50).map(\.id))
                next.reviewVersions.removeAll { expired.contains($0.id) }
            }
            next.assets.merge(old.assets) { active, _ in active }
        }
        // Capture the view and keyboard state with the old project. Undo restores the associated
        // timeline coordinates as well as the audio arrangement.
        let previous = EditPosition(frame: currentPosition(), interval: selection, view: visibleRange,
                                    tracks: selectedTracks, region: selectedRegion, focus: keyboardFocusTrack, trackAnchor: trackSelectionAnchor, channel: passageChannel, revision: revision)
        guard (try? next.validate()) != nil else { errorMessage = "This edit would create invalid clip bounds."; return false }
        // Drop unreferenced assets from the new snapshot only. The snapshot retained by undo still
        // owns every source needed by the previous edit.
        let prepared = next.retainingReferencedMedia()
        guard (try? prepared.validateNamedRanges()) != nil else { errorMessage = "This edit would create invalid named ranges."; return false }
        undoManager?.registerUndo(withTarget: self) { session in session.install(old, action: action, restoring: previous) }
        undoManager?.setActionName(action)
        undoHistory?.recordEdit(in: undoManager)
        let previousEnd = duration
        // The project clock describes the mix, even if individual regions
        // move. Only ordinary playback should follow a new arrangement.
        let resume = (playing || status == "Preparing playback") && !playsSequence && !slowPlaybackHeld &&
            speed > 0 && !recording && !captureStarting
        let velocity = speed
        let origin = playbackOrigin
        let stop = auditionSpan?.finish
        let purpose = playbackPurpose
        let keepStream: Bool
        if resume, case .play = purpose {
            keepStream = TimelinePlaybackSource.sameMix(old, prepared)
        } else { keepStream = false }
        if !keepStream { halt() }
        project = prepared
        checkPlugins()
        revision = cursor?.revision ?? UUID()
        meterRead?.cancel()
        // Invalidate the overall source when audible state changes, while retaining bounded audio
        // blocks and individual track renders that a new source may still reuse.
        if let cachedPlayback, !cachedPlayback.matches(next.playbackSnapshot(omitting: unavailablePlugins)) {
            recentAudio = cachedPlayback.recentAudio()
            frozenTracks = cachedPlayback.frozen
            self.cachedPlayback = nil
        }
        if !frozenTracks.isEmpty {
            let active = next.playbackSnapshot(omitting: unavailablePlugins)
            frozenTracks = active.audibleTracks.reduce(into: [:]) { retained, track in
                if let frozen = frozenTracks[track.id], frozen.identity == TrackRenderIdentity(track, in: active) {
                    retained[track.id] = frozen
                }
            }
        }
        let end = duration
        position = min(position, end)
        selection = selection.clamped(to: 0..<end)
        visibleRange = visibleRange.upperBound == previousEnd ? min(visibleRange.lowerBound, end)..<end : visibleRange.clamped(to: 0..<end)
        selectedTracks.formIntersection(next.tracks.map(\.id))
        if selectedTracks.isEmpty, !previous.tracks.isEmpty || old.tracks.isEmpty, let first = next.tracks.first {
            selectedTracks = [first.id]
        }
        if let id = selectedRegion, !next.tracks.contains(where: { $0.regions.contains { $0.id == id } }) { selectedRegion = nil }
        if let cursor {
            position = min(max(0, cursor.frame), end)
            selection = cursor.interval.clamped(to: 0..<end)
            visibleRange = cursor.view.clamped(to: 0..<end)
            selectedTracks = cursor.tracks.intersection(next.tracks.map(\.id))
            selectedRegion = cursor.region
            passageChannel = cursor.channel
            trackSelectionAnchor = cursor.trackAnchor
            let track = cursor.focus.flatMap { id in next.tracks.contains { $0.id == id } ? id : nil } ?? selectedTrack?.id
            // Undo can change the command target while the browser retains keyboard focus. Restore
            // focus to the browser's list in that case.
            if browser.visible && browser.retainsFocus {
                setTrackCommandTarget(track)
                if browser.selectedID != nil { browser.requestFocus(.list) }
            } else {
                requestTrackFocus(track, preservingSelectionAnchor: true)
            }
        }
        if let id = keyboardFocusTrack, !next.tracks.contains(where: { $0.id == id }) { requestTrackFocus(selectedTrack?.id) }
        if selectedTracks.isEmpty || next.tracks.contains(where: { selectedTracks.contains($0.id) && next.format(of: $0) != .stereo }) { passageChannel = .both }
        if keepStream { position = previous.frame }
        onChange?()
        if resume, !keepStream, case .play = purpose, previous.frame < min(end, stop ?? end) {
            let limit = stop.map { min($0, end) }
            let start = previous.frame
            // Some edits release their busy guard in a defer immediately
            // after committing. Pause, Close or another play request cancels
            // this continuation before it can steal the transport.
            if busy {
                pendingContinuation = Task { [weak self] in
                    guard !Task.isCancelled, let self, !busy, !recording, !captureStarting else { return }
                    pendingContinuation = nil
                    play(velocity, from: start, until: limit, returningTo: origin)
                }
            } else {
                play(velocity, from: start, until: limit, returningTo: origin)
            }
        }
        return true
    }

    func updateTrack(_ id: UUID, action: String, mutation: (inout TimelineTrack) -> Void) {
        guard editingAvailable, let index = project.tracks.firstIndex(where: { $0.id == id }) else { return }
        var next = project
        mutation(&next.tracks[index])
        commit(next, action: action)
    }

    func addTrack() { addTrack(format: newTrackFormat) }

    func requestTrackFocus(_ track: UUID?, preservingSelectionAnchor: Bool = false) {
        if !preservingSelectionAnchor { trackSelectionAnchor = track }
        if let track, let folder = project.tracks.first(where: { $0.id == track })?.folderID { revealFolder(folder) }
        keyboardFocusTrack = track
        keyboardFocusRequest = track.map { TrackFocusRequest(track: $0) }
    }

    /// A request belongs to the session, not to an individual view. A lazy
    /// stack can replace the responder after scrolling, closing a folder or
    /// resizing the window. A replacement must not replay an earlier jump.
    func consumeTrackFocus(_ request: TrackFocusRequest) -> Bool {
        guard keyboardFocusRequest == request else { return false }
        keyboardFocusRequest = nil
        return true
    }

    func setTrackCommandTarget(_ track: UUID?) {
        if keyboardFocusTrack != track { keyboardFocusTrack = track }
        if keyboardFocusRequest != nil { keyboardFocusRequest = nil }
    }

    func removeSelectedTracks() { removeTracks(selectedTracks) }

    func removeTracks(_ ids: Set<UUID>) {
        guard editingAvailable, !ids.isEmpty else { return }
        guard !project.tracks.contains(where: { ids.contains($0.id) && $0.locked }) else {
            errorMessage = "Unlock the selected tracks before removing them."
            return
        }
        // Prefer the next visible neighbour, then the previous one. Focus
        // may be on a different lane from the edit selection. Removing it
        // must not select the replacement just to give it keyboard focus.
        let order = visibleTrackIDs
        let neighbour = keyboardFocusTrack.flatMap { id -> UUID? in
            guard ids.contains(id), let index = order.firstIndex(of: id) else { return nil }
            return order[index...].first { !ids.contains($0) }
                ?? order[..<index].last { !ids.contains($0) }
        }
        var next = project
        next.tracks.removeAll { ids.contains($0.id) }
        guard next.tracks.count < project.tracks.count else { return }
        for index in next.tracks.indices {
            // If the comp goes away, keep its recordings as ordinary muted
            // tracks. Undo restores the complete set of relationships.
            if let comp = next.tracks[index].takeLane?.destination, ids.contains(comp) { next.tracks[index].takeLane = nil }
            if let id = next.tracks[index].automation?.output, ids.contains(id) { next.tracks[index].automation?.output = nil }
            for id in ids { next.tracks[index].automation?.sends.removeValue(forKey: id) }
        }
        guard commit(next, action: "Remove Tracks") else { return }
        if let neighbour { requestTrackFocus(neighbour, preservingSelectionAnchor: true) }
    }

    func importFiles(_ urls: [URL], at frame: Int? = nil, into trackID: UUID? = nil,
                     retryFromSound: (() -> Bool)? = nil) {
        guard editingAvailable, !urls.isEmpty,
              trackID == nil || project.tracks.contains(where: { $0.id == trackID && !$0.locked }) else { return }
        busy = true
        let version = revision
        let targetRate = rate
        let start = max(0, frame ?? position)
        let row = ActivityLedger.shared.begin(.open, "Import Audio", document: analysisDocument, total: urls.count) { [weak self] in
            self?.operation?.cancel()
        }
        operation = WorkingFolders.task(in: defaults) { [weak self] in
            defer {
                self?.busy = false
                self?.operation = nil
                if retryFromSound != nil { self?.finishTrackPresentation?() }
            }
            do {
                try Task.checkCancellation()
                let media = try await TimelinePCM.importMedia(urls, rate: targetRate) { index, file in
                    row.update("Reading " + file.lastPathComponent, completed: index)
                }
                try Task.checkCancellation()
                guard let self, self.revision == version, self.documentAllowsEdits() else { throw CancellationError() }
                var next = self.project
                var imported = Set<UUID>()
                let destination = trackID.flatMap { id in next.tracks.firstIndex { $0.id == id && !$0.locked } }
                if trackID != nil, destination == nil { throw CancellationError() }
                let group = UUID()
                var insertion = start
                for (name, audio) in media {
                    // Imported files start together when each gets its own track. Files inserted
                    // into one chosen track are laid end to end.
                    let clipStart = destination == nil ? start : insertion
                    guard audio.frameCount <= Int.max - clipStart else { throw AudioEditError.invalidRange }
                    let id = UUID()
                    next.assets[id] = audio
                    let region = freshClip(TimelineRegion(asset: id, name: name, start: clipStart, source: 0..<audio.frameCount))
                    if let destination {
                        next.tracks[destination].regions.append(region)
                        imported.insert(next.tracks[destination].id)
                        insertion = region.end
                        continue
                    }
                    let format: TrackFormat? = audio.channelCount == 1 ? .mono : (audio.channelCount == 2 ? .stereo : nil)
                    let track = freshTrack(TimelineTrack(name: name, regions: [region], format: format),
                                           index: next.tracks.count, group: group, automaticName: false)
                    next.tracks.append(track)
                    imported.insert(track.id)
                }
                guard self.commit(next, action: "Import Audio") else { throw CancellationError() }
                self.selectedTracks = imported
                self.requestTrackFocus(self.selectedTrack?.id)
                self.selection = start..<(destination == nil ? next.duration : insertion)
                row.finish(.completed, "Added audio to the project.")
            } catch {
                row.failed(error, recovery: "No clips were added. Check that all the source files are available.") { [weak self] in
                    if let retryFromSound { return retryFromSound() }
                    guard let self, editingAvailable, revision == version else { return false }
                    importFiles(urls, at: start, into: trackID)
                    return busy
                }
                if row.state == .failed { self?.errorMessage = row.message + " " + row.recovery }
            }
        }
    }
}

struct TimelineClipboard: Sendable {
    let tracks: [[TimelineRegion]]
    let media: [UUID: AudioClip]
    let frames: Int
    let rate: Double
    var formats: [TrackFormat?]? = nil
    var projectCues: [AudioClip.Cue] = []
}

extension TimelineClipboard {
    init(audio: AudioClip) {
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Pasted Audio", start: 0, source: 0..<audio.frameCount)
        let format: TrackFormat? = audio.channelCount == 1 ? .mono : (audio.channelCount == 2 ? .stereo : nil)
        self.init(tracks: [[region]], media: [id: audio], frames: audio.frameCount, rate: audio.sampleRate, formats: [format])
    }

    @concurrent static func converting(_ audio: AudioClip, to rate: Double) async throws -> Self {
        let converted = try audio.converted(toSampleRate: rate, channels: audio.channelCount)
        guard converted.frameCount > 0 else { throw AudioEditError.invalidRange }
        return Self(audio: converted)
    }
}

extension TimelineSession {
    /// An empty arrangement may still have a complete previous take.
    var canManageVersions: Bool {
        editingAvailable && !captureStarting && (duration > 0 || !project.reviewVersions.isEmpty || project.review != nil)
    }
}
