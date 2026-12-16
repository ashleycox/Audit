import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct DocumentAnalysisPaneTests {
    @MainActor private struct Fixture {
        let defaults: UserDefaults
        let domain = UUID().uuidString
        let sound = SoundDocument()
        let editor: EditorSession
        let audio: AudioClip
        let speech: EditorSpeech

        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            speech = .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
            // Four generated FM notes make the same channel peaks and
            // note boundaries visible in every offscreen appearance.
            let notes = [220.0, 329.63, 293.66, 392.0]
            let samples = (0..<16_000).map { frame in
                let t = Double(frame % 4_000) / 8_000
                let phase = 2 * Double.pi * notes[frame / 4_000] * t
                let envelope = min(1, t * 100) * exp(-5 * t) * min(1, (0.5 - t) * 50)
                return Float(0.65 * envelope * sin(phase + 1.1 * sin(2 * phase)))
            }
            audio = try AudioClip(samples: [samples, samples.map { $0 * 0.5 }], sampleRate: 8_000)
            editor = EditorSession(clip: audio, displayName: "Interview", speech: speech, defaults: defaults, audio: SilentPlayback())
            sound.waveform = editor
        }

        func close() { sound.close(); defaults.removePersistentDomain(forName: domain) }

        func addRows(to model: AnalysisWorkspace) {
            model.editCaptions([
                .init(kind: .transcript, range: 1200..<6400, text: "Where did you record this?"),
                .init(kind: .sound, range: 7600..<8800, text: "Footsteps"),
                .init(kind: .transcript, range: 9600..<15000, text: "In the old station.")
            ])
        }
    }

    private func window<V: View>(_ view: V, document: NSDocument, defaults: UserDefaults) -> DocumentWindow {
        let window = DocumentWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 580),
                                    styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let speech = (document as? SoundDocument)?.session?.speech ?? document.activeTimeline?.speech
        if let speech {
            window.display(view.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                           speech: speech, waveform: document.activeTimeline == nil)
        }
        window.title = document.activeTimeline == nil ? "Interview" : "Interview project"
        document.addWindowController(.init(window: window))
        window.setContentSize(.init(width: 1000, height: 580))
        return window
    }

    @Test(arguments: [SoundToolID.information, .stats])
    func documentToolsHaveAKeyboardDismissalAndDoNotChangeTheSelection(_ tool: SoundToolID) async throws {
        let f = try Fixture()
        defer { f.close() }
        f.editor.select(2_000..<6_000)
        let actions = SoundToolActions(editor: { nil })
        let job = ToolWork()
        let panel = try #require(actions.detailSheet(tool, for: f.sound, job: job))
        defer { panel.close() }
        panel.isReleasedWhenClosed = false
        await Task.yield()
        panel.contentView?.layoutSubtreeIfNeeded()
        if tool == .stats {
            // Capture the finished measurements, independent of machine load.
            await job.operation?.value
            await Task.yield()
            panel.contentView?.layoutSubtreeIfNeeded()
            #expect(!job.running)
            #expect(job.total == 1)
        }
        let dismiss = try #require(InterfaceShortcuts().controls(in: panel).first {
            $0.target.controlName == (tool == .stats ? "Done" : "fileInfo.dismiss")
        })
        #expect(dismiss.enabled)
        #expect(f.editor.selection == 2_000..<6_000)
        try captureQualityWindow(panel, name: "details-" + tool.rawValue, appearance: .aqua)
        panel.setContentSize(.init(width: 420, height: 360))
        try captureQualityWindow(panel, name: "details-" + tool.rawValue + "-small", appearance: .darkAqua)
    }

    @Test func detailCommandsValidateTheDocumentThatOpenedTheMenu() throws {
        let f = try Fixture(); defer { f.close() }
        let other = TimelineDocument(); defer { other.close() }
        let menu = SoundToolActions(editor: { f.editor })
        let noActiveEditor = SoundToolActions(editor: { nil })
        #expect(noActiveEditor.canPerform(.information, document: f.sound))
        #expect(noActiveEditor.canPerform(.information, document: other))
        for command in [SoundToolID.stats, .transcribe] {
            #expect(menu.canPerform(command))
            #expect(!menu.canPerform(command, document: other))
            #expect(noActiveEditor.canPerform(command, document: f.sound))
        }
        f.editor.change(to: try AudioClip.silence(frames: 0, sampleRate: 8_000, channels: 1), playhead: 0, selected: 0..<0, name: "Empty")
        #expect(!noActiveEditor.canPerform(.stats, document: f.sound))
    }

    @Test(arguments: [true, false])
    func factoryToolbarLeavesBothBracketActionsInTheCustomisationPalette(waveform: Bool) throws {
        let win = NSWindow(contentRect: .init(x: 0, y: 0, width: 700, height: 400),
                           styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let delegate = DocumentToolbar(window: win, waveform: waveform)
        let bar = try #require(win.toolbar)
        let brackets = [EditorCommand.markStart, .markFinish].map { NSToolbarItem.Identifier($0.rawValue) }
        let defaults = delegate.toolbarDefaultItemIdentifiers(bar)
        let allowed = delegate.toolbarAllowedItemIdentifiers(bar)
        for bracket in brackets {
            #expect(!defaults.contains(bracket))
            #expect(allowed.contains(bracket))
        }
        #expect(defaults.contains(.init(EditorCommand.toggleAnalysisPane.rawValue)))
        #expect(!win.isVisible)
    }

    @Test func projectPanSliderAppearsOnlyWhenThereIsMoreAudioOffscreen() async throws {
        let f = try Fixture(); defer { f.close() }
        let project = TimelineDocument(); defer { project.close() }
        let timeline = TimelineSession(speech: f.speech, defaults: f.defaults, transport: SilentTimelinePlayback())
        let id = UUID()
        let track = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "Voice", start: 0, source: 0..<f.audio.frameCount)])
        timeline.load(.init(sampleRate: 8_000, tracks: [track], assets: [id: f.audio]))
        project.attach(timeline)
        let display = window(TimelineView(session: timeline), document: project, defaults: f.defaults)
        display.setContentSize(.init(width: 420, height: 320))
        func slider() -> InterfaceShortcuts.Action? {
            display.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: display).first {
                ShortcutTarget(id: $0.target.id)?.title.contains("timeline.viewportPosition — Increase") == true
            }
        }
        timeline.selection = 1_200..<1_600
        #expect(slider() == nil)
        timeline.setTimelineViewport(0..<8_000)
        await Task.yield()
        let pan = try #require(slider())
        #expect(pan.enabled && pan.perform())
        #expect(timeline.visibleRange.lowerBound > 0)
        #expect(timeline.position == 0 && timeline.selection == 1_200..<1_600)
        timeline.setTimelineViewport(0..<f.audio.frameCount)
        await Task.yield()
        #expect(slider() == nil)
        #expect(!display.isVisible)
    }

    @Test func compactInspectorAndAnalysisLeaveAnEditableTimeline() async throws {
        let f = try Fixture(); defer { f.close() }
        let project = TimelineDocument(); defer { project.close() }
        let timeline = TimelineSession(speech: f.speech, defaults: f.defaults, transport: SilentTimelinePlayback())
        let id = UUID()
        let tracks = ["Voice", "Room"].map {
            TimelineTrack(name: $0, regions: [.init(asset: id, name: $0, start: 0, source: 0..<f.audio.frameCount)])
        }
        timeline.load(.init(sampleRate: 8_000, tracks: tracks, assets: [id: f.audio]))
        project.attach(timeline)
        let display = window(TimelineView(session: timeline), document: project, defaults: f.defaults)
        display.setContentSize(.init(width: 420, height: 320))
        timeline.panels.overview = true
        timeline.panels.present(.beside, in: timeline)
        f.defaults.set(true, forKey: WaveformWindowLayout.analysis)
        let content = try #require(display.contentView)
        let deadline = ContinuousClock.now + .seconds(5)
        while AnalysisWindows.openPaneModel(project) == nil && ContinuousClock.now < deadline {
            await Task.yield()
            content.layoutSubtreeIfNeeded()
        }
        f.addRows(to: try #require(AnalysisWindows.openPaneModel(project)))
        timeline.selection = 1_600..<4_600
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let lane = try #require(nativeEditor(in: content) as? LaneResponder)
        #expect(lane.visibleRect.height > 50 && lane.visibleRect.width > 180)
        let actions = InterfaceShortcuts().controls(in: display)
        for id in ["inspector.details", "analysis.pane.run", EditorCommand.markStart.title, EditorCommand.markFinish.title] {
            #expect(actions.contains { ShortcutTarget(id: $0.target.id)?.title.contains(id) == true && $0.enabled },
                    "Expected the enabled action \(id) in the combined editor.")
        }
        for name in ["Selection", "timeline.editTarget"] {
            let old = ShortcutTarget(kind: "control", context: "Multitrack", name: name, action: "Activate")
            #expect(InterfaceShortcuts.match([old], in: actions)?.enabled == true)
        }
        #expect(timeline.panels.overview && timeline.panels.inspector == .beside)
        try captureQualityWindow(display, name: "timeline-combined", appearance: .accessibilityHighContrastDarkAqua)
        try #require(display.makeFirstResponder(lane))
        try #require(display.focusRoute.perform(.previousEditorArea))
        #expect(display.focusRoute.currentArea == .inspector)
        try captureQualityWindow(display, name: "timeline-inspector-focus", appearance: .accessibilityHighContrastDarkAqua)
        #expect(display.focusRoute.perform(.returnToEditorControl))
        #expect(display.firstResponder === lane)
        // Measure before and after the first reading in the same appearance.
        // The contrast change above may itself affect text metrics.
        content.layoutSubtreeIfNeeded()
        let initial = lane.convert(lane.visibleRect, to: content)
        #expect(initial.height > 50 && initial.width > 180)
        timeline.playbackPeakHold.update(.init(master: [0.8, 0.5]), at: 1, profiles: .init())
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        #expect(lane.convert(lane.visibleRect, to: content) == initial)
        #expect(!display.isVisible)
    }

    @Test func toolbarTogglesOnlyItsDocumentAndRestoresItsEditorResponder() async throws {
        let f = try Fixture(); defer { f.close() }
        // Keep a second document alive while sending the toolbar action through AppKit. The action should
        // derive the marked channel and visibility from its own document window.
        let other = try Fixture(); defer { other.close() }
        let window = window(EditorView(session: f.editor), document: f.sound, defaults: f.defaults)
        let toolbarDelegate = DocumentToolbar(window: window, waveform: true)
        let toolbar = try #require(window.toolbar)
        let item = try #require(toolbarDelegate.toolbar(toolbar, itemForItemIdentifier: .init(EditorCommand.toggleAnalysisPane.rawValue), willBeInsertedIntoToolbar: true))
        let action = try #require(item.action)
        f.editor.select(400..<8400)
        f.editor.setChannelScope(IndexSet(integer: 1))
        #expect(toolbarDelegate.validateToolbarItem(item))
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        let model = try #require(AnalysisWindows.openPaneModel(f.sound))
        #expect(model.channel == 1 && model.markedOnly)
        #expect(!AnalysisWindows.paneIsOpen(other.sound))
        f.addRows(to: model)
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let original = model.selectedID
        #expect(AnalysisWindows.perform(.focusAudioEditor, document: f.sound))
        #expect((window.firstResponder as? WaveformInput)?.overview == false)
        try #require(AnalysisWindows.perform(.focusAnalysisPane, document: f.sound))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(!(window.firstResponder is WaveformInput))
        #expect(model.selectedID == original)
        #expect(toolbarDelegate.validateToolbarItem(item) && item.label == "Hide Analysis Pane")
        f.editor.documentAllowsEdits = { false }
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        #expect(!AnalysisWindows.paneIsOpen(f.sound) && !toolbarDelegate.validateToolbarItem(item))
        f.editor.documentAllowsEdits = { true }
        f.editor.perform(.toggleAnalysisPane)
        #expect(AnalysisWindows.openPaneModel(f.sound) === model && model.selectedID == original)
        #expect(f.editor.selection == 400..<8400 && f.editor.selectedChannels == [1])
    }

    @Test func paneSelectionActionActsOnTheBrowsedFinding() async throws {
        let f = try Fixture(); defer { f.close() }
        let window = window(EditorView(session: f.editor), document: f.sound, defaults: f.defaults)
        f.editor.perform(.toggleAnalysisPane)
        let model = try #require(AnalysisWindows.openPaneModel(f.sound))
        f.addRows(to: model)
        let original = f.editor.selection
        model.step(1)
        let finding = try #require(model.selected)
        #expect(f.editor.selection == original)
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        let select = try #require(actions.first { ShortcutTarget(id: $0.target.id)?.title.contains(" › analysis.pane.select — Activate") == true })
        #expect(select.perform())
        #expect(f.editor.selection == finding.range)
    }

    @Test func quickAnalysisOpensTheDocumentPaneAndMeasuresItsMarkedChannel() async throws {
        let f = try Fixture(); defer { f.close() }
        f.editor.setChannelScope(IndexSet(integer: 1))
        f.editor.select(2_000..<6_000)
        f.editor.perform(.analyseQuality)
        let model = try #require(AnalysisWindows.openPaneModel(f.sound))
        #expect(!f.editor.canPerform(.analyseQuality))
        await model.waitForOperation()
        let report = try #require(model.results.quality)
        #expect(report.findings.contains { $0.channel == 1 })
        #expect(report.findings.allSatisfy { $0.range.lowerBound >= 2_000 && $0.range.upperBound <= 6_000 })
        #expect(model.lastAnalysisMessage == model.status)
        #expect(f.editor.selection == 2_000..<6_000 && f.editor.selectedChannels == [1])
        model.channel = 0
        model.synchronize()
        #expect(model.lastAnalysisMessage == nil)
        f.editor.perform(.analyseQuality)
        await model.waitForOperation()
        #expect(model.results.quality?.findings.contains { $0.channel == 0 } == true)
        #expect(f.editor.selectedChannels == [1])
    }

    @Test func unmatchedPaneFilterCanBeClearedAfterResizingToTheStrip() async throws {
        let f = try Fixture(); defer { f.close() }
        let window = window(EditorView(session: f.editor), document: f.sound, defaults: f.defaults)
        f.editor.perform(.toggleAnalysisPane)
        let model = try #require(AnalysisWindows.openPaneModel(f.sound))
        f.addRows(to: model)
        // Filter out all rows before shrinking to the compact strip. The user still needs a reachable Clear
        // Filters action to restore the list from this state.
        model.query = "No such passage"
        window.setContentSize(.init(width: 420, height: 320))
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let actions = InterfaceShortcuts().controls(in: window)
        let clear = try #require(actions.first { ShortcutTarget(id: $0.target.id)?.title.contains(" › analysis.pane.clearFilters — Activate") == true })
        #expect(clear.perform())
        #expect(model.query.isEmpty && model.visible.count == 3)
    }

    @Test func reducedMultichannelSelectionIsNeverMistakenForAllChannelsByContextCommands() throws {
        let f = try Fixture(); defer { f.close() }
        let multichannel = try AudioClip.silence(frames: 16_000, sampleRate: 8_000, channels: 4)
        f.editor.change(to: multichannel, playhead: 0, selected: 0..<8000, name: "Four channels")
        f.editor.setChannelScope(IndexSet([0, 2]))
        #expect(!f.editor.canPerform(.describeAnalysisSelection))
        #expect(!f.editor.canPerform(.findSimilarSelection))
        #expect(f.editor.canPerform(.compareAnalysisChannels))
        #expect(f.editor.canPerform(.analyseQuality))
        #expect(f.editor.canPerform(.toggleAnalysisPane))
    }

    @Test(arguments: [false, true])
    func resizableDocumentKeepsEditorAndFindingsAvailable(multitrack: Bool) async throws {
        let f = try Fixture(); defer { f.close() }
        let project = TimelineDocument(); defer { project.close() }
        let doc: NSDocument
        let display: DocumentWindow
        if multitrack {
            let timeline = TimelineSession(speech: f.speech, defaults: f.defaults)
            let id = UUID()
            let tracks = ["Presenter", "Location sound"].map {
                TimelineTrack(name: $0, regions: [.init(asset: id, name: $0, start: 0, source: 0..<f.audio.frameCount)])
            }
            timeline.load(.init(sampleRate: 8_000, tracks: tracks, assets: [id: f.audio]))
            project.attach(timeline)
            doc = project
            display = window(TimelineView(session: timeline), document: doc, defaults: f.defaults)
        } else {
            doc = f.sound
            display = window(EditorView(session: f.editor), document: doc, defaults: f.defaults)
        }
        try #require(AnalysisWindows.perform(.toggleAnalysisPane, document: doc))
        let model = try #require(AnalysisWindows.openPaneModel(doc))
        f.addRows(to: model)
        model.source.setSelection(800..<4500, track: model.track)
        model.source.seek(2800)
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
        for (width, height, appearance, below) in [(420, 320, NSAppearance.Name.aqua, false), (1000, 580, .aqua, false),
                                                    (1200, 860, .darkAqua, false), (420, 320, .darkAqua, false),
                                                    (1200, 860, .darkAqua, true), (Int(screen.width), Int(screen.height), .aqua, false)] {
            f.defaults.set(below, forKey: "analysis.paneBelowEditor")
            display.appearance = NSAppearance(named: appearance)
            display.setContentSize(.init(width: width, height: height))
            let content = try #require(display.contentView)
            content.layoutSubtreeIfNeeded()
            if !multitrack {
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                while ContinuousClock.now < deadline {
                    await Task.yield()
                    content.layoutSubtreeIfNeeded()
                    if let view = nativeEditor(in: content) as? WaveformInput, let rows = view.accessibilityChildren() as? [NSAccessibilityElement],
                       rows.contains(where: { ($0.accessibilityValue() as? String)?.contains("Left peak") == true }) { break }
                }
            }
            let editor = try #require(nativeEditor(in: content))
            let bounds = editor.convert(editor.bounds, to: content)
            #expect(bounds.width > 150 && bounds.height >= 20)
            #expect(content.bounds.contains(CGPoint(x: bounds.midX, y: bounds.midY)))
            let actions = InterfaceShortcuts().controls(in: display)
            #expect(actions.contains { ShortcutTarget(id: $0.target.id)?.title.contains(" › analysis.pane.toggleAnalysisPane — Activate") == true })
            if width == 1200 {
                // A project reserves a separate column for its track headers.
                let removedWidth = multitrack ? 260 : 100
                #expect((bounds.width > CGFloat(width - removedWidth)) == below)
            }
            if multitrack, ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                func lanes(_ root: NSView) -> [LaneResponder] {
                    if let lane = root as? LaneResponder {
                        return lane.visibleRect.height >= lane.labelHeight + 16 ? [lane] : []
                    }
                    return root.subviews.flatMap(lanes)
                }
                func containsRegionDrawing() throws -> Bool {
                    // Borders, clip labels and the selection can arrive before
                    // the actual samples. Check inside the third note in each
                    // visible stereo track, outside the selected passage.
                    let visible = lanes(content)
                    guard !visible.isEmpty else { return false }
                    for lane in visible {
                        let bounds = lane.convert(lane.bounds, to: content)
                        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: bounds))
                        content.cacheDisplay(in: bounds, to: rep)
                        let columns = rep.pixelsWide * 51 / 100 ..< rep.pixelsWide * 74 / 100
                        guard timelineWaveformIsDrawn(rep, in: lane, channels: 2, columns: columns) else { return false }
                    }
                    return true
                }
                while try !containsRegionDrawing() && ContinuousClock.now < deadline {
                    await Task.yield()
                    content.layoutSubtreeIfNeeded()
                }
                #expect(try containsRegionDrawing())
            }
            let name = (multitrack ? "timeline" : "waveform") + "-\(width)-\(appearance.rawValue)" + (below ? "-below" : "")
            try captureQualityWindow(display, name: name, appearance: appearance)
            if width == 1000 || (width == 420 && appearance == .aqua) {
                try captureQualityWindow(display, name: name + "-toolbar", appearance: appearance, includesTitlebar: true)
            }
        }
        #expect(AnalysisWindows.perform(.focusAudioEditor, document: doc))
        if multitrack { #expect(display.firstResponder is LaneResponder) }
        else { #expect((display.firstResponder as? WaveformInput)?.overview == false) }
    }

    private func nativeEditor(in root: NSView) -> NSView? {
        if let waveform = root as? WaveformInput, !waveform.overview { return waveform }
        if root is LaneResponder && !root.visibleRect.isEmpty { return root }
        for child in root.subviews { if let editor = nativeEditor(in: child) { return editor } }
        return nil
    }
}

extension DocumentAnalysisPaneTests {
    @Test func inspectorToolbarAndSavedLayoutTargetOnlyTheOriginatingDocument() async throws {
        let fixture = try Fixture()
        let other = try Fixture()
        defer { fixture.close(); other.close() }
        let session = fixture.editor
        let display = window(EditorView(session: session), document: fixture.sound, defaults: fixture.defaults)
        let delegate = DocumentToolbar(window: display, waveform: true)
        let bar = try #require(display.toolbar)
        let id = NSToolbarItem.Identifier(EditorCommand.toggleInspector.rawValue)
        #expect(delegate.toolbarDefaultItemIdentifiers(bar).contains(id))
        let item = try #require(delegate.toolbar(bar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: true))
        let action = try #require(item.action)
        try #require(session.setInspectorTag("TITLE", replacing: nil, with: "Four notes"))
        fixture.sound.displayName = "audit-demo.wav"
        display.title = "audit-demo.wav"
        display.setContentSize(.init(width: 1220, height: 820))
        display.applyInitialFocus(in: fixture.defaults)
        let original = try #require(display.firstResponder as? WaveformInput)
        session.select(1000..<8000)
        #expect(session.panels.inspector == .closed)
        try #require(delegate.validateToolbarItem(item))
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        #expect(session.panels.inspector == .beside && other.editor.panels.inspector == .closed)
        #expect(display.firstResponder === original)
        let layout = WaveformWindowLayout(defaults: fixture.defaults, window: display)
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        #expect(session.panels.inspector == .closed)
        layout.apply(to: fixture.defaults, window: display)
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        #expect(session.panels.inspector == .beside && display.firstResponder === original)
        #expect(session.selection == 1000..<8000 && !display.isVisible)
        // Wait for the measured channel, rather than a fixed delay that
        // can leave a progress label in the screenshot.
        func containsReading(_ node: AnyObject) -> Bool {
            if AUditControlString(node, "AXIdentifier") == "inspector.levels.0" { return true }
            return AUditControlChildren(node).contains { containsReading($0 as AnyObject) }
        }
        session.setChannelScope(IndexSet(integer: 0))
        session.perform(.selectionDetails)
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        let deadline = ContinuousClock.now + .seconds(4)
        while !containsReading(display) && ContinuousClock.now < deadline {
            await Task.yield()
            display.contentView?.layoutSubtreeIfNeeded()
        }
        #expect(containsReading(display))
        try captureQualityWindow(display, name: "inspector-waveform", appearance: .aqua, includesTitlebar: true)
        session.setChannelScope(nil)
        session.panels.page = .document
        session.select(0..<0)
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        #expect(display.firstResponder === original)
        let rateField = ShortcutTarget(kind: "control", context: "Waveform", name: "inspector.rate", action: "Focus")
        #expect(ProjectInspector.targets.contains(rateField))
        let fields = InterfaceShortcuts().controls(in: display)
        #expect(InterfaceShortcuts.match([rateField], in: fields)?.enabled == true)
        #expect(!ProjectInspector.targets.contains(.init(kind: "control", context: "Multitrack", name: "inspector.rate", action: "Focus")))
        try captureQualityWindow(display, name: "inspector-document", appearance: .aqua, includesTitlebar: true)
        display.setContentSize(.init(width: 420, height: 320))
        session.select(1000..<8000)
        session.perform(.selectionDetails)
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        #expect(session.panels.expanded)
        try captureQualityWindow(display, name: "inspector-waveform-compact", appearance: .darkAqua)
        session.panels.back(to: .waveform(session))
        await Task.yield()
        display.contentView?.layoutSubtreeIfNeeded()
        #expect(!session.panels.expanded)
        #expect(display.firstResponder is WaveformInput)
        #expect(session.selection == 1000..<8000 && !display.isVisible)
    }

    @Test func cancellingDocumentResamplingKeepsTheSourceAndSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.editor
        session.select(1_500..<8_000)
        let identity = session.clip.sampleIdentity
        try #require(session.resampleDocument(to: 48_000))
        session.perform(.cancelProcessing)
        await session.awaitRecordingEdit()
        #expect(session.clip.sampleIdentity == identity)
        #expect(session.selection == 1_500..<8_000)
        #expect(!session.processing)
    }

    @Test func documentRateChangeResamplesBothChannelsAndKeepsAPointSelectionAtTheSameTime() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.editor
        session.setChannelScope(IndexSet(integer: 0))
        session.select(4_000..<4_000)
        session.seek(to: 6_000)
        session.setCuePoints([.init(frame: 2_000, name: "Beat")])
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        let before = session.clip.sampleIdentity
        #expect(!session.resampleDocument(to: 7_999))
        #expect(!session.resampleDocument(to: 384_001))
        #expect(!undo.canUndo && !session.processing)
        undo.beginUndoGrouping()
        try #require(session.resampleDocument(to: 16_000))
        #expect(!session.resampleDocument(to: 24_000))
        await session.awaitRecordingEdit()
        undo.endUndoGrouping()
        #expect(session.clip.sampleRate == 16_000 && session.clip.channelCount == 2)
        #expect(session.clip.frameCount == 32_000)
        #expect(session.selectedChannels == [0] && session.selection == 8_000..<8_000)
        #expect(session.position == 12_000 && session.clip.cueFrames == [4_000])
        undo.undo()
        #expect(session.clip.sampleIdentity == before)
        #expect(session.selection == 4_000..<4_000 && session.position == 6_000)
        #expect(session.selectedChannels == [0] && session.clip.cueFrames == [2_000])
    }

    @Test func inspectorMetadataAndWaveformCuesAreUndoableWithoutChangingTheAudio() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let session = fixture.editor
        let manager = UndoManager()
        manager.groupsByEvent = false
        session.undoManager = manager
        let original = session.clip.sampleIdentity
        let target = SelectionEndsTarget.waveform(session)
        manager.beginUndoGrouping()
        try #require(session.setInspectorTag("TITLE", replacing: nil, with: "Theme"))
        manager.endUndoGrouping()
        #expect(session.clip.sourceFormat?.fileInformation?.values.text["TITLE"] == ["Theme"])
        #expect(!session.setInspectorTag("TITLE", replacing: nil, with: "Stale"))
        manager.undo()
        #expect(session.clip.sourceFormat?.fileInformation?.values.text["TITLE"] == nil)
        manager.beginUndoGrouping()
        session.setCuePoints([.init(frame: 1024, name: "Verse"), .init(frame: 3072, name: "Refrain")])
        manager.endUndoGrouping()
        let marker = try #require(target.markers.first)
        #expect(!target.update(marker, name: "Verse", position: 3072))
        manager.beginUndoGrouping()
        try #require(target.update(marker, name: "First verse", position: 2000))
        manager.endUndoGrouping()
        #expect(session.clip.cuePoints.first == .init(frame: 2000, name: "First verse"))
        manager.undo()
        #expect(session.clip.cuePoints.first == marker.cue)
        #expect(session.clip.sampleIdentity == original)
    }
}
