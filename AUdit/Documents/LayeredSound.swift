import AppKit
import SwiftUI

enum LayeredSound {
    struct Source: Codable, Sendable {
        let channels: Int
        let format: AudioClip.SourceFormat?
    }

    /// Undo registrations made before adding tracks still belong to the original
    /// waveform editor after Save Project As. Mirror those edits at the point
    /// where the project history meets the waveform history.
    @MainActor final class WaveformHistory {
        private weak var timeline: TimelineSession?
        private var lastWaveformRevision: UUID?
        private var sourceTrack: TimelineTrack?
        private var trackID = UUID()
        private var regionID = UUID()

        func updateSavedProject(in document: SoundDocument, audio: AudioClip) {
            guard document.fileType == SoundDocument.projectType, let editor = document.waveform,
                  let session = document.timelineSession, let baseline = document.originalTimelineRevision,
                  let undo = document.undoManager, undo.isUndoing || undo.isRedoing,
                  session.revision == baseline || (timeline === session && session.revision == lastWaveformRevision) else { return }
            if timeline !== session {
                timeline = session
                sourceTrack = session.project.tracks.first
                trackID = sourceTrack?.id ?? UUID()
                regionID = sourceTrack?.regions.first?.id ?? UUID()
            }

            let name = sourceTrack?.name ?? (editor.displayName as NSString).deletingPathExtension
            var project = LayeredSound.project(from: audio, name: name.isEmpty ? "Track 1" : name, defaults: editor.defaults)
            if sourceTrack == nil && audio.frameCount == 0 {
                project.tracks = []
            } else {
                project.tracks[0].id = trackID
                if let sourceTrack {
                    project.tracks[0].input = sourceTrack.input
                    project.tracks[0].monitorsInput = sourceTrack.monitorsInput
                }
                if !project.tracks[0].regions.isEmpty { project.tracks[0].regions[0].id = regionID }
            }
            // Loading installs the waveform edit without registering a second
            // undo, drops the previous playback mix, and invalidates open effect previews.
            session.load(project)
            lastWaveformRevision = session.revision
            session.position = editor.position
            session.selection = editor.selection
            session.visibleRange = editor.visibleRange
            document.projectSnapshot.withLock { $0 = project }
        }
    }

    static func project(from audio: AudioClip, name: String, defaults: UserDefaults = .standard) -> TimelineProject {
        let asset = UUID()
        let regions = audio.frameCount > 0 ? [TimelineRegion(asset: asset, name: name, start: 0, source: 0..<audio.frameCount)] : []
        var track = TimelineTrack(name: name, regions: regions, format: audio.channelCount == 1 ? .mono : .stereo)
        RecordingPreferences.applyDefault(to: &track, defaults: defaults)
        return TimelineProject(sampleRate: audio.sampleRate, tracks: [track], assets: regions.isEmpty ? [:] : [asset: audio],
                               originalSound: Source(channels: audio.channelCount, format: audio.sourceFormat), namedRanges: audio.namedRanges)
    }

    /// Only a centred mono signal with no live stereo processing can
    /// safely be collapsed back to its original single channel.
    static func mixChannels(_ project: TimelineProject, source: AudioClip) -> Int {
        (project.originalSound?.channels ?? source.channelCount) == 1 &&
            project.masterInserts.allSatisfy(\.bypassed) && project.tracks.allSatisfy {
                project.format(of: $0) == .mono && $0.pan == 0 && $0.depth == 0 && $0.inserts.allSatisfy(\.bypassed)
            } ? 1 : 2
    }

    @concurrent static func mix(_ project: TimelineProject, source: AudioClip) async throws -> AudioClip {
        try project.validate()
        if !project.pluginDescriptors.isEmpty {
            try project.requireExportPlugins(try await PluginCatalog.unavailable(in: project.pluginDescriptors))
        }
        let mono = mixChannels(project, source: source) == 1
        var mix: AudioClip
        if project.duration == 0 {
            mix = try AudioClip.silence(frames: 0, sampleRate: project.sampleRate,
                                        channels: mono ? 1 : 2)
        } else {
            mix = try await TimelineMixer.render(project)
            if mono {
                mix = try mix.selectingChannels([0])
            }
        }
        mix.sourceFormat = project.originalSound?.format ?? source.sourceFormat
        mix.namedRanges = project.namedRanges
        if mix.channelCount != (project.originalSound?.channels ?? source.channelCount) { mix.sourceFormat?.channelLayout = nil }
        return mix
    }
}

extension SoundDocument {
    /// Keep the waveform session and its undo targets alive while the same window shows tracks.
    @discardableResult func presentTimeline(loading recovered: TimelineProject? = nil, empty: Bool = false) -> TimelineSession? {
        if let timelineSession { return timelineSession }
        guard let editor = waveform, !editor.isBusy, !savingAudio, !savingProjectPackage else { return nil }
        editor.halt()
        let name = (editor.displayName as NSString).deletingPathExtension
        let base = recovered ?? (empty ? TimelineProject(sampleRate: editor.clip.sampleRate) :
            LayeredSound.project(from: editor.clip, name: name.isEmpty ? "Track 1" : name, defaults: editor.defaults))
        let preferences = makeProjectPreferences()
        let timeline = TimelineSession(speech: editor.speech.forAnotherEditor(using: preferences.defaults), preferences: preferences)
        timeline.load(base.disarmingInputs())
        if recovered == nil {
            timeline.selection = editor.selection
            timeline.position = editor.position
            timeline.visibleRange = editor.visibleRange
            if let first = base.tracks.first { timeline.selectedTracks = [first.id] }
        }
        let baseline = timeline.revision
        originalTimelineRevision = recovered == nil ? baseline : nil
        timeline.undoManager = undoManager
        timeline.undoHistory = undoHistory
        timeline.documentAllowsEdits = { [weak self, weak timeline] in self?.timelineSession === timeline && timeline != nil }
        timeline.finishTrackPresentation = { [weak self, weak timeline] in
            guard let self, let timeline, self.timelineSession === timeline, timeline.trackDialog == nil,
                  !timeline.busy, !timeline.captureStarting, !timeline.recording, !timeline.checkingInputs,
                  timeline.revision == self.originalTimelineRevision, timeline.project.preferences == nil,
                  self.fileType != Self.projectType else { return }
            // A failed first import or split belongs to the original sound.
            // Keep its explanation visible there without speaking it twice.
            for message in timeline.notices.messages { self.waveform?.notices.add(message) }
            self.returnToWaveform(from: timeline)
        }
        timeline.onCaptureInOpenUndoGroup = { [weak self] in self?.pendingCapture.began(in: self?.undoManager) }
        timeline.onRelink = { [weak self] in
            self?.undoHistory.refreshAfterRelink()
            self?.updateChangeCount(.changeDone)
        }
        timeline.onChange = { [weak self, weak timeline] in
            guard let self, let timeline, self.timelineSession === timeline || self.dormantTimeline === timeline else { return }
            let returnToWave = self.fileType != Self.projectType && timeline.revision == self.originalTimelineRevision && timeline.project.preferences == nil
            self.projectSnapshot.withLock { $0 = returnToWave ? nil : timeline.project }
            if returnToWave, self.timelineSession != nil {
                self.returnToWaveform(from: timeline)
            } else if !returnToWave, self.timelineSession == nil {
                self.timelineSession = timeline
                self.dormantTimeline = nil
                self.showTimeline(timeline)
            }
        }
        dormantTimeline = nil
        timelineSession = timeline
        projectSnapshot.withLock { $0 = base }
        showTimeline(timeline)
        return timeline
    }

    private func showTimeline(_ timeline: TimelineSession) {
        for owner in windowControllers {
            (owner.window as? DocumentWindow)?.display(TimelineView(session: timeline).defaultAppStorage(timeline.defaults), speech: timeline.speech, waveform: false)
        }
        ApplicationActions.didChangeEditor(in: self)
    }

    // Switch the presentation back to the waveform while retaining the timeline session for
    // restoration.
    private func returnToWaveform(from timeline: TimelineSession) {
        timeline.halt()
        timelineSession = nil
        dormantTimeline = timeline
        projectSnapshot.withLock { $0 = nil }
        showWaveform()
    }

    private func showWaveform() {
        guard let editor = waveform else { return }
        for owner in windowControllers {
            (owner.window as? DocumentWindow)?.display(EditorView(session: editor), speech: editor.speech, waveform: true)
        }
    }

    func canPerformTrackCommand(_ command: EditorCommand) -> Bool? {
        guard let editor = session else { return nil }
        let ready = !editor.isBusy && !savingAudio && !savingProjectPackage
        switch command {
        case .armTracks:
            // There is no device inventory until the timeline opens. Reject
            // absent or unmapped routes here, then validate again at dispatch.
            guard ready, let input = RecordingPreferences.newTrackInput(in: editor.defaults) else { return false }
            return (try? EquipmentRole.resolved(input, defaults: editor.defaults)) != nil
        case .addDefaultTrack, .addMonoTrack, .addStereoTrack, .importReplace, .importCreate, .trackSettings, .trackEffects:
            return ready
        case .convertTrackToMono, .splitTrackToMono, .splitTrackToStereo:
            return ready && editor.clip.channelCount == 2 && editor.clip.frameCount > 0
        case .convertTrackToStereo: return ready && editor.clip.channelCount == 1
        case .moveSelectionCloseGap, .moveSelectionLeaveSilence:
            return ready && !editor.selection.isEmpty && editor.selectedChannels.count == editor.clip.channelCount
        default: return nil
        }
    }

    func performTrackCommand(_ command: EditorCommand) {
        guard canPerformTrackCommand(command) == true, let editor = session else { return }
        if command == .importReplace || command == .importCreate {
            TimelineFileCommands.chooseFiles(replacing: command == .importReplace) { urls in
                importIntoSound(urls, replacing: command == .importReplace)
            }
            return
        }
        if command == .convertTrackToMono { editor.navigation.dialog = .mixToMono; return }
        if command == .convertTrackToStereo { editor.convertWholeSound(to: .stereo); return }
        let empty = editor.clip.frameCount == 0 && [.addDefaultTrack, .addMonoTrack, .addStereoTrack].contains(command)
        guard let timeline = presentTimeline(empty: empty) else { return }
        // A cancelled dialog owns its own dismissal. Synchronous rejections
        // and failed edits have no dialog and must unwind immediately.
        let accepted = timeline.perform(command)
        if !accepted || (command != .trackSettings && command != .trackEffects && !timeline.busy) {
            timeline.finishTrackPresentation?()
        }
    }

    /// The track identifiers from an abandoned split do not exist in a
    /// new timeline. Retry the waveform command only while its source is
    /// unchanged, so the fresh project supplies its own identifiers.
    func retryInitialSplit(in timeline: TimelineSession, into format: TrackFormat) -> (() -> Bool)? {
        guard let editor = waveform, timelineSession === timeline, timeline.revision == originalTimelineRevision,
              fileType != Self.projectType, timeline.project.preferences == nil else { return nil }
        let revision = editor.waveformRevision
        let command: EditorCommand = format == .mono ? .splitTrackToMono : .splitTrackToStereo
        return { [weak self, weak editor] in
            guard let self, let editor, session === editor, editor.waveformRevision == revision,
                  canPerformTrackCommand(command) == true else { return false }
            performTrackCommand(command)
            return timelineSession?.busy == true
        }
    }

    func importIntoSound(_ urls: [URL], replacing: Bool) {
        guard let editor = session, !editor.isBusy, !savingAudio, !savingProjectPackage, !urls.isEmpty else { return }
        if replacing || (editor.clip.frameCount == 0 && urls.count == 1) {
            let url = urls[0], revision = editor.waveformRevision
            let action = replacing ? "Import and Replace" : "Import and Create"
            editor.runSelectionJob(title: action, kind: .open, retry: { [weak self, weak editor] in
                guard let self, let editor, session === editor, editor.waveformRevision == revision, !editor.isBusy else { return false }
                importIntoSound([url], replacing: replacing)
                return editor.processing
            }) { [weak self, weak editor] in
                var audio = try await Self.readImport(url)
                try Task.checkCancellation()
                // The import ran asynchronously. Confirm the editor and source revision still match
                // before using the material to open an arrangement.
                guard let self, let editor, session === editor, editor.waveformRevision == revision else { throw CancellationError() }
                if fileURL != nil {
                    audio.sourceFormat = editor.clip.sourceFormat
                    if editor.clip.channelCount != audio.channelCount { audio.sourceFormat?.channelLayout = nil }
                }
                editor.change(to: audio, playhead: 0, selected: 0..<audio.frameCount, name: action, selectAllChannels: true)
            }
        } else if let timeline = presentTimeline(empty: editor.clip.frameCount == 0) {
            // Keep Retry tied to the sound revision even if cancellation
            // returns the window to waveform editing before Activity opens.
            let revision = editor.waveformRevision
            timeline.importFiles(urls, retryFromSound: { [weak self, weak editor] in
                guard let self, let editor, session === editor, editor.waveformRevision == revision,
                      canPerformTrackCommand(.importCreate) == true else { return false }
                importIntoSound(urls, replacing: false)
                return timelineSession?.busy == true
            })
        }
    }

    @concurrent private static func readImport(_ url: URL) async throws -> AudioClip {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let audio = try AudioFiles.read(url)
        guard audio.frameCount > 0 else { throw TimelineFailure.invalid("The selected recording contains no audio.") }
        return audio
    }
}
