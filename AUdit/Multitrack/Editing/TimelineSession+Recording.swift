import AppKit
import AVFAudio
import CoreAudioKit
import SwiftUI

extension TimelineSession {
    /// Capture may still be opening the device, switching from monitoring, or committing a stopped take.
    func finishCaptureForClose() -> Task<Bool, Never>? {
        recordAfterCheck = false
        // Close must settle whichever capture phase is active. Cancel startup, finish a recording,
        // or end input checking before reviewing the document.
        if captureStarting { captureTransition?.cancel() }
        else if recording { finishRecording() }
        else if checkingInputs { endInputCheck() }
        guard let transition = captureTransition else { return nil }
        return Task {
            guard await transition.value else { return false }
            return await finishCaptureForClose()?.value ?? true
        }
    }

    /// Publish the same poll in one pass. A specific recording warning
    /// takes precedence over the generic level or clipping announcement.
    func applyInputReadings(_ readings: RecordingReadings?, warnings: [String]) {
        liveWarnings = warnings
        speech.inputWarnings(warnings)
        if let readings {
            playbackPeakHold.input.update(readings)
            playbackPeakHold.input.announce(to: speech)
        }
        trackLevels = playbackPeakHold.input.current.values
    }

    func refreshInputs() async {
        do {
            let choices = try await Task.detached { try CaptureHardware.sources() }.value
            availableInputs = EquipmentRole.inputChoices(defaults) + choices
        }
        catch { errorMessage = error.localizedDescription }
    }

    /// Resolve the requested folder before opening the hardware. A temporary
    /// substitute is carried by this capture only, never by the project domain.
    private static func recordingFolder(_ bookmark: Data?) async throws -> Data? {
        guard let bookmark else { return nil }
        do {
            _ = try await WorkingFolders.displayPath(for: bookmark)
            return bookmark
        } catch {
            try Task.checkCancellation()
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.message = "The recording folder is unavailable. Choose a folder for this take or cancel and change the folder in Project Settings."
            panel.prompt = "Use Once"
            guard panel.runModal() == .OK, let url = panel.url else { throw CancellationError() }
            let replacement = try await WorkingFolders.selectedFolderBookmark(url)
            _ = try await WorkingFolders.displayPath(for: replacement)
            return replacement
        }
    }

    func startRecording(checking: Bool = false, intoLanes: Bool = false) {
        if checkingInputs {
            endInputCheck(andRecord: !checking)
            return
        }
        guard editingAvailable else { return }
        let armed = project.tracks.filter(\.armed)
        guard !armed.isEmpty, armed.allSatisfy({ !$0.locked && $0.input != nil }) else {
            errorMessage = "Choose an input and arm at least one unlocked track. Each armed track needs a recording input."
            return
        }
        // Arm tracks for capture independently of the monitor mix. A muted or unsoloed armed track
        // can write a take without feeding the listening output.
        let monitored = Set(project.monitoredTracks.map(\.id))
        let inputs = Self.recordingInputs(armed, monitoring: monitored)
        halt()
        anchor = position
        recordOrigin = anchor
        recordingToLanes = intoLanes && !checking
        alignmentMeasured = false
        busy = true
        captureStarting = true
        recordingSeconds = 0
        playbackPeakHold.input = RecordingMeters()
        recordingSource = armed.map(\.name).joined(separator: ", ")
        status = checking ? "Preparing input check" : "Preparing recording"
        let projectDomain = preferences?.domain
        let requestedFolder = defaults.data(forKey: "takesFolder")
        let lead = RecordingLeadIn(defaults: defaults)
        let prepareLead = self.prepareLead
        let projectRate = rate
        let start = anchor
        liveCaption = nil
        liveWarnings = []
        cueSchedule = nil
        let warnings = RecordingWarningOptions(defaults: defaults, use: .tracks)
        let captionSettings = SpeechAnalysisPreferences(defaults: defaults)
        let captionLocale = !checking && defaults.bool(forKey: SpeechAnalysisPreferences.Key.live) ? captionSettings.locale : nil
        let captionConfidence = captionSettings.minimumConfidence
        let captionTrack = armed.first { selectedTracks.contains($0.id) }?.id
        let capture = recorder
        let snapshot = project
        let availability = pluginCheck
        captureTransition = Task { [weak self] in
            defer {
                self?.captureTransition = nil
                self?.captureStarting = false
                self?.busy = false
                if self?.recording == false, self?.checkingInputs == false { self?.status = "Stopped" }
            }
            do {
                let destination = checking ? nil : try await Self.recordingFolder(requestedFolder)
                let missing = try await availability?.value ?? []
                try Task.checkCancellation()
                for track in armed where monitored.contains(track.id) {
                    let affected = track.inserts.filter { !$0.bypassed && missing.contains($0.descriptor) }.map { $0.descriptor.name }
                    guard affected.isEmpty else {
                        throw TimelineFailure.invalid("Restore or bypass the unavailable effects on “\(track.name)” before monitoring, or turn off input monitoring.\n" + affected.joined(separator: "\n"))
                    }
                }
                var master = MonitorMix(sampleRate: projectRate, gainDB: snapshot.masterGainDB, inserts: snapshot.masterInserts, start: start)
                if inputs.contains(where: \.monitors) || (!checking && start < snapshot.duration) {
                    let unavailable = master.inserts.filter { !$0.bypassed && missing.contains($0.descriptor) }
                    if let first = unavailable.first {
                        throw TimelineFailure.invalid("Restore or bypass the unavailable master effect “\(first.descriptor.name)” before monitoring.")
                    }
                }
                if !checking, start < snapshot.duration {
                    var backing = snapshot.playbackSnapshot(omitting: missing)
                    // Supply the project backing before its master stage. The monitoring graph then
                    // applies the project's master settings once to backing and live inputs
                    // together.
                    backing.masterGainDB = 0
                    backing.masterInserts = []
                    master.backingSource = try await MonitorAudioSource.prepare(backing)
                    try Task.checkCancellation()
                }
                var cue: AudioClip?
                if !checking {
                    let prefix = lead.range(before: min(start, snapshot.duration), rate: projectRate)
                    var before: AudioClip?
                    if !prefix.isEmpty {
                        let mix = snapshot.playbackSnapshot(omitting: missing)
                        let cueSource: MonitorAudioSource
                        // The lead-in hears the existing project mix. Reuse the unmastered backing
                        // only when the master would leave it unchanged.
                        if let backing = master.backingSource, mix.masterGainDB == 0, mix.masterInserts.allSatisfy(\.bypassed) {
                            cueSource = backing
                        } else { cueSource = try await MonitorAudioSource.prepare(mix) }
                        before = try await cueSource.excerpt(prefix)
                    }
                    cue = try await prepareLead(lead, before)
                }
                try Task.checkCancellation()
                try await capture.start(inputs, projectRate: projectRate, at: start, checking: checking, mix: master, cue: cue,
                                        captionLocale: captionLocale, soundConfidence: captionConfidence, captionTrack: captionTrack,
                                        warningOptions: warnings, projectDomain: projectDomain, takeFolder: destination, leadIn: lead) { [weak self] schedule in
                    if self?.captureStarting == true { self?.cueSchedule = schedule }
                }
                let source = await capture.sourceSummary()
                guard let self, !Task.isCancelled else { await capture.discardActiveResources(); return true }
                self.recordingSource = source
                self.recording = !checking
                self.checkingInputs = checking
                self.monitorStatus = nil
                self.speech.beginRecording()
                self.status = checking ? "Checking inputs" : "Recording"
                self.recordTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        let progress = await capture.progress()
                        guard let self else { await capture.discardActiveResources(); return }
                        guard !Task.isCancelled, self.recording || self.checkingInputs else { return }
                        let readings = await capture.meterReadings()
                        let caption = await capture.liveCaptionText()
                        let warnings = await capture.liveInputWarnings()
                        guard !Task.isCancelled, self.recording || self.checkingInputs else { return }
                        self.liveCaption = caption
                        self.applyInputReadings(readings, warnings: warnings)
                        self.inputPeak = progress.peak
                        self.recordingSeconds = progress.seconds
                        let health = await capture.monitorHealth()
                        guard !Task.isCancelled else { return }
                        if health.outputStopped { self.monitorStatus = "Monitoring output stopped" }
                        else if health.failed { self.monitorStatus = "VST3 monitor disconnected" }
                        else if health.missing > 0 { self.monitorStatus = "Monitor dropout · \(health.missing.formatted()) frames" }
                        else {
                            var readings = [String]()
                            if let ms = health.pluginMS {
                                readings.append("Plug-in delay \(ms.formatted(.number.precision(.fractionLength(1)))) ms")
                            }
                            if health.roundTripMS > 0 {
                                readings.append("Worker round trip \(health.roundTripMS.formatted(.number.precision(.fractionLength(1)))) ms")
                            }
                            self.monitorStatus = readings.isEmpty ? nil : readings.joined(separator: " · ")
                        }
                        if !checking {
                            if !self.alignmentMeasured, let origin = await capture.recordingOrigin() {
                                guard !Task.isCancelled else { return }
                                // Switch the displayed recording position to the measured backing
                                // position once input timestamps can be aligned. The initial anchor
                                // covers the interval before that measurement exists.
                                self.recordOrigin = origin
                                self.alignmentMeasured = true
                            }
                            guard !Task.isCancelled else { return }
                            self.position = max(0, self.recordOrigin + Int(progress.seconds * projectRate))
                        }
                        if progress.failed {
                            let message = self.playbackPeakHold.input.current.interruption ?? "The recording input stopped delivering audio."
                            if checking {
                                self.errorMessage = message
                                self.endInputCheck()
                            } else { self.finishRecording(warning: message) }
                            return
                        }
                    }
                }
                return true
            } catch is CancellationError { return true }
            catch { self?.errorMessage = error.localizedDescription; return false }
        }
    }

    func finishRecording(warning: String? = nil) {
        guard recording else { return }
        if let warning { speech.recordingFault(warning) }
        closeLiveEditors()
        recordTask?.cancel()
        recording = false
        finishingRecording = true
        halt()
        busy = true
        inputPeak = 0
        trackLevels = [:]
        let measuredOrigin = recordOrigin
        captureTransition = Task { [weak self] in
            guard let self else { return false }
            defer {
                captureTransition = nil
                finishingRecording = false
                busy = false
                status = "Stopped"
            }
            do {
                let result = try await finishCapture(recorder)
                try Task.checkCancellation()
                // Retain the raw take location before trying document placement so a failed edit
                // leaves a path to the recorded samples.
                recoveryFolders.insert(result.recoveryFolder)
                do { try placeRecording(result, at: result.origin ?? measuredOrigin) }
                catch {
                    throw TimelineFailure.invalid(error.localizedDescription + " The original audio is in " + result.recoveryFolder.path(percentEncoded: false) + ".")
                }
                if let message = result.warning ?? warning { errorMessage = message; return false }
                return true
            } catch is CancellationError { return false }
            catch { errorMessage = error.localizedDescription; return false }
        }
    }

    private func placeRecording(_ result: CaptureResult, at origin: Int) throws {
        guard origin > Int.min else { throw AudioEditError.invalidRange }
        var firstStart: Int?
        var warningBounds: [UUID: Range<Int>] = [:]
        var next = project
        next.masterInserts = result.masterInserts
        let pass = UUID(), originalPass = UUID()
        var end = 0
        for take in result.takes {
            let (adjusted, overflow) = origin.subtractingReportingOverflow(take.advanceFrames)
            guard !overflow, adjusted > Int.min else { throw AudioEditError.invalidRange }
            // A compensated input can begin before frame zero. Trim that prefix from the region's
            // source range and retain the original take as its asset.
            let start = max(0, adjusted), trim = max(0, -adjusted)
            guard let index = next.tracks.firstIndex(where: { $0.id == take.track }) else {
                throw TimelineFailure.invalid("A recorded track is missing from the project.")
            }
            guard trim < take.audio.frameCount else { continue }
            firstStart = min(firstStart ?? start, start)
            let source = trim..<take.audio.frameCount
            guard start <= Int.max - source.count else { throw AudioEditError.invalidRange }
            let id = UUID()
            next.assets[id] = take.audio
            let region = freshClip(TimelineRegion(asset: id, name: "\(next.tracks[index].name) take", start: start, source: source))
            next.tracks[index].inserts = take.inserts
            if recordingToLanes {
                try next.addTake(region, on: take.track, pass: pass, originalPass: originalPass)
            } else {
                next.tracks[index].regions.append(region)
            }
            warningBounds[take.track] = region.start..<region.end
            end = max(end, region.end)
        }
        guard let start = firstStart, end > start else { throw TimelineFailure.invalid("The take ended before the start of the timeline.") }
        guard commitCapture(next, action: recordingToLanes ? "Record New Take" : "Record Tracks", selecting: start..<end) else {
            throw TimelineFailure.invalid("The take could not be added to the project.")
        }
        // Repeat from the requested punch position, not a latency-adjusted
        // region boundary. Otherwise each successive pass drifts.
        if recordingToLanes { position = min(duration, max(0, anchor)) }
        recentRecordingWarnings = result.history.flatMap { history in
            RecordingWarningReview(history: history) { entry in
                // Locate a warning with the timing correction for the input it describes. The
                // rendered region bounds determine whether the resulting jump is available.
                let track = entry.track ?? history.track ?? result.takes.first?.track
                guard let track, let bounds = warningBounds[track], let take = result.takes.first(where: { $0.track == track }) else { return nil }
                return RecordingWarningReview.position(for: entry, origin: origin, advance: take.advanceFrames, in: bounds,
                                                       sourceRate: history.sampleRate, destinationRate: rate)
            }.map { ($0, revision) }
        }
        if let history = result.history, let input = result.takes.first(where: { $0.track == history.track }) {
            let rows = history.landmarks(at: origin, advance: input.advanceFrames, in: 0..<end, rate: rate, sourceTrack: input.track)
            AnalysisWindows.importRecording(rows, timeline: self)
        }
    }

    func commitCapture(_ project: TimelineProject, action: String, selecting range: Range<Int>? = nil) -> Bool {
        func installCapture() -> Bool {
            guard commit(project, action: action) else { return false }
            if let range {
                selection = range
                position = range.lowerBound
            }
            return true
        }
        guard let undoManager else { return installCapture() }
        if undoManager.groupingLevel > 0 {
            guard installCapture() else { return false }
            onCaptureInOpenUndoGroup?()
            return true
        }
        // An asynchronous take is one undoable edit. Close its group before asking NSDocument to review it.
        let byEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        defer {
            undoManager.endUndoGrouping()
            undoManager.groupsByEvent = byEvent
        }
        return installCapture()
    }

    func endInputCheck(andRecord: Bool = false) {
        guard checkingInputs else { return }
        closeLiveEditors()
        recordTask?.cancel()
        checkingInputs = false
        recordAfterCheck = andRecord
        busy = true
        inputPeak = 0
        trackLevels = [:]
        let capture = recorder
        captureTransition = Task { [weak self] in
            let chains = await capture.stopChecking()
            guard let self else { return false }
            self.captureTransition = nil
            self.busy = false
            guard !Task.isCancelled else { return false }
            var next = self.project
            var changed = next.masterInserts != chains.master
            next.masterInserts = chains.master
            for index in next.tracks.indices {
                if let chain = chains.tracks[next.tracks[index].id], next.tracks[index].inserts != chain {
                    next.tracks[index].inserts = chain
                    changed = true
                }
            }
            self.status = "Stopped"
            if changed, !self.commitCapture(next, action: "Monitor Effects") { return false }
            if let warning = chains.warning { self.errorMessage = warning; return false }
            if self.recordAfterCheck { self.recordAfterCheck = false; self.startRecording() }
            return true
        }
    }

    func openLiveEditor(_ insert: PluginInsert, generic: Bool) async {
        if await recorder.openVSTEditor(for: insert.id, vendor: !generic, window: HostedEditorWindow(analysisDocument)) { return }
        guard let unit = await recorder.liveUnit(for: insert.id) else { return }
        let custom = !generic ? await unit.auAudioUnit.requestViewController() : nil
        // Monitoring may have restarted while a vendor constructed its UI.
        // Never attach a view to an old instance of the same insert.
        guard checkingInputs || recording, await recorder.liveUnit(for: insert.id) === unit else { return }
        let window = PluginWindows.audioUnitWindow(unit.auAudioUnit, custom: custom,
                                                  title: insert.descriptor.name, owner: analysisDocument)
        liveEditors[insert.id]?.close()
        let manager = NSWindowController(window: window)
        liveEditors[insert.id] = manager
        manager.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func closeLiveEditors() {
        for manager in liveEditors.values { manager.close() }
        liveEditors.removeAll()
    }

    func showRecordedTakes() {
        do { NSWorkspace.shared.open(try WorkingFolders.takes(in: defaults)) }
        catch { errorMessage = error.localizedDescription }
    }

    func exportMix(to url: URL, codec: AudioEncoding) {
        guard editingAvailable, duration > 0 else { return }
        checkPlugins(force: true)
        let availability = pluginCheck
        let snapshot = project
        runTimelineJob("Export Mix", kind: .export, destination: url) { row in
            row.update("Checking plug-ins")
            let missing = try await availability?.value ?? []
            try Task.checkCancellation()
            try snapshot.requireExportPlugins(missing)
            row.update("Rendering mix")
            let mix = try await TimelineMixer.render(snapshot)
            try Task.checkCancellation()
            row.update("Writing mix")
            try await AudioExport.write(mix, url: url, codec: codec)
            return [url]
        }
    }
}

extension TimelineSession {
    /// Setting up a track and starting a take are distinct operations.
    /// Check Armed Inputs and Record Take must never open a setup sheet or
    /// start with incomplete routes just because Record is now available.
    var canSetUpRecording: Bool { editingAvailable && !project.tracks.isEmpty }

    enum ArmedInputs {
        case unconfigured, unavailable, ready, partial

        var canRecord: Bool { self == .ready || self == .partial }
    }

    /// Use the last inventory only to decide whether to open setup. A take
    /// always validates its own fresh inventory before opening any device.
    /// Never substitute another microphone for a missing input or role.
    func armedInputs(in tracks: [TimelineTrack], available: [InputChoice]) -> ArmedInputs {
        let armed = tracks.filter(\.armed)
        guard !armed.isEmpty, armed.allSatisfy({ !$0.locked && $0.input != nil }) else { return .unconfigured }
        guard !available.isEmpty else { return .ready }
        let connected = armed.count { track in
            guard let input = track.input, let route = try? EquipmentRole.resolved(input, defaults: defaults) else { return false }
            return available.contains { route.isAvailable(in: $0) }
        }
        if connected == armed.count { return .ready }
        return connected > 0 && preferences != nil && defaults.bool(forKey: "recordAvailableInputs") ? .partial : .unavailable
    }

    /// Keep monitoring, panning and plug-in routing identical between
    /// checking a draft in setup and recording its committed tracks.
    static func recordingInputs(_ armed: [TimelineTrack], monitoring: Set<UUID>) -> [ArmedInput] {
        armed.compactMap { track in
            guard let input = track.input else { return nil }
            return ArmedInput(track: track.id, route: input, name: track.name, monitors: monitoring.contains(track.id),
                              gainDB: track.gainDB, pan: track.pan, stereoPanning: track.usesStereoPan,
                              depth: track.depth, format: track.format, inserts: track.inserts)
        }
    }

    var canCheckArmedInputs: Bool {
        canSetUpRecording && armedInputs(in: project.tracks, available: availableInputs).canRecord
    }

    var recordButtonTitle: String {
        if recording { return "Finish Recording" }
        if checkingInputs || canCheckArmedInputs { return "Record Armed Tracks" }
        return "Record…"
    }

    var recordButtonHelp: String {
        if recording { return "Stop recording and keep this take." }
        if checkingInputs { return "Finish the input check and record the armed tracks." }
        if captureStarting || finishingRecording { return status }
        if project.tracks.isEmpty { return "Add a track to set up recording." }
        if !editingAvailable { return "Finish the current operation before recording." }
        switch armedInputs(in: project.tracks, available: availableInputs) {
        case .unconfigured: return "Choose inputs, arm tracks and check recording levels."
        case .unavailable: return "Reconnect an armed input or change it in recording setup."
        case .partial: return "Record the connected inputs and skip unavailable armed tracks."
        case .ready: break
        }
        return project.tracks.filter(\.armed).count == 1
            ? "Start recording on the armed track." : "Start recording on the armed tracks."
    }
}
