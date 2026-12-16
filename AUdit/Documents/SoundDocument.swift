import AppKit
import AudioToolbox
import SwiftUI
import Synchronization

final class SoundDocument: ConcurrentDocument {
    private nonisolated let previewSave = ProjectPreviewSave()
    let analysisPresentationState = DocumentAnalysisPresentation()
    private(set) lazy var undoHistory = DocumentUndoHistory()
    // AppKit may read a document off the main actor. Resolve the preference
    // at open and close, including changes made while a window was open.
    private nonisolated let sessionLocation: @Sendable () -> URL?

    nonisolated override init() {
        sessionLocation = { UserDefaults.standard.bool(forKey: WaveformSession.preference) ? WaveformSession.folder : nil }
        super.init()
    }

    nonisolated init(sessionLocation: @escaping @Sendable () -> URL?) {
        self.sessionLocation = sessionLocation
        super.init()
    }

    // AppKit can read or write on a worker. Pass the clip through a mutex-protected snapshot so
    // that code never reaches into the editor session.
    private nonisolated let snapshot = Mutex<AudioClip>(DocumentDefaults.emptySound())
    private nonisolated let remembered = Mutex<WaveformSession?>(nil)
    nonisolated let unavailableRack = Mutex<WaveformSession.MissingRack?>(nil)
    private var savingSession = false
    private nonisolated let recovery = WaveformRecovery()
    private nonisolated let needsNewerWaveformRecovery = Mutex(false)
    private nonisolated let activeRecovery = Mutex<(@Sendable (URL) throws -> Void)?>(nil)
    lazy var writeWaveformRecovery: @Sendable (WaveformRecovery.Snapshot, URL) throws -> Void = recovery.write
    private nonisolated let reopenedWaveform = Mutex<(type: String, location: WaveformRecovery.Location?, url: URL)?>(nil)
    private nonisolated let approvedCueSheetTargets = Mutex<[UUID: URL]>([:])
    static nonisolated let projectType = "com.tbmw.audit.project"
    nonisolated let projectSnapshot = Mutex<TimelineProject?>(nil)
    private nonisolated let encodedSources = Mutex<(opened: SavedAudioRevision?, saved: SavedAudioRevision?)>((nil, nil))
    private struct AudioWrite: Sendable {
        let clip: AudioClip
        let settings: EncoderSettings
        let copy: EncodedDocumentCopy?
        let capture: (@Sendable (URL) -> Void)?
        let destination: SaveDestination
    }
    private nonisolated let activeAudioWrite = Mutex<AudioWrite?>(nil)
    private nonisolated let documentEncoder = Mutex<EncoderSettings?>(nil)
    var encoderDefaults = UserDefaults.standard
    var confirmAudioReplacement = AudioSaveReview.confirm
    // The local rack is a separate write after the audio file is safe.
    // Its failure must be recoverable independently of the encoder.
    var writeRack: @Sendable (RackSnapshot, URL) async throws -> Void = { rack, url in
        try await WaveformSession.saveRack(rack, for: url)
    }
    var makeWaveformEditor = { @MainActor (clip: AudioClip, name: String) in EditorSession(clip: clip, displayName: name) }
    // The promoted editor inherits the same application domain, including
    // when an isolated document owner supplies its own preferences.
    var makeProjectPreferences = { @MainActor in ProjectPreferences() }
    nonisolated let pendingCapture = PendingCaptureEdit()
    private nonisolated let unsavedArrangement = Mutex(false)
    var dormantTimeline: TimelineSession?
    var waveform: EditorSession? { didSet { waveform?.analysisDocument = self } }
    var timelineSession: TimelineSession? {
        didSet {
            oldValue?.revisionDidChange = nil
            oldValue?.recoverySchedule.cancel()
            timelineSession?.analysisDocument = self
            timelineSession?.revisionDidChange = { [weak self] in self?.publishArrangementChanges() }
            publishArrangementChanges()
            updateRackSubtitle()
        }
    }
    var originalTimelineRevision: UUID? { didSet { publishArrangementChanges() } }
    var warningDefaults = UserDefaults.standard
    var mixSaveChoice: (@MainActor (URL) -> (LayeredSaveWarning.Choice, LayeredSaveWarning.Suppression))?
    private var reviewingAudioClose = false { didSet { publishArrangementChanges() } }
    var projectDestination: @MainActor (String) -> URL? = TimelineFileCommands.chooseProjectURL
    var layeredCloseChoice: @MainActor () -> LayeredSaveWarning.CloseChoice = LayeredSaveWarning.reviewClose
    private var closeReply: ((Bool) -> Void)?
    private(set) var savingAudio = false {
        didSet { undoHistory.documentIsSaving = savingAudio || savingProjectPackage }
    }
    private(set) var savingProjectPackage = false {
        didSet { undoHistory.documentIsSaving = savingAudio || savingProjectPackage }
    }
    private var savingProjectCopy = false
    private var savedAudioLayout: (url: URL, channels: Int)?

    var session: EditorSession? { timelineSession == nil ? waveform : nil }
    var needsProjectDestination: Bool {
        guard let timelineSession, fileType != Self.projectType else { return false }
        return timelineSession.revision != originalTimelineRevision || timelineSession.project.preferences != nil
    }
    private func publishArrangementChanges() {
        // The close review temporarily suppresses the dirty flag, but doesn't
        // change where Save will write. Keep the guidance visible until the
        // arrangement is undone or the document actually becomes a project.
        let needsDestination = needsProjectDestination
        timelineSession?.showsMixSaveNotice = needsDestination
        let edited = !reviewingAudioClose && needsDestination
        unsavedArrangement.withLock { $0 = edited }
    }

    override nonisolated var isDocumentEdited: Bool {
        super.isDocumentEdited || pendingCapture.active || (fileType != Self.projectType && unsavedArrangement.withLock { $0 })
    }

    override nonisolated var hasUnautosavedChanges: Bool {
        super.hasUnautosavedChanges || (needsNewerWaveformRecovery.withLock { $0 } && projectSnapshot.withLock { $0 == nil })
    }

    override nonisolated var autosavingFileType: String? {
        projectSnapshot.withLock { $0 != nil } ? Self.projectType : WaveformRecovery.type
    }

    override nonisolated func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        let types = super.writableTypes(for: saveOperation).filter { $0 != WaveformRecovery.type }
        if saveOperation == .autosaveElsewhereOperation, !projectSnapshot.withLock({ $0 != nil }) {
            return types + [WaveformRecovery.type]
        }
        return projectSnapshot.withLock { $0 != nil } ? types + [Self.projectType] : types
    }

    // A recovery package is always a separate working copy, including for untitled sounds.
    override class var autosavesDrafts: Bool { false }

    override class var autosavesInPlace: Bool { false }

    override func scheduleProjectRecovery() -> Bool {
        guard let timeline = timelineSession, timeline.preferences != nil else { return false }
        timeline.recoverySchedule.schedule(self, defaults: timeline.defaults)
        return true
    }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        remembered.withLock { $0 = nil }
        unavailableRack.withLock { $0 = nil }
        let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if typeName == WaveformRecovery.type || (directory && FileManager.default.fileExists(atPath: url.appending(path: WaveformRecovery.manifestName).path)) {
            // Identify recovery packages before regular projects. Both are directories, but only
            // recovery packages restore a single waveform and its editor location.
            let (restored, encoded) = try recovery.read(from: url)
            projectSnapshot.withLock { $0 = nil }
            snapshot.withLock { $0 = restored.audio }
            documentEncoder.withLock { $0 = restored.encoder }
            encodedSources.withLock { $0 = (encoded, nil) }
            reopenedWaveform.withLock { $0 = (restored.documentType, restored.location, url.standardizedFileURL) }
            return
        }
        if typeName == Self.projectType || directory {
            let project = try TimelineArchive.read(from: url)
            reopenedWaveform.withLock { $0 = nil }
            projectSnapshot.withLock { $0 = project }
            documentEncoder.withLock { $0 = nil }
            encodedSources.withLock { $0 = (nil, nil) }
            return
        }
        let original = OriginalAudioFile(url)
        var loaded = try AudioFiles.read(url)
        // A rack is optional local editing data. A stale or damaged cache
        // must never make the rendered sound unreadable.
        let rack = WaveformSession.openRack(for: url, audio: loaded)
        loaded.rack = rack.snapshot
        unavailableRack.withLock { $0 = rack.missing }
        loaded.namedRanges = WaveformRangeMetadata.read(from: url, audio: loaded)
        let codec = try? AudioFiles.inferredEncoding(url, clip: loaded)
        let options = (try? EncoderSettings.source(at: url, clip: loaded)) ?? codec.map { EncoderSettings(encoding: $0) }
        // Keep the native encoded file as a save candidate only after confirming the path still
        // names the audio just decoded.
        try original?.verifyOpenedPath()
        let revision = original.flatMap { file in options.map { SavedAudioRevision(file, clip: loaded, settings: $0) } }
        reopenedWaveform.withLock { $0 = nil }
        encodedSources.withLock { $0 = (revision, nil) }
        documentEncoder.withLock { $0 = options }
        projectSnapshot.withLock { $0 = nil }
        snapshot.withLock { $0 = loaded }
        // A damaged or stale session cannot prevent an otherwise good file
        // from opening. The concurrent document reader does the media I/O.
        if let folder = sessionLocation() {
            let local = try? WaveformSession.read(for: url, audio: loaded, folder: folder)
            remembered.withLock { $0 = local }
        }
    }

    nonisolated func restoreLayeredEncoder(saved: LayeredSoundRecovery?, original: URL?) throws {
        if let saved {
            documentEncoder.withLock { $0 = saved.encoder }
            return
        }
        guard let original, FileManager.default.fileExists(atPath: original.path),
              let project = projectSnapshot.withLock({ $0 }), let source = project.originalSound else { return }
        var format = try AudioClip.silence(frames: 0, sampleRate: project.sampleRate, channels: source.channels)
        format.sourceFormat = source.format
        let options = try? EncoderSettings.source(at: original, clip: format)
        documentEncoder.withLock { $0 = options }
    }

    override nonisolated func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                                    originalContentsURL originalURL: URL?) throws {
        if typeName == Self.projectType, saveOperation == .autosaveElsewhereOperation, fileType != Self.projectType,
           let project = projectSnapshot.withLock({ $0 }) {
            let info = LayeredSoundRecovery(documentType: fileType ?? "com.microsoft.waveform-audio", encoder: documentEncoder.withLock { $0 })
            try TimelineArchive.write(project, to: url, soundRecovery: info)
            return
        }
        if typeName == Self.projectType {
            try previewSave.write(saveOperation, to: url) {
                try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: originalURL)
            }
            return
        }
        try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: originalURL)
    }

    override nonisolated func write(to url: URL, ofType typeName: String) throws {
        if typeName == WaveformRecovery.type {
            guard let write = activeRecovery.withLock({ $0 }) else { throw CocoaError(.fileWriteUnknown) }
            // The captured clip and all of its storage are immutable. AppKit can
            // accept subsequent edits while its worker writes this revision.
            unblockUserInteraction()
            try write(url)
            return
        }
        if typeName == Self.projectType {
            guard let project = projectSnapshot.withLock({ $0 }) else { throw CocoaError(.fileWriteUnknown) }
            try TimelineArchive.write(project, to: url)
            return
        }
        let request = activeAudioWrite.withLock { $0 }
        let clip: AudioClip
        if let request { clip = request.clip }
        else {
            guard !projectSnapshot.withLock({ $0 != nil }) else { throw CocoaError(.fileWriteUnknown) }
            clip = snapshot.withLock { $0 }
        }
        let destination = request?.destination.url ?? url
        let approved = approvedCueSheetTargets.withLock { $0.values.contains(destination.standardizedFileURL) }
        let options = try request?.settings
            ?? saveSettings(for: typeName, audio: clip, url: url, defaults: .standard)
        // Attach named ranges to the staged file before publication. If metadata cannot be written,
        // the previous destination remains usable.
        let prepareToPublish: (URL) throws -> Void = { staged in
            // AppKit's safe-write URL can be a temporary sibling of the
            // actual target. Check the latter too before handing back the
            // completed file, especially after a long project mixdown.
            if destination != url { try request?.destination.requireUnchanged() }
            try WaveformRangeMetadata.write(clip, to: staged, replacing: destination)
            request?.capture?(staged)
        }
        if let original = request?.copy {
            if !approved, try original.file.discReplacementNeedsConsent(at: destination, encoding: options.encoding) {
                throw AudioFiles.CueSheetReplacementRequiresConfirmation()
            }
            try original.file.copy(to: url, encoding: options.encoding, patch: original.patch, beforePublishing: prepareToPublish)
            return
        }
        try AudioFiles.write(clip, to: url, allowingCueSheetReplacement: approved, settings: options, beforePublishing: prepareToPublish)
    }

    private nonisolated func saveSettings(for type: String, audio: AudioClip, url: URL, defaults: UserDefaults) throws -> EncoderSettings {
        let encoding = try Self.encoding(for: type, source: audio.sourceFormat) ?? AudioFiles.inferredEncoding(url, clip: audio)
        if let saved = documentEncoder.withLock({ $0 }),
           saved.encoding == encoding || (type == "com.apple.m4a-audio" && [.aac, .alac].contains(saved.encoding))
            || ((type == "org.xiph.ogg-vorbis" || type == "org.xiph.ogg-audio" || type == "org.videolan.ogg-audio")
                && saved.encoding == .opus && url.pathExtension.lowercased() == "ogg") {
            return saved
        }
        let newEncoding: AudioEncoding = type == "com.apple.m4a-audio" ? (defaults.string(forKey: "newM4AEncoding") == "alac" ? .alac : .aac) : encoding
        var options = EncoderSettings.defaults(for: newEncoding, in: defaults)
        // Tags and cues belong to the document. Exclusion choices apply only when exporting a copy.
        options.includeTags = true
        options.includePrivateTags = true
        options.includeArtwork = true
        options.includeCues = true
        return options
    }

    nonisolated static func encoding(for type: String, source: AudioClip.SourceFormat?) -> AudioEncoding? {
        switch type {
        case "com.microsoft.waveform-audio": .wave
        case "public.aiff-audio": .aiff
        case "org.xiph.flac": .flac
        case "public.mp3": .mp3
        case "com.apple.m4a-audio": source?.formatID == kAudioFormatAppleLossless ? .alac : .aac
        case "org.xiph.ogg-audio", "org.videolan.ogg-audio": source?.formatID == kAudioFormatOpus ? .opus : .vorbis
        case "org.xiph.ogg-vorbis": .vorbis
        case "org.xiph.opus": .opus
        default: nil
        }
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler completion: @escaping (Error?) -> Void) {
        let completionHandler = ActivityLedger.shared.saving(self, to: url, operation: saveOperation, completion: completion)
        let savesDocument = saveOperation == .saveOperation || saveOperation == .saveAsOperation
        let explicit = savesDocument || saveOperation == .saveToOperation
        // A copy does not change the document URL, but still needs its
        // own destination check while the writer prepares its files.
        if explicit && (savingAudio || savingProjectPackage) {
            completionHandler(TimelineFailure.invalid("A save is already in progress."))
            return
        }
        if typeName == Self.projectType {
            let target: SaveDestination
            do { target = try TimelineArchive.checkPackageDestination(url, originalSound: fileType == Self.projectType ? nil : fileURL) }
            catch { completionHandler(error); return }
            let point = savesDocument ? undoHistory.savePoint : nil
            if explicit {
                previewSave.begin(at: target)
                savingProjectPackage = true
            }
            let save: (Bool) -> Void = { ready in
                guard ready else {
                    self.savingProjectPackage = false
                    completionHandler(CocoaError(.userCancelled))
                    return
                }
                super.save(to: url, ofType: typeName, for: saveOperation) { [self] error in
                    if explicit {
                        previewSave.finish()
                        savingProjectPackage = false
                        if savesDocument, error == nil {
                            // AppKit has adopted the package URL and type. No edit
                            // revision changes during Save As to trigger this for us.
                            publishArrangementChanges()
                            undoHistory.markSaved(point)
                        }
                    }
                    completionHandler(error)
                }
            }
            if savesDocument, (timelineSession?.defaults ?? encoderDefaults).bool(forKey: ProjectListeningPreview.preferenceKey),
               let contents = projectSnapshot.withLock({ $0 }), contents.duration > 0 {
                previewSave.prepare(contents, in: timelineSession, completion: save)
            } else { save(true) }
            return
        }
        guard !savingAudio else {
            completionHandler(TimelineFailure.invalid("An audio save is already in progress."))
            return
        }
        if typeName == WaveformRecovery.type {
            guard saveOperation == .autosaveElsewhereOperation, timelineSession == nil,
                  fileURL?.standardizedFileURL != url.standardizedFileURL else {
                completionHandler(CocoaError(.fileWriteUnsupportedScheme))
                return
            }
            let audio = snapshot.withLock { $0 }
            let type = fileType ?? "com.microsoft.waveform-audio"
            let encoder = documentEncoder.withLock { $0 }
            let contents = WaveformRecovery.Snapshot(audio: audio, documentType: type, encoder: encoder,
                location: waveform.map { .init(position: $0.position, selection: $0.selection, channels: $0.playbackChannelScope) },
                encoded: encoder.flatMap { encodedCopy(for: audio, settings: $0) })
            let writer = writeWaveformRecovery
            // Clear the pending flag for the captured revision. The completion handler can schedule
            // a newer autosave when edits arrive during the write.
            let previouslyPending = needsNewerWaveformRecovery.withLock { pending in
                let previous = pending
                pending = false
                return previous
            }
            activeRecovery.withLock { $0 = { try writer(contents, $0) } }
            savingAudio = true
            super.save(to: url, ofType: typeName, for: saveOperation) { [self] error in
                activeRecovery.withLock { $0 = nil }
                savingAudio = false
                if error != nil, previouslyPending { needsNewerWaveformRecovery.withLock { $0 = true } }
                if needsNewerWaveformRecovery.withLock({ $0 }) { scheduleAutosaving() }
                completionHandler(error)
            }
            return
        }
        // Snapshot the selected name before any warning or asynchronous
        // mix preparation. A later writer must not inherit this approval.
        // A layered sound can still be saved as a project if the selected
        // mix path is unavailable. Report that error only for a mix.
        let selected = Result { try SaveDestination(url) }
        if let timeline = timelineSession {
            guard timeline.editingAvailable else {
                completionHandler(TimelineFailure.invalid("Finish the current operation before saving the mix."))
                return
            }
            // The effective policy decides whether to ask. The editor can
            // choose a different scope for the answer, even on the first save.
            let warningStore: UserDefaults
            if let scope = timelineSession?.preferences, scope.overrides(key: WarningPreference.layeredAudioSave.rawValue) {
                warningStore = scope.defaults
            } else {
                warningStore = warningDefaults
            }
            let project = timeline.project, original = snapshot.withLock { $0 }
            let useWaveform = fileType != Self.projectType && timeline.revision == originalTimelineRevision
            var suppressAfterSaving: UserDefaults?
            if explicit, !reviewingAudioClose, (needsProjectDestination || fileType == Self.projectType), WarningPreference.layeredAudioSave.enabled(in: warningStore) {
                let defaults = encoderDefaults === UserDefaults.standard ? timeline.defaults : encoderDefaults
                let options: EncoderSettings
                do { options = try saveSettings(for: typeName, audio: original, url: url, defaults: defaults) }
                catch { completionHandler(error); return }
                let review = AudioSaveReview(audio: original, options: options, project: useWaveform ? nil : project)
                let (choice, suppress) = mixSaveChoice?(url) ?? LayeredSaveWarning.present(for: url, summary: review.summary)
                switch choice {
                case .mix:
                    switch suppress {
                    case .ask: break
                    case .project: suppressAfterSaving = timeline.preferences?.defaults
                    case .application: suppressAfterSaving = warningDefaults
                    }
                case .project:
                    chooseProjectDestination(skipMixWarning: suppress == .project) { [warningDefaults] error in
                        if error == nil && suppress == .application {
                            WarningPreference.layeredAudioSave.setEnabled(false, in: warningDefaults)
                        }
                        completionHandler(error)
                    }
                    return
                case .cancel:
                    completionHandler(CocoaError(.userCancelled))
                    return
                }
            }
            let target: SaveDestination
            do { target = try selected.get() }
            catch { completionHandler(error); return }
            timeline.busy = true
            savingAudio = true
            WorkingFolders.task(in: timeline.defaults) { [self] in
                do {
                    let mix = useWaveform ? original : try await LayeredSound.mix(project, source: original)
                    saveAudio(mix, to: target, typeName: typeName, operation: saveOperation) { [self] error in
                        timeline.busy = false
                        savingAudio = false
                        if error == nil && explicit {
                            savedAudioLayout = (url.standardizedFileURL, mix.channelCount)
                            if let suppressAfterSaving { WarningPreference.layeredAudioSave.setEnabled(false, in: suppressAfterSaving) }
                        }
                        completionHandler(error)
                    }
                } catch { timeline.busy = false; savingAudio = false; completionHandler(error) }
            }
        } else {
            let target: SaveDestination
            do { target = try selected.get() }
            catch { completionHandler(error); return }
            let audio = snapshot.withLock { $0 }
            let point = savesDocument ? undoHistory.savePoint : nil
            savingAudio = true
            saveAudio(audio, to: target, typeName: typeName, operation: saveOperation) { [self] error in
                savingAudio = false
                if savesDocument, error == nil { undoHistory.markSaved(point) }
                completionHandler(error)
            }
        }
    }

    private func encodedCopy(for audio: AudioClip, settings options: EncoderSettings) -> EncodedDocumentCopy? {
        encodedSources.withLock { sources -> EncodedDocumentCopy? in
            let opened = sources.opened?.copy(for: audio, settings: options)
            let saved = sources.saved?.copy(for: audio, settings: options)
            if let opened, opened.patch == nil { return opened }
            return saved ?? opened
        }
    }

    private func saveAudio(_ audio: AudioClip, to target: SaveDestination, typeName: String, operation: NSDocument.SaveOperationType,
                           completion handler: @escaping (Error?) -> Void) {
        let url = target.url
        let options: EncoderSettings
        let settings = encoderDefaults === UserDefaults.standard ? timelineSession?.defaults ?? encoderDefaults : encoderDefaults
        do { options = try saveSettings(for: typeName, audio: audio, url: url, defaults: settings) }
        catch { handler(error); return }
        let copy = encodedCopy(for: audio, settings: options)
        let promotesRevision = operation == .saveOperation || operation == .saveAsOperation
        let written = Mutex<OriginalAudioFile?>(nil)
        let capture: (@Sendable (URL) -> Void)?
        if promotesRevision {
            capture = { staged in
                let file = OriginalAudioFile(staged)
                written.withLock { $0 = file }
            }
        } else { capture = nil }
        activeAudioWrite.withLock { $0 = AudioWrite(clip: audio, settings: options, copy: copy, capture: capture, destination: target) }
        let completion: (Error?) -> Void = { [self] error in
            activeAudioWrite.withLock { $0 = nil }
            if error == nil && promotesRevision {
                // Save As can also change a package back into an audio file.
                publishArrangementChanges()
                needsNewerWaveformRecovery.withLock { $0 = false }
                documentEncoder.withLock { $0 = options }
                let saved = written.withLock { $0 }.map { SavedAudioRevision($0, clip: audio, settings: options) }
                encodedSources.withLock { $0.saved = saved }
                if let rack = audio.rack {
                    Task {
                        do {
                            try await writeRack(rack, url)
                            unavailableRack.withLock { $0 = nil }
                            handler(nil)
                        }
                        catch {
                            // The encoded audio has already replaced its
                            // destination. Keep the editable rack dirty.
                            updateChangeCount(.changeDone)
                            handler(RackSaveIssue(audio: url, underlying: error))
                        }
                    }
                    return
                }
            }
            handler(error)
        }
        let explicit = operation == .saveOperation || operation == .saveAsOperation || operation == .saveToOperation
        var notice: String?
        if operation == .saveOperation, isDocumentEdited, url.standardizedFileURL == fileURL?.standardizedFileURL {
            if copy == nil { notice = AudioFiles.overwriteNotice(audio, encoding: options.encoding, includeSourceCueSheet: false) }
            if let timelineSession {
                let channels = savedAudioLayout.flatMap { $0.url == url.standardizedFileURL ? $0.channels : nil }
                    ?? timelineSession.project.originalSound?.channels ?? waveform?.clip.channelCount ?? audio.channelCount
                if channels > 2 && channels > audio.channelCount {
                    let change = "This file has " + channels.formatted() + " channels. Saving the project mix will replace it with " + audio.channelCount.formatted() + " channels."
                    notice = [change, notice].compactMap { $0 }.joined(separator: " ")
                }
            }
        }
        // A tags-only write copies the existing bitstream. A conversion
        // warning in that case would encourage needless re-encoding.
        if explicit, copy == nil {
            let review = AudioSaveReview(audio: audio, options: options)
            let changesDestination = operation != .saveOperation || fileURL == nil
            if notice != nil || (review.changesFormat && timelineSession == nil &&
                                  (changesDestination || isDocumentEdited) && audio.frameCount > 0) {
                notice = [notice, review.summary].compactMap { $0 }.joined(separator: "\n\n")
            }
        }
        // Present format and compatibility choices on explicit saves. Background saves must
        // complete without prompting for these choices.
        guard explicit, url.pathExtension.lowercased() == "flac" || notice != nil else {
            do { try target.requireUnchanged() }
            catch { completion(error); return }
            super.save(to: url, ofType: typeName, for: operation, completionHandler: completion)
            return
        }
        Task { @MainActor in
            do {
                let approved = try await confirmAudioReplacement(url, audio, options.encoding, notice, options, copy)
                try target.requireUnchanged()
                let request = UUID()
                if approved { approvedCueSheetTargets.withLock { $0[request] = url.standardizedFileURL } }
                super.save(to: url, ofType: typeName, for: operation) { [self] error in
                    if approved { approvedCueSheetTargets.withLock { _ = $0.removeValue(forKey: request) } }
                    completion(error)
                }
            } catch { completion(error) }
        }
    }

    override func makeWindowControllers() {
        let editor = makeWaveformEditor(snapshot.withLock { $0 }, displayName)
        editor.undoManager = undoManager
        editor.undoHistory = undoHistory
        editor.dictation.onCaptureInOpenUndoGroup = { [weak self] in self?.pendingCapture.began(in: self?.undoManager) }
        editor.onChange = { [weak self, history = LayeredSound.WaveformHistory()] clip in
            guard let self else { return }
            snapshot.withLock { $0 = clip }
            updateRackSubtitle()
            // AppKit can mark the document autosaved when an earlier snapshot
            // completes. Keep this later edit eligible for its own recovery write.
            if activeRecovery.withLock({ $0 != nil }) { needsNewerWaveformRecovery.withLock { $0 = true } }
            history.updateSavedProject(in: self, audio: clip)
        }
        editor.documentAllowsEdits = { [weak self, weak editor] in
            guard let self, let editor, session === editor else { return false }
            return !savingSession && (!savingAudio || activeRecovery.withLock { $0 != nil })
        }
        if let location = reopenedWaveform.withLock({ $0?.location }) {
            editor.restoreRecoveryLocation(location)
        }
        waveform = editor
        addWindowController(DocumentWindow.controller(for: EditorView(session: editor), speech: editor.speech))
        if let recovered = projectSnapshot.withLock({ $0 }) { _ = presentTimeline(loading: recovered) }
        let initiallySaved = fileURL != nil && !isDocumentEdited && reopenedWaveform.withLock { $0 == nil }
        undoHistory.connect(to: undoManager, initiallySaved: initiallySaved) { [weak self] in
            guard let self else { return nil }
            if let timelineSession {
                return .timeline(timelineSession.project, position: timelineSession.currentPosition(), selection: timelineSession.selection)
            }
            return waveform.map { .waveform($0.clip, position: $0.position, selection: $0.selection) }
        } allowsRestore: { [weak self] in
            guard let self else { return false }
            if let timelineSession { return timelineSession.editingAvailable && !timelineSession.captureStarting }
            return session?.isBusy == false
        }
        if initiallySaved, session === editor, let local = remembered.withLock({ value in
            defer { value = nil }
            return value
        }) {
            local.install(in: self, editor: editor)
        }
        updateRackSubtitle()
    }

    func chooseProjectDestination(skipMixWarning: Bool = false, completion: @escaping @MainActor (Error?) -> Void = SoundDocument.presentProjectSaveError) {
        guard !savingProjectCopy, canSaveAudioDocument, let url = projectDestination(displayName),
              let timeline = timelineSession ?? presentTimeline() else { completion(CocoaError(.userCancelled)); return }
        // Put the answer in the snapshot used for this save, including
        // when a listening preview is prepared. Never persist a cancelled
        // decision, and leave later changes to an open settings window alone.
        let previous = timeline.project.preferences
        var staged = previous
        if skipMixWarning, timeline.preferences != nil {
            do {
                var values = try previous.map {
                    try PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] ?? [:]
                } ?? [:]
                values[WarningPreference.layeredAudioSave.rawValue] = false
                staged = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
                projectSnapshot.withLock { $0?.preferences = staged }
            } catch {
                timeline.finishTrackPresentation?()
                completion(error)
                return
            }
        }
        savingProjectCopy = true
        timeline.busy = true
        save(to: url, ofType: Self.projectType, for: .saveAsOperation) { [self] error in
            if skipMixWarning, timeline.project.preferences == previous {
                if error == nil { timeline.acceptSavedPreferences(staged) }
                else { projectSnapshot.withLock { $0?.preferences = previous } }
            }
            savingProjectCopy = false
            timeline.busy = false
            if error != nil { timeline.finishTrackPresentation?() }
            completion(error)
        }
    }

    private static func presentProjectSaveError(_ error: Error?) {
        guard let error, (error as? CocoaError)?.code != .userCancelled else { return }
        NSApp.presentError(error)
    }

    func finishCaptureForClose() -> Task<Bool, Never>? {
        if let timelineSession { return timelineSession.finishCaptureForClose() }
        if let capture = WaveRecordingPanel.model(for: self)?.finishForClose() { return capture }
        guard let editor = session else { return nil }
        return editor.dictation.finishCaptureForClose(in: editor)
    }

    override func canClose(withDelegate delegate: Any, shouldClose selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard !previewSave.isPreparing else {
            declineClose(withDelegate: delegate, selector: selector, contextInfo: contextInfo)
            return
        }
        guard closeReply == nil, !savingAudio, !savingProjectCopy else {
            declineClose(withDelegate: delegate, selector: selector, contextInfo: contextInfo)
            return
        }
        let finish = finishCaptureForClose()
        guard finish != nil || needsProjectDestination || (session != nil && sessionLocation() != nil) else {
            super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
            return
        }
        closeReply = { [weak self] allowed in
            self?.replyToClose(withDelegate: delegate, selector: selector, contextInfo: contextInfo, allow: allowed)
        }
        Task { @MainActor in
            if let finish, !(await finish.value) { completeCloseReview(false); return }
            if needsProjectDestination {
                switch layeredCloseChoice() {
                case .project:
                    chooseProjectDestination { [self] error in
                        if let error {
                            Self.presentProjectSaveError(error)
                            completeCloseReview(false)
                        } else { reviewAudioForClose() }
                    }
                    return
                case .discardArrangement: break
                case .cancel: completeCloseReview(false); return
                }
            }
            reviewAudioForClose()
        }
    }

    private func reviewAudioForClose() {
        reviewingAudioClose = true
        super.canClose(withDelegate: self, shouldClose: #selector(audioCloseDidFinish(_:shouldClose:contextInfo:)), contextInfo: nil)
    }

    @objc private func audioCloseDidFinish(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        guard shouldClose, let editor = session, let url = fileURL,
              let folder = sessionLocation(),
              let local = WaveformSession(document: self, editor: editor) else {
            completeCloseReview(shouldClose)
            return
        }
        let source = encodedSources.withLock { ($0.saved ?? $0.opened)?.file }
        savingSession = true
        Task {
            var allow = true
            do { try await local.write(for: url, source: source, folder: folder) }
            catch {
                allow = closeAfterSessionFailure(error)
            }
            savingSession = false
            completeCloseReview(allow)
        }
    }

    var closeAfterSessionFailure: @MainActor (Error) -> Bool = { error in
        let alert = NSAlert()
        alert.messageText = "Couldn’t save the waveform session"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "Keep Open")
        alert.addButton(withTitle: "Close Without Session")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func completeCloseReview(_ allowed: Bool) {
        let reply = closeReply
        closeReply = nil
        reviewingAudioClose = false
        reply?(allowed)
    }

    override func close() {
        previewSave.cancel()
        UndoHistoryWindows.close(self)
        AnalysisWindows.close(self)
        pendingCapture.clear()
        dormantTimeline?.close()
        timelineSession?.close()
        waveform?.close()
        super.close()
    }

    override nonisolated var fileType: String? {
        get {
            let type = super.fileType
            if type == nil || type == WaveformRecovery.type {
                return reopenedWaveform.withLock { $0?.type } ?? type
            }
            return type
        }
        set { super.fileType = newValue }
    }

    override nonisolated var fileURL: URL? {
        get { super.fileURL }
        set {
            // Opening a recovery package directly creates an untitled waveform.
            // AppKit supplies the original document URL on a normal recovery reopen.
            if let newValue, reopenedWaveform.withLock({ $0?.url == newValue.standardizedFileURL }) { super.fileURL = nil }
            else { super.fileURL = newValue }
            Task { @MainActor [weak self] in
                guard let self else { return }
                session?.displayName = displayName
            }
        }
    }
}

@MainActor
final class DocumentWindow: NSWindow {
    private(set) lazy var focusRoute = EditorFocusRoute(window: self)

    private var documentToolbar: DocumentToolbar?
    var automaticTiling = AutomaticWindowTiling.shared
    private var hasOpened = false

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        guard place != .out, isVisible, !hasOpened, windowController?.document is NSDocument else { return }
        hasOpened = true
        automaticTiling.schedule(on: automaticTiling.affectedScreen(of: self))
    }

    override func close() {
        let screen = automaticTiling.affectedScreen(of: self)
        if ApplicationActions.lastEditorWindow === self { ApplicationActions.lastEditorWindow = nil }
        super.close()
        automaticTiling.schedule(on: screen)
    }
    func display<Content: View>(_ content: Content, speech: EditorSpeech, waveform: Bool) {
        let frame = self.frame
        self.speech = speech
        focusRoute.replaceEditor()
        contentViewController = focusRoute.controller(for: content)
        documentToolbar = DocumentToolbar(window: self, waveform: waveform)
        if ApplicationActions.lastEditorWindow === self { ApplicationActions.refreshListeningTarget() }
        setFrame(frame, display: false)
        // Replacing the view controller does not trigger becomeKey. Keep
        // editing immediately in this window without ordering it forward.
        if initialFocusSet, attachedSheet == nil { _ = focusAudioEditor() }
    }

    weak var speech: EditorSpeech?

    // AppKit can consume a Command-modified key-up before it reaches the first responder.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel].contains(event.type) {
            focusRoute.clearGuide()
        }
        if event.type == .keyUp { speech?.finishSeek(.repeatingKey(event.keyCode)) }
        super.sendEvent(event)
    }

    private var initialFocusSet = false

    override func becomeKey() {
        super.becomeKey()
        let defaults = (windowController?.document as? NSDocument)?.activeTimeline?.defaults ?? .standard
        if !initialFocusSet { WaveformWindowLayout.applyPanels(in: self, defaults: defaults) }
        applyInitialFocus(in: defaults)
        ApplicationActions.lastEditorWindow = self
    }

    func applyInitialFocus(in defaults: UserDefaults = .standard) {
        // Choose the first accessible responder after the content exists, then preserve normal
        // focus changes across window activation.
        guard !initialFocusSet, let contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        recalculateKeyViewLoop()
        let timeline = (windowController?.document as? NSDocument)?.activeTimeline
        let editor = editingResponder(in: contentView, track: timeline?.preferredTimelineLane)
        var control: NSView?
        var visited = Set<ObjectIdentifier>()
        var next = contentView.nextKeyView
        while let view = next, visited.insert(ObjectIdentifier(view)).inserted {
            next = view.nextKeyView
            guard view.isDescendant(of: contentView), view.canBecomeKeyView else { continue }
            guard !(view is WaveformInput || view is LaneResponder) else { continue }
            control = view
            break
        }

        let prefersControl = defaults.string(forKey: "initialEditorFocus") == "first"
        if timeline?.project.tracks.isEmpty == true, focusRoute.focusEmptyProject() {
            initialFocusSet = true
            return
        }
        if prefersControl, let timeline, focusRoute.focusTrackControls() {
            timeline.setTrackCommandTarget(timeline.keyboardFocusTrack)
            initialFocusSet = true
            return
        }
        guard let target = prefersControl ? (control ?? editor) : (editor ?? control),
              makeFirstResponder(target) else { return }
        initialFocusSet = true
        if prefersControl, target === control, let timeline {
            // The initial control wins over any pending lane request from
            // loading the document. Keep its track as the command target.
            timeline.setTrackCommandTarget(timeline.keyboardFocusTrack)
        }
    }

    /// A native list may have one entry in the window's key loop even
    /// though its visible cells contain several separate responders. Find
    /// the actual editing surface for both opening and returning to audio.
    private func editingResponder(in root: NSView, track: UUID?) -> NSView? {
        var views = [root]
        while let view = views.popLast() {
            if view.isHidden { continue }
            if let waveform = view as? WaveformInput, !waveform.overview { return waveform }
            if let lane = view as? LaneResponder, lane.track.id == (track ?? lane.session?.keyboardFocusTrack),
               !lane.visibleRect.isEmpty { return lane }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// Return from analysis to the native editing responder without changing any edit targets.
    func focusAudioEditor() -> Bool {
        // An attached sheet owns the active focus loop. Restore editor focus only when normal
        // document interaction is available.
        guard let root = contentView, attachedSheet == nil else { return false }
        let timeline = (windowController?.document as? NSDocument)?.activeTimeline
        timeline?.closeBrowser(restoreEditorFocus: false)
        root.layoutSubtreeIfNeeded()
        if timeline?.project.tracks.isEmpty == true { return focusRoute.focusEmptyProject() }
        let track = timeline?.keyboardFocusTrack ?? timeline?.selectedTrack?.id ?? timeline?.visibleTrackIDs.first ?? timeline?.project.tracks.first?.id
        if let editor = editingResponder(in: root, track: track) { return makeFirstResponder(editor) }
        // The requested lane may be outside the list's viewport or in a collapsed folder.
        if let timeline, let track {
            timeline.requestTrackFocus(track, preservingSelectionAnchor: true)
            return true
        }
        return false
    }

    override func resignKey() {
        speech?.cancelSeek()
        super.resignKey()
    }

    static func controller<Content: View>(for content: Content, speech: EditorSpeech, waveform: Bool = true) -> NSWindowController {
        let window = DocumentWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 580),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.speech = speech
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "AUdit Editors"
        window.contentMinSize = NSSize(width: 420, height: 320)
        window.contentViewController = window.focusRoute.controller(for: content)
        window.setContentSize(NSSize(width: 1000, height: 580))
        window.documentToolbar = DocumentToolbar(window: window, waveform: waveform)
        let layout = waveform ? "WaveformDocument" : "MultitrackDocument"
        if !window.setFrameUsingName(layout) { window.center() }
        window.setFrameAutosaveName(layout)
        return NSWindowController(window: window)
    }
}
