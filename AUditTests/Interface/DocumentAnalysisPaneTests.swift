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
                func containsRegionDrawing() throws -> Bool {
                    let visible = editor.convert(editor.visibleRect, to: content)
                    let rep = try #require(content.bitmapImageRepForCachingDisplay(in: visible))
                    content.cacheDisplay(in: visible, to: rep)
                    let x = rep.pixelsWide * 2 / 3
                    let pixels = (2..<(rep.pixelsHigh - 2)).compactMap { rep.colorAt(x: x, y: $0) }
                    return Set(pixels).count >= 3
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
