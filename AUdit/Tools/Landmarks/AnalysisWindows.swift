import AppKit
import SwiftUI

@MainActor final class AnalysisWindows: NSObject, NSWindowDelegate {
    private static let shared = AnalysisWindows()
    private var editors: [ObjectIdentifier: AnalysisWorkspace] = [:]
    private var windows: [ObjectIdentifier: NSWindow] = [:]

    nonisolated static let commands: Set<EditorCommand> = [.stageMarkedCut, .stageMarkedGain, .stageNamedCuts, .stageNamedGain, .chooseStagedRoomTone, .stageFindingCut, .stageFindingRoomTone, .stageFindingRepair, .repairCentre, .reviewStagedEdits, .toggleFindingsLane, .markFindingToReview, .keepFinding, .markFindingRepaired, .repairClipping, .analyseTranscript, .analyseSpeechActivity, .analyseSounds, .analyseQuality, .analysePlaybackReview, .analyseMusic, .analyseLoudness, .toggleAnalysisPane, .focusAnalysisPane, .focusAudioEditor, .openAnalysisCaptions, .findSimilarSelection, .browseAnalysis, .nextFinding, .previousFinding, .auditionFinding, .auditionNextFinding, .stopFindingAudition, .moveToFinding, .setStartAtFinding, .setFinishAtFinding, .selectFinding, .addFindingCue, .addCueAtPosition, .nextDownbeat, .nextMusicSection, .nextVocalEntry, .selectFourBars, .loopMusicalPhrase, .cueSectionBoundaries, .nextSignificantChange, .describeAnalysisSelection, .compareAnalysisChannels, .spatialAudioMix, .readPluginDisplay]

    static func target(_ document: NSDocument?, in frontWindow: NSWindow? = NSApp.keyWindow) -> NSDocument? {
        var window = frontWindow
        // Walk outward through the front window and its parents so an attached sheet still resolves
        // to its originating analysis document.
        while let current = window {
            if let entry = shared.windows.first(where: { $0.value === current }) { return shared.editors[entry.key]?.source.document }
            window = current.sheetParent
        }
        return document
    }

    static func model(_ document: NSDocument) -> AnalysisWorkspace {
        let key = ObjectIdentifier(document)
        if let existing = shared.editors[key] { existing.synchronize(); return existing }
        let model = AnalysisWorkspace(document: document)
        shared.editors[key] = model
        return model
    }

    static func browserWindow(for document: NSDocument?) -> NSWindow? {
        document.flatMap { shared.windows[ObjectIdentifier($0)] }
    }

    static func openPaneModel(_ document: NSDocument?) -> AnalysisWorkspace? { document?.analysisPresentation?.pane }

    static func findingsLaneModel(_ document: NSDocument?) -> AnalysisWorkspace? { document?.analysisPresentation?.findingsLane }

    static func highlightModel(_ document: NSDocument?) -> AnalysisWorkspace? {
        findingsLaneModel(document) ?? openPaneModel(document)
    }

    static func findingReview(_ document: NSDocument?) -> FindingReview? {
        guard let document, let model = shared.editors[ObjectIdentifier(document)], model.current, let finding = model.selected else { return nil }
        return model.reviewStatus(of: finding.id)
    }

    static func paneIsOpen(_ document: NSDocument?) -> Bool { openPaneModel(document) != nil }

    private static func editorWindow(_ document: NSDocument) -> DocumentWindow? {
        let editors = document.windowControllers.compactMap { $0.window as? DocumentWindow }
        return editors.first(where: \.isKeyWindow) ?? editors.first
    }

    private static func bringForward(_ editor: DocumentWindow, for doc: NSDocument) {
        if editor.isMiniaturized { editor.deminiaturize(nil) }
        if !editor.isKeyWindow && (editor.isVisible || NSDocumentController.shared.documents.contains(doc)) {
            editor.tabGroup?.selectedWindow = editor
            editor.makeKeyAndOrderFront(nil)
        }
    }

    private static func contextualTarget(_ document: NSDocument, source: AnalysisSource, track: UUID?) -> AnalysisEditorTarget {
        // Commands from the foreground browser inherit its analysis scope. An editor command takes its own
        // context, with a track-specific entry point able to supply an explicit track.
        let usingWindow = browserWindow(for: document).map { $0 === NSApp.keyWindow } ?? false
        return AnalysisEditorTarget(source, track: track, workspace: usingWindow ? shared.editors[ObjectIdentifier(document)] : nil)
    }

    static func can(_ command: EditorCommand, document: NSDocument?, sourceTrack: UUID? = nil) -> Bool {
        if command == .readPluginDisplay { return PluginDisplayText.canReadKeyWindow }
        if command == .spatialAudioMix { return SpatialAudioMix.isSupported && NSApp.modalWindow == nil }
        guard let doc = document ?? target(nil), doc.windowControllers.allSatisfy({ $0.window?.attachedSheet == nil }),
              shared.windows[ObjectIdentifier(doc)]?.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        let model = shared.editors[ObjectIdentifier(doc)]
        model?.synchronize()
        if command == .toggleFindingsLane {
            return doc.analysisPresentation != nil && (findingsLaneModel(doc) != nil || (model?.source ?? AnalysisSource(document: doc)).ready)
        }
        if command == .reviewStagedEdits {
            if let model { return model.canStage(command) }
            guard let session = doc.activeTimeline else { return false }
            return session.canManageVersions
        }
        if command == .stopFindingAudition { return model?.previewing == true }
        if command == .focusAudioEditor {
            let hasTarget = doc.activeTimeline.map { !$0.project.tracks.isEmpty } ?? ((doc as? SoundDocument)?.session != nil)
            return hasTarget && editorWindow(doc) != nil
        }
        if (command == .toggleAnalysisPane || command == .focusAnalysisPane) && paneIsOpen(doc) { return true }
        let source = model?.source ?? AnalysisSource(document: doc)
        guard source.ready else { return false }
        if command == .repairCentre { return model?.busy != true && source.canScanRepairs }
        if command.stagesMarkedAudio {
            return model?.busy != true && !source.manualEdits(command, gain: -5).isEmpty
        }
        if command == .toggleAnalysisPane || command == .focusAnalysisPane {
            if let sourceTrack {
                guard model?.busy != true, source.timeline?.project.tracks.contains(where: { $0.id == sourceTrack && $0.duration > 0 }) == true else { return false }
            }
            return doc.analysisPresentation != nil
        }
        if command.quickAnalysisMethod != nil {
            guard AnalysisMethod.quickCommands.contains(command), model?.busy != true else { return false }
            // | browserWindow(for: doc) != nil {|An open analysis surface owns the scope for quick commands. Its
            // marked range must overlap the selected source, which can end before the full document.
            if let model, paneIsOpen(doc) || browserWindow(for: doc) != nil {
                let track = source.timeline?.project.tracks.first { $0.id == model.track }
                let extent = 0..<(track?.duration ?? source.duration)
                return !extent.isEmpty && (!model.markedOnly || source.selection.overlaps(extent))
            }
            return AnalysisEditorTarget(source).supports(command, source: source)
        }
        if command == .browseAnalysis { return true }
        if command == .openAnalysisCaptions {
            guard let sourceTrack else { return true }
            return model?.busy != true && source.timeline?.project.tracks.first(where: { $0.id == sourceTrack }).map { $0.duration > 0 } == true
        }
        if command == .addCueAtPosition { return model?.busy != true }
        if [.describeAnalysisSelection, .compareAnalysisChannels, .findSimilarSelection].contains(command) {
            return model?.busy != true && contextualTarget(doc, source: source, track: sourceTrack).supports(command, source: source)
        }
        guard let model, model.current, !model.busy else { return false }
        if let review = command.findingReview { return model.canSetReview(review) }
        switch command {
        case .chooseStagedRoomTone, .stageFindingCut, .stageFindingRoomTone, .stageFindingRepair: return model.canStage(command)
        case .repairClipping: return model.canRepairClipping()
        case .previousFinding, .nextFinding, .auditionNextFinding:
            guard let index = model.selectedIndex else { return !model.visible.isEmpty }
            return command != .previousFinding ? index + 1 < model.visible.count : index > 0
        case .cueSectionBoundaries: return model.results.rows.contains { $0.kind == .section }
        case .auditionFinding, .setStartAtFinding, .setFinishAtFinding, .selectFinding, .addFindingCue, .moveToFinding: return model.selected != nil
        case .selectFourBars: return model.bars(4) != nil
        case .loopMusicalPhrase: return model.passage(.phrase, at: model.source.position) != nil
        case .nextDownbeat, .nextMusicSection, .nextVocalEntry, .nextSignificantChange:
            let kind: AnalysisKind = command == .nextDownbeat ? .bar : command == .nextMusicSection ? .section : command == .nextSignificantChange ? .levelChange : .instrument
            return model.results.rows.contains { $0.kind == kind && $0.range.lowerBound > model.source.position && (command != .nextVocalEntry || $0.title.localizedStandardContains("vocal")) }
        default: return false
        }
    }

    @discardableResult static func perform(_ command: EditorCommand, document: NSDocument?, sourceTrack: UUID? = nil) -> Bool {
        guard can(command, document: document, sourceTrack: sourceTrack) else { return false }
        if command == .readPluginDisplay { return PluginDisplayText.readKeyWindow() }
        if command == .spatialAudioMix { SpatialMixWindow.show(); return true }
        guard let doc = document ?? target(nil) else { return false }
        if command == .toggleFindingsLane, let presentation = doc.analysisPresentation {
            presentation.findingsLane = presentation.findingsLane == nil ? model(doc) : nil
            return true
        }
        if command == .focusAudioEditor, let editor = editorWindow(doc) {
            bringForward(editor, for: doc)
            return editor.focusAudioEditor()
        }
        if command == .toggleAnalysisPane, paneIsOpen(doc) {
            doc.analysisPresentation?.pane = nil
            // Closing the docked pane only cancels work when no browser window remains. The browser and pane
            // share the analysis workspace.
            if shared.windows[ObjectIdentifier(doc)] == nil, let model = shared.editors[ObjectIdentifier(doc)] {
                model.cancel()
                model.stopPreview()
            }
            _ = editorWindow(doc)?.focusAudioEditor()
            return true
        }
        let firstUse = shared.editors[ObjectIdentifier(doc)] == nil
        let state = model(doc)
        if firstUse { AnalysisEditorTarget(state.source, track: sourceTrack).configure(state) }
        if let review = command.findingReview, let selected = state.selected {
            state.setReview(review, for: selected.id)
            if browserWindow(for: doc) !== NSApp.keyWindow {
                (state.source.waveform?.speech ?? state.source.timeline?.speech)?.speak(state.status)
            }
            return true
        }
        if let method = command.quickAnalysisMethod {
            if !paneIsOpen(doc) && browserWindow(for: doc) == nil {
                AnalysisEditorTarget(state.source).configure(state)
            }
            // Open loudness directly in the browser's specialized measurement view. Other quick runs can show
            // their results in the document pane.
            if method == .loudness {
                state.tab = .measurements
                state.measurement = .loudness
                show(doc)
            } else {
                if browserWindow(for: doc)?.isKeyWindow != true { doc.analysisPresentation?.pane = state }
                state.tab = .findings
            }
            state.method = method
            state.run(method)
            return true
        }
        switch command {
        case .toggleAnalysisPane, .focusAnalysisPane:
            if let editor = editorWindow(doc), browserWindow(for: doc)?.isKeyWindow == true { bringForward(editor, for: doc) }
            if let sourceTrack { AnalysisEditorTarget(state.source, track: sourceTrack).configure(state) }
            doc.analysisPresentation?.pane = state
            doc.analysisPresentation?.focusRequest += 1
        case .browseAnalysis: show(doc)
        case .stageMarkedCut, .stageMarkedGain, .stageNamedCuts, .stageNamedGain:
            state.collectMarkedAudio(command)
        case .repairCentre, .reviewStagedEdits:
            state.restoreReview()
            state.stagedEdits.repairCentre = command == .repairCentre
            show(doc)
            state.stagedEdits.isReviewing = true
        case .chooseStagedRoomTone, .stageFindingCut, .stageFindingRoomTone, .stageFindingRepair:
            state.stage(command)
            if browserWindow(for: doc) !== NSApp.keyWindow {
                (state.source.waveform?.speech ?? state.source.timeline?.speech)?.speak(state.status)
            }
        case .repairClipping:
            guard let finding = state.selected else { return false }
            state.tab = .findings
            show(doc)
            state.prepareClippingRepair(finding)
        case .openAnalysisCaptions:
            if let sourceTrack { AnalysisEditorTarget(state.source, track: sourceTrack).configure(state) }
            state.tab = .captions
            show(doc)
        case .findSimilarSelection:
            contextualTarget(doc, source: state.source, track: sourceTrack).configure(state)
            doc.analysisPresentation?.pane = state
            state.tab = .findings
            state.method = .similar
            state.run(.similar)
        case .describeAnalysisSelection, .compareAnalysisChannels:
            contextualTarget(doc, source: state.source, track: sourceTrack).configure(state)
            show(doc)
            state.apply(command == .describeAnalysisSelection ? .describe : .compare)
        case .nextFinding, .previousFinding:
            state.step(command == .nextFinding ? 1 : -1)
            if shared.windows[ObjectIdentifier(doc)] !== NSApp.keyWindow {
                (state.source.waveform?.speech ?? state.source.timeline?.speech)?.speak(state.status)
            }
        case .auditionFinding: if let row = state.selected { state.audition(row) }
        case .auditionNextFinding:
            state.step(1)
            if let row = state.selected { state.audition(row) }
        case .addCueAtPosition: state.addCueHere("Marker")
        case .setStartAtFinding: state.place(.start)
        case .setFinishAtFinding: state.place(.finish)
        case .cueSectionBoundaries:
            show(doc)
            // Collect section boundaries for the browser's marker confirmation. Keep the document unchanged until
            // the user accepts the batch.
            state.pendingCues = state.results.rows.filter { $0.kind == .section }
        case .stopFindingAudition: state.stopPreview()
        case .selectFinding: state.place(.both)
        case .moveToFinding: state.place(.playhead)
        case .addFindingCue: if let row = state.selected { state.addCues([row]) }
        case .nextDownbeat: state.jump(to: .bar)
        case .nextMusicSection: state.jump(to: .section)
        case .nextVocalEntry: state.jump(to: .instrument, matching: "vocal")
        case .nextSignificantChange: state.jump(to: .levelChange)
        case .selectFourBars: state.selectBars(4)
        case .loopMusicalPhrase: state.apply(.loopPhrase)
        default: return false
        }
        return true
    }

    static func show(_ document: NSDocument) {
        let id = ObjectIdentifier(document)
        let state = model(document)
        if let window = shared.windows[id] { window.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: state)))
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.identifier = NSUserInterfaceItemIdentifier("AUdit.Surface.Audio Analysis")
        window.isReleasedWhenClosed = false
        window.title = "Audio Analysis · " + document.displayName
        window.setContentSize(.init(width: 740, height: 620))
        window.delegate = shared
        window.center()
        shared.windows[id] = window
        window.makeKeyAndOrderFront(nil)
    }

    static func importRecording(_ rows: [AudioLandmark], waveform: EditorSession) {
        guard !rows.isEmpty, let document = waveform.analysisDocument, AnalysisSource(document: document).waveform === waveform else { return }
        model(document).importRecording(rows)
    }

    static func importRecording(_ rows: [AudioLandmark], timeline: TimelineSession) {
        guard !rows.isEmpty, let document = timeline.analysisDocument, document.activeTimeline === timeline else { return }
        model(document).importRecording(rows)
    }

    static func close(_ document: NSDocument) {
        TimecodeWindows.close(document)
        let id = ObjectIdentifier(document)
        document.analysisPresentation?.pane = nil
        document.analysisPresentation?.findingsLane = nil
        // Remove the document-keyed state before closing its auxiliary window. This releases references and
        // stops analysis even if another document is foregrounded.
        let state = shared.editors.removeValue(forKey: id)
        state?.cancel(); state?.stopPreview()
        shared.windows.removeValue(forKey: id)?.close()
    }

    static func announceResult(_ model: AnalysisWorkspace) {
        // Speak the result only while its browser or document pane is in the active window. Background
        // analysis should leave foreground announcements available to the current task.
        guard let doc = model.source.document, NSApp.isActive,
              model.defaults.object(forKey: "analysis.announceResults") as? Bool ?? true,
              browserWindow(for: doc)?.isKeyWindow == true || (paneIsOpen(doc) && editorWindow(doc)?.isKeyWindow == true) else { return }
        (model.source.waveform?.speech ?? model.source.timeline?.speech)?.speak(model.status)
    }

    static func stopAuditions(except owner: AnalysisWorkspace? = nil) {
        EditAuditions.shared.stop()
        for state in shared.editors.values where state !== owner { state.stopPreview() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let sender = notification.object as? NSWindow, let pair = windows.first(where: { $0.value === sender }) else { return }
        if let state = editors[pair.key] {
            state.dismissClippingRepair()
            // Closing the browser leaves the same workspace available in an open pane. Stop analysis and preview
            // only when that surface has also gone away.
            if !Self.paneIsOpen(state.source.document) {
                state.cancel()
                state.stopPreview()
            }
        }
        windows.removeValue(forKey: pair.key)
    }
}
