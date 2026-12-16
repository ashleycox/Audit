import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AnalysisBrowserInterfaceTests {
    @MainActor private final class Browser {
        let document = SoundDocument()
        let editor: EditorSession
        let model: AnalysisWorkspace
        let preview = SilentPlayback()
        let defaults: UserDefaults
        let domain = UUID().uuidString
        let window: NSWindow

        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let clip = try AudioClip(samples: [[Float](repeating: 0.2, count: 8000)], sampleRate: 8000)
            editor = EditorSession(clip: clip, displayName: "Interview",
                                   speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
            document.waveform = editor
            model = AnalysisWorkspace(document: document, defaults: defaults, transport: preview)
            window = NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: model).defaultAppStorage(defaults)))
            window.isReleasedWhenClosed = false
            window.title = "Audio Analysis"
            window.setContentSize(.init(width: 580, height: 460))
        }

        func close() {
            model.cancel()
            model.stopPreview()
            window.close()
            document.close()
            defaults.removePersistentDomain(forName: domain)
        }

        func action(_ identifier: String, _ verb: String = "Activate") throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: window)
            let action = try #require(actions.first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › " + identifier + " — " + verb) == true
            }, "Missing \(identifier) (\(verb)).")
            let published = AnalysisBrowser.editingTargets.union(AnalysisBrowser.measurementShortcutTargets)
            #expect(published.contains(action.target), "Undiscoverable \(action.target.title)")
            return action
        }

        /// The caption editor has a second hosting view inside its scroll
        /// view. Wait for that subtree to adopt the window appearance before
        /// recording it, including at sizes where no scrolling is needed.
        func prepareCaptionAppearance(_ appearance: NSAppearance.Name) async throws {
            let root = try #require(window.contentView)
            window.appearance = NSAppearance(named: appearance)
            func captionField(in view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.accessibilityIdentifier() == "caption.endFrame" {
                    return field
                }
                return view.subviews.lazy.compactMap(captionField).first
            }
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                try Task.checkCancellation()
                root.layoutSubtreeIfNeeded()
                await Task.yield()
                root.layoutSubtreeIfNeeded()
                if let field = captionField(in: root),
                   field.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance { return }
            } while ContinuousClock.now < deadline
            Issue.record("The caption controls did not adopt \(appearance.rawValue).")
        }

        func snapshot(_ name: String, revealCaptionBounds: Bool = false) async throws {
            guard let folder = ProcessInfo.processInfo.environment["AUDIT_ANALYSIS_PREVIEWS"] else { return }
            for (width, height) in [(580, 460), (1200, 860)] {
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    window.appearance = NSAppearance(named: appearance)
                    window.setContentSize(.init(width: width, height: height))
                    let view = try #require(window.contentView)
                    view.layoutSubtreeIfNeeded()
                    if revealCaptionBounds {
                        try await prepareCaptionAppearance(appearance)
                        scrollCaptionControlsIntoView(in: view)
                    }
                    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    let drawingAppearance = window.effectiveAppearance
                    let image = NSImage(size: view.bounds.size, flipped: false) { rect in
                        drawingAppearance.performAsCurrentDrawingAppearance {
                            NSColor.windowBackgroundColor.setFill()
                            rect.fill()
                            bitmap.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                        }
                        return true
                    }
                    let data = try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
                    try data.write(to: URL(filePath: folder).appending(path: "\(name)-\(width)-\(appearance.rawValue).png"))
                }
            }
        }

        private func scrollCaptionControlsIntoView(in root: NSView) {
            var views = [root]
            while let view = views.popLast() {
                if let scroll = view as? NSScrollView, let document = scroll.documentView,
                   document.bounds.height > scroll.documentVisibleRect.height {
                    let end = document.isFlipped ? document.bounds.maxY - 1 : document.bounds.minY
                    document.scrollToVisible(.init(x: document.bounds.midX, y: end, width: 1, height: 1))
                    root.layoutSubtreeIfNeeded()
                    return
                }
                views.append(contentsOf: view.subviews.reversed())
            }
        }
    }

    @Test func typingASemanticTopicPreservesTheLiteralFilterAndSelectedFinding() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let row = AudioLandmark(kind: .transcript, range: 20..<2000, text: "The train is running late.")
        browser.defaults.set(1, forKey: "analysis.topicSimilarity")
        let other = AudioLandmark(kind: .transcript, range: 2300..<4000, text: "The train leaves at six.")
        browser.model.editCaptions([row, other])
        browser.model.query = "train"
        _ = try browser.action("analysis.method")
        browser.model.method = .topic
        let original = browser.model.selectedID
        // Focus the topic field through its assignable action and type through AppKit. This distinguishes the
        // topic entry from the literal results filter and verifies that the selected finding survives.
        try #require(try browser.action("analysis.topic", "Focus").perform())
        let field = try #require(browser.window.firstResponder as? NSTextView)
        field.insertText("running late", replacementRange: field.selectedRange())
        await Task.yield()
        #expect(browser.model.query == "train")
        #expect(browser.model.selectedID == original)
        #expect(browser.model.visible.contains { $0.id == row.id })
        try await browser.snapshot("topic")
        try #require(try browser.action("analysis.run").perform())
        browser.window.contentView?.layoutSubtreeIfNeeded()
        #expect(browser.window.firstResponder === field)
        #expect(field.string == "running late")
        await browser.model.waitForOperation()
        #expect(browser.window.firstResponder === field)
        try captureQualityWindow(browser.window, name: "topic-search", appearance: .aqua)
        try captureQualityWindow(browser.window, name: "topic-search-dark", appearance: .darkAqua)
        #expect(browser.model.visible.map(\.kind) == [.topic])
        #expect(browser.model.selected?.range == row.range)
    }

    @Test func clearingEmptyResultsRestoresActionsForTheSelectedFinding() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let row = AudioLandmark(kind: .transcript, range: 200..<1800, text: "Welcome")
        browser.model.editCaptions([row])
        browser.model.kind = .sound
        browser.model.query = "train"
        #expect(try !browser.action("analysis.selectRange").perform())
        try await browser.snapshot("filtered")
        try #require(try browser.action("analysis.clearFilters").perform())
        await Task.yield()
        #expect(browser.model.query.isEmpty && browser.model.kind == nil)
        _ = try browser.action("analysis.brackets")
        _ = try browser.action("analysis.cues")
        try #require(try browser.action("analysis.selectRange").perform())
        #expect(browser.editor.selection == row.range)
        try #require(try browser.action("analysis.addCue").perform())
        #expect(browser.editor.clip.cuePoints == [.init(frame: 200, name: row.text)])
    }

    @Test func aContextualTrackChangePreservesTheRequestedChannelInAnOpenBrowser() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let session = TimelineSession(speech: browser.editor.speech, defaults: browser.defaults)
        let first = TimelineTrack(name: "Presenter", retainedEnd: 8000, format: .stereo)
        let second = TimelineTrack(name: "Guest microphone in the recording booth", retainedEnd: 8000, format: .stereo)
        session.load(.init(sampleRate: 8000, tracks: [first, second], assets: [:]))
        browser.document.timelineSession = session
        browser.model.track = first.id
        browser.model.synchronize()
        _ = try browser.action("analysis.source")
        session.selectTrack(second.id)
        session.passageChannel = .right
        AnalysisEditorTarget(browser.model.source).configure(browser.model)
        await Task.yield()
        _ = try browser.action("analysis.channel")
        #expect(browser.model.track == second.id && browser.model.channel == 1)
        try await browser.snapshot("project-source")
    }

    @Test func measuringFromAnEmptyMeasurementsTabHonoursItsRangeControl() async throws {
        let browser = try Browser()
        defer { browser.close() }
        // Open Measurements before collecting any results, with a collapsed selection and Marked Only
        // enabled. The visible control must become available when the restriction is cleared.
        browser.model.tab = .measurements
        browser.editor.select(0..<0)
        browser.model.markedOnly = true
        #expect(try !browser.action("analysis.measureQuality").perform())
        try #require(try browser.action("analysis.markedOnly").perform())
        await Task.yield()
        try #require(try browser.action("analysis.measureQuality").perform())
        await browser.model.waitForOperation()
        #expect(browser.model.tab == .measurements && browser.model.results.quality != nil)
    }

    @Test func captionsAcquireAnEditableSelectionWhenRowsArriveOrAreReplaced() async throws {
        let browser = try Browser()
        defer { browser.close() }
        browser.model.editCaptions([.init(kind: .roomTone, range: 10..<600, text: "Room tone")])
        browser.model.tab = .captions
        _ = try browser.action("analysis.captionTranscribe")
        _ = try browser.action("analysis.captionRecogniseSounds")
        try await browser.snapshot("empty-captions")
        let first = AudioLandmark(kind: .transcript, range: 40..<250, text: "First")
        let next = AudioLandmark(kind: .transcript, range: 300..<680, text: "Next")
        for row in [first, next] {
            browser.model.editCaptions([row])
            await Task.yield()
            try #require(try browser.action("caption.original", "Focus").perform())
            let field = try #require(browser.window.firstResponder as? NSTextView)
            #expect(field.string == row.text)
            field.setSelectedRange(NSRange(location: 1, length: 2))
            try #require(try browser.action("caption.original", "Focus").perform())
            #expect(field.selectedRange() == NSRange(location: 1, length: 2))
        }
    }

    @Test(arguments: [true, false])
    func captionBoundsFollowItsTrackThroughEditingAuditionAndArchive(trackScope: Bool) async throws {
        let browser = try Browser()
        defer { browser.close() }
        let asset = UUID()
        let short = TimelineTrack(name: "Guest microphone", regions: [.init(asset: asset, name: "Guest", start: 0, source: 0..<4000)])
        let long = TimelineTrack(name: "Presenter microphone", regions: [.init(asset: asset, name: "Presenter", start: 0, source: 0..<8000)])
        let session = TimelineSession(speech: browser.editor.speech, defaults: browser.defaults)
        session.load(.init(sampleRate: 8000, tracks: [short, long], assets: [asset: browser.editor.clip]))
        browser.document.timelineSession = session
        browser.defaults.set(0.0, forKey: "analysis.leadIn")
        browser.defaults.set(0.0, forKey: "analysis.leadOut")
        browser.model.track = trackScope ? short.id : nil
        browser.model.synchronize()
        let row = AudioLandmark(kind: .transcript, range: 1000..<2000, text: "Welcome to the studio.",
                                sourceLabel: short.name, sourceTrack: trackScope ? nil : short.id)
        let later = AudioLandmark(kind: .transcript, range: 5000..<7800, text: "Let's take a break.",
                                  sourceLabel: long.name, sourceTrack: long.id)
        browser.model.editCaptions(trackScope ? [row] : [row, later])
        browser.model.tab = .captions
        await Task.yield()

        try #require(browser.model.captionFrameCount(for: row) == 4000)
        func waitForBoundsButton(enabled: Bool) async throws {
            // The text field and the hosted button update in separate passes.
            // Observe the state change without pressing the button to poll it.
            let deadline = ContinuousClock.now + .seconds(3)
            await Task.yield()
            var action = try browser.action("caption.setBounds")
            while action.enabled != enabled, ContinuousClock.now < deadline {
                try Task.checkCancellation()
                await Task.yield()
                action = try browser.action("caption.setBounds")
            }
            try #require(action.enabled == enabled)
        }

        func setEnd(_ frame: Int, canApply: Bool) async throws {
            try #require(try browser.action("caption.endFrame", "Focus").perform())
            let field = try #require(browser.window.firstResponder as? NSTextView)
            field.insertText(String(frame), replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            try #require(field.string == String(frame))
            try await waitForBoundsButton(enabled: canApply)
        }
        try await waitForBoundsButton(enabled: false)
        let scope = trackScope ? "track" : "mix"
        // Begin with a valid change so the disabled state cannot be left
        // over from the original unedited caption.
        try await setEnd(3500, canApply: true)
        try await setEnd(4001, canApply: false)
        let invalid = try browser.action("caption.setBounds")
        #expect(!invalid.perform())
        #expect(browser.model.results.captions.first?.range == row.range)
        try await browser.snapshot("caption-bounds-\(scope)-invalid", revealCaptionBounds: true)

        try await setEnd(4000, canApply: true)
        try await browser.snapshot("caption-bounds-\(scope)-valid", revealCaptionBounds: true)
        try #require(try browser.action("caption.setBounds").perform())
        try await waitForBoundsButton(enabled: false)
        if trackScope {
            browser.window.setContentSize(.init(width: 720, height: 740))
            try await browser.prepareCaptionAppearance(.aqua)
            try captureQualityWindow(browser.window, name: "caption-bounds", appearance: .aqua)
            try await browser.prepareCaptionAppearance(.darkAqua)
            try captureQualityWindow(browser.window, name: "caption-bounds-dark", appearance: .darkAqua)
        }
        #expect(browser.model.results.captions.first?.range == 1000..<4000)
        if !trackScope { #expect(browser.model.results.captions.last == later) }
        await Task.yield()
        try #require(try browser.action("caption.audition").perform())
        await browser.model.waitForOperation()
        #expect(browser.preview.isRunning)
        #expect(browser.preview.clip.frameCount == 4000)
        #expect(browser.preview.start..<browser.preview.finish == 1000..<4000)
        browser.model.stopPreview()

        let archive = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: archive) }
        browser.model.archive(to: archive, saving: true)
        await browser.model.waitForOperation()
        try #require(browser.model.operationError == nil)
        let reopened = AnalysisWorkspace(document: browser.document, defaults: browser.defaults, transport: SilentPlayback())
        reopened.track = browser.model.track
        reopened.synchronize()
        reopened.archive(to: archive, saving: false)
        await reopened.waitForOperation()
        #expect(reopened.results.captions == browser.model.results.captions)
        #expect(reopened.operationError == nil)
    }
}

extension AnalysisBrowserInterfaceTests {
    @Test func transcriptSelectionAuditionsOnlyTheWordsAndStagesWithoutModifyingSamples() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let words = [TranscriptWord(text: "Start", range: 100..<450), TranscriptWord(text: "again", range: 500..<1200)]
        let first = AudioLandmark(kind: .transcript, range: 100..<1200, text: "Start again.", words: words)
        let second = AudioLandmark(kind: .transcript, range: 1800..<2900, text: "Start again.",
                                   words: [.init(text: "Start", range: 1800..<2150), .init(text: "again", range: 2200..<2900)])
        browser.model.editCaptions([first, second])
        browser.model.tab = .captions
        await Task.yield()
        try #require(try browser.action("transcript.continuous").perform())
        func transcript(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "transcript.text" { return text }
            return view.subviews.lazy.compactMap(transcript).first
        }
        let view = try #require(browser.window.contentView)
        let deadline = ContinuousClock.now + .seconds(3)
        while transcript(view)?.string != "Start again.\nStart again.", ContinuousClock.now < deadline {
            view.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        let text = try #require(transcript(view))
        try #require(text.string.hasPrefix("Start again."))
        text.setSelectedRange(NSRange(location: 6, length: 5))
        await Task.yield()
        #expect(browser.editor.selection == 500..<1200)
        try #require(try browser.action("transcript.play").perform())
        await browser.model.waitForOperation()
        #expect(browser.preview.clip.frameCount == 700)
        browser.model.stopPreview()
        try #require(try browser.action("transcript.cut").perform())
        #expect(browser.editor.clip.frameCount == 8000)
        #expect(browser.model.stagedEdits.entries.first?.range == 500..<1200)
        browser.editor.select(1800..<2150)
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        #expect(text.selectedRange() == NSRange(location: 13, length: 5))
        try #require(try browser.action("transcript.findTakes").perform())
        await browser.model.waitForOperation()
        view.layoutSubtreeIfNeeded()
        try captureQualityWindow(browser.window, name: "continuous-transcript", appearance: .aqua)
        browser.window.setContentSize(.init(width: 850, height: 620))
        try captureQualityWindow(browser.window, name: "continuous-transcript-dark", appearance: .darkAqua)
        try #require(try browser.action("transcript.compare").perform())
        await browser.model.waitForOperation()
        #expect(browser.preview.clip.frameCount == 700)
    }
}

extension AnalysisBrowserInterfaceTests {
    @Test func macroEditsSeparatedRangesAndUndoesTheWholeSequence() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let editor = browser.editor
        let names = (1...12).compactMap { i in TimelineNamedRange(name: "Breath " + String(i), frames: i * 100..<(i * 100 + 20)) }
        editor.installNamedRanges(names, action: "Mark breaths")
        let original = editor.clip
        let undo = UndoManager()
        editor.undoManager = undo
        let scope = "Named Breath\nExclude Breath 2\nExclude Breath 10\n"
        EditMacro(name: "Soften breaths", script: scope + "Gain -5\nInvert").run(in: browser.model)
        await browser.model.waitForOperation()
        try #require(browser.model.operationError == nil)
        let clip = editor.clip
        #expect(clip.namedRanges == names)
        for index in 1...12 {
            let sample = clip.interleaved(index * 100..<(index * 100 + 1))[0]
            let expected = [2, 10].contains(index) ? 0.2 : -0.2 * pow(10, -5.0 / 20)
            #expect(abs(sample - expected) < 0.00001)
        }
        #expect(undo.canUndo)
        undo.undo()
        #expect(editor.clip.sampleIdentity == original.sampleIdentity)
        #expect(!undo.canUndo)
        EditMacro(name: "Stage breaths", script: scope + "Stage Gain -5").run(in: browser.model)
        await browser.model.waitForOperation()
        #expect(browser.model.stagedEdits.entries.count == 10)
        #expect(editor.clip.sampleIdentity == original.sampleIdentity)
    }

    @Test func failedLastMacroStepPreservesSourceAndMarkers() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let id = browser.editor.clip.sampleIdentity
        let marked = browser.editor.selection
        EditMacro(name: "No chain", script: "Range 200 400\nGain -3\nChain Not installed").run(in: browser.model)
        await browser.model.waitForOperation()
        #expect(browser.model.operationError?.contains("Not installed") == true)
        #expect(browser.editor.clip.sampleIdentity == id)
        #expect(browser.editor.selection == marked)
        #expect(throws: ToolFailure.self) { try EditMacro(name: "Unsafe", script: "Cut\nGain 1").commands() }
    }

    @Test func editMacroWindowSavesAndRenameKeepsTheMenuBinding() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let defaults = browser.defaults
        let view = EditMacroView(library: [], workspace: browser.model, save: { entries in
            defaults.set(try JSONEncoder().encode(entries), forKey: EditMacro.storage)
        }, close: {}).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.title = EditMacroView.title
        window.setContentSize(.init(width: 526, height: 492))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        await Task.yield()
        try captureQualityWindow(window, name: "command-macros", appearance: .aqua)
        try captureQualityWindow(window, name: "command-macros-dark", appearance: .darkAqua)
        let actions = InterfaceShortcuts().controls(in: window)
        let targets = Set(actions.map(\.target))
        #expect(EditMacroView.targets.isSubset(of: targets), "\(EditMacroView.targets.subtracting(targets).map(\.title))")
        let action = try #require(actions.first { $0.target.id == ShortcutTarget(kind: "control", context: EditMacroView.title, name: "macro.save", action: "Activate").id })
        try #require(action.perform())
        let menu = NSMenu(title: "Macros")
        let commands = ApplicationMenus(shortcuts: ShortcutStore(defaults: defaults))
        commands.populateMacros(menu)
        func macroTarget() throws -> ShortcutTarget {
            try #require(InterfaceShortcuts().menuActions(in: menu, path: ["Edit", "Macros"]).last?.target)
        }
        var entry = try #require(EditMacro.load(defaults).first)
        let target = try macroTarget()
        #expect(target.title.contains(entry.name))
        entry.name = "Reduce breaths"
        defaults.set(try JSONEncoder().encode([entry]), forKey: EditMacro.storage)
        commands.populateMacros(menu)
        #expect(try macroTarget().id == target.id)
        #expect(try macroTarget().title.contains(entry.name))
    }
}

extension AnalysisBrowserInterfaceTests {
    @Test func timecodeWindowStepsPictureFramesAndUsesAudioBrackets() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let source = browser.model.source
        browser.editor.seek(to: 0)
        let view = TimecodeView(source: source).background(Color(nsColor: .windowBackgroundColor))
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        panel.title = TimecodeView.title
        panel.isReleasedWhenClosed = false
        panel.setContentSize(.init(width: 590, height: 287))
        defer { panel.close() }
        await Task.yield()
        func controls() -> [InterfaceShortcuts.Action] {
            panel.contentView?.layoutSubtreeIfNeeded()
            return InterfaceShortcuts().controls(in: panel)
        }
        let actions = Set(controls().map(\.target))
        #expect(TimecodeView.targets.isSubset(of: actions), "\(TimecodeView.targets.subtracting(actions).map(\.title))")
        for id in ["save", "forward", "start", "forward", "finish"] {
            let control = try #require(controls().first {
                ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › picture." + id + " — Activate") == true
            })
            try #require(control.enabled && control.perform())
            await Task.yield()
        }
        #expect(browser.editor.selection == 320..<640)
        #expect(browser.editor.programmeClock?.rate == .pal)
        try captureQualityWindow(panel, name: "timecode", appearance: .aqua)
        panel.setContentSize(.init(width: 810, height: 340))
        try captureQualityWindow(panel, name: "timecode-dark", appearance: .darkAqua)
    }
}

extension AnalysisBrowserInterfaceTests {
    @Test func macroRehearsalRunsTheActualCommandsWithoutPublishingAudioOrMarks() async throws {
        let browser = try Browser()
        defer { browser.close() }
        let editor = browser.editor
        let source = editor.clip.sampleIdentity
        let selection = editor.selection
        let macro = EditMacro(name: "Review speech", script: "Range 100 200\nGain -5\nInvert")
        let scope = try #require(macro.snapshot(in: browser.model))
        let run = MacroRehearsal(macro: macro, snapshot: scope)
        run.start()
        await run.task?.value
        #expect(run.log.contains("Selection · 100–200"))
        #expect(editor.clip.sampleIdentity == source && editor.selection == selection)
        try inspectEditSheet(MacroReviewView(preview: run), "macro-rehearsal", 510, 465)
        let failed = MacroRehearsal(macro: EditMacro(name: "Test", script: "All\nInvert\nChain Absent"), snapshot: scope)
        failed.start()
        await failed.task?.value
        #expect(failed.log.last?.contains("Absent") == true)
        #expect(editor.clip.sampleIdentity == source && editor.selection == selection)
        let cancelled = MacroRehearsal(macro: macro, snapshot: scope)
        cancelled.start()
        cancelled.stop()
        await cancelled.task?.value
        #expect(cancelled.log.last?.contains("Stopped") == true)
        #expect(editor.clip.sampleIdentity == source && browser.model.stagedEdits.entries.isEmpty)
    }
}
