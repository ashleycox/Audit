import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct AnalysisWorkflowTests {
    @MainActor private struct Fixture {
        let document = SoundDocument()
        let editor: EditorSession
        let model: AnalysisWorkspace
        let preview = SilentPlayback()
        let defaults: UserDefaults
        let domain = UUID().uuidString
        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let source = try AudioClip(samples: [[Float](repeating: 0.125, count: 8000)], sampleRate: 8000)
            editor = EditorSession(clip: source, displayName: "Interview", speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
            document.waveform = editor
            document.displayName = "Interview"
            model = AnalysisWorkspace(document: document, defaults: defaults, transport: preview)
        }
        func populate() {
            model.editCaptions([
                .init(kind: .transcript, range: 160..<1600, text: "First take.", confidence: 0.95,
                      words: [.init(text: "First", range: 160..<700, confidence: 0.95), .init(text: "take.", range: 730..<1600, confidence: 0.92)]),
                .init(kind: .transcript, range: 4000..<7200, text: "Keep the second take.", confidence: 0.89,
                      words: [.init(text: "Keep", range: 4000..<4800, confidence: 0.9), .init(text: "the", range: 4800..<5120, confidence: 0.8),
                              .init(text: "second", range: 5120..<6200, confidence: 0.9), .init(text: "take.", range: 6400..<7200, confidence: 0.88)])
            ])
        }
        func close() { model.cancel(); model.stopPreview(); document.close(); defaults.removePersistentDomain(forName: domain) }
    }

    @Test func transcriptPhraseCanBeHeardAndBracketedWithoutMovingWhileBrowsing() async throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        f.editor.select(30..<120)
        f.model.kind = .word; f.model.query = "second take"
        let row = try #require(f.model.selected)
        #expect(row.range == 5120..<7200)
        #expect(f.editor.selection == 30..<120)
        // Audition through the browser before placing either bracket. Playback during review must leave the
        // editor's position and original selection unchanged until an explicit placement.
        f.model.audition(row.range)
        await f.model.waitForOperation()
        #expect(f.preview.isRunning)
        #expect(f.editor.position == 0 && f.editor.selection == 30..<120)
        f.model.place(.both)
        #expect(f.editor.selection == row.range)
        f.model.addCues([row, row])
        #expect(f.editor.clip.cuePoints == [.init(frame: 5120, name: "second take")])
    }

    @Test func markingAFindingAcrossTheOtherBracketUsesDocumentBoundaries() throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        f.model.query = "second"
        f.model.kind = .word
        f.editor.select(40..<80)
        f.model.place(.start)
        #expect(f.editor.selection == 5120..<8000)
        f.model.query = "First"
        f.model.place(.finish)
        #expect(f.editor.selection == 0..<700)
        #expect(f.editor.position == 0)
    }

    @Test func audioEditsMoveOnlySurvivingFindingsAndUndoRestoresTheCorrection() throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        let original = f.editor.clip
        let trimmed = original.sliced(2000..<8000)
        f.editor.change(to: trimmed, playhead: 0, selected: 0..<100, name: "Trim")
        f.model.synchronize()
        #expect(f.model.results.captions.count == 1)
        #expect(f.model.results.captions.first?.range == 2000..<5200)
        f.editor.change(to: original, playhead: 0, selected: 0..<100, name: "Restore")
        f.model.synchronize()
        #expect(f.model.results.captions.count == 2)
        var changed = f.model.results.captions
        changed[0].correct("Opening take.")
        f.model.editCaptions(changed)
        #expect(f.model.results.captions[0].words.isEmpty)
        #expect(f.model.results.rows.contains { $0.title == "Opening take." })
    }

    @Test func recordingQualityKeepsTheOverloadWarningOnlyAtTheUnchangedClip() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        let document = TimelineDocument()
        defer { document.close(); defaults.removePersistentDomain(forName: domain) }
        let samples = Array(repeating: Float(1.125), count: 16)
        let audio = try AudioClip(samples: [samples, samples], sampleRate: 8_000)
        let asset = UUID()
        let first = TimelineRegion(asset: asset, name: "First", start: 0, source: 0..<16)
        let second = TimelineRegion(asset: asset, name: "Repeat", start: 32, source: 0..<16)
        let track = TimelineTrack(name: "Voice", regions: [first, second], format: .stereo)
        session.load(.init(sampleRate: audio.sampleRate, tracks: [track], assets: [asset: audio]))
        document.attach(session)
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: SilentPlayback())
        func overloadPositions() -> Set<Range<Int>> { Set(model.results.rows.filter { $0.kind == .overload }.map(\.range)) }

        model.run(.quality)
        await model.waitForOperation()
        try #require(overloadPositions() == [0..<16, 32..<48])
        var changed = first
        changed.gainDB = -12
        try #require(session.applyClipEdit(changed, replacing: first, on: track.id))
        model.synchronize()
        #expect(overloadPositions() == [32..<48])
    }

    @Test func analysisArchiveRejectsDifferentSamplesWithMatchingLengthAndRate() async throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await AnalysisArchive.save(f.model.results, for: f.editor.clip, to: url)
        let restored = try await AnalysisArchive.load(url, for: f.editor.clip)
        #expect(restored.captions == f.model.results.captions)
        let other = try AudioClip.silence(frames: 8000, sampleRate: 8000, channels: 1)
        await #expect(throws: (any Error).self) { try await AnalysisArchive.load(url, for: other) }
    }

    @Test func loudestPassageUsesWindowEnergyInTheRequestedRange() async throws {
        let samples = Array(repeating: Float(0.1), count: 1000) + Array(repeating: Float(0.6), count: 400)
        let clip = try AudioClip(samples: [samples], sampleRate: 1000)
        let row = try await PassageLoudness.strongest(clip, range: 200..<1400)
        #expect(row.range == 1000..<1400)
    }

    @Test func projectCuesSurviveReopeningAndMoveWithWholeProjectRipple() throws {
        let f = try Fixture(); defer { f.close() }
        let id = UUID(), clip = f.editor.clip
        var track = TimelineTrack(name: "Voice")
        track.regions = [.init(asset: id, name: "Take", start: 0, source: 0..<clip.frameCount)]
        var project = TimelineProject(sampleRate: clip.sampleRate, tracks: [track], assets: [id:clip])
        project.projectCues = [.init(frame: 3200, name: "Answer")]
        try project.delete(100..<900, in: [track.id], closeGap: true)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(project, to: url)
        #expect(try TimelineArchive.read(from: url).mixCues == [.init(frame: 2400, name: "Answer")])
    }

    @Test func findingMenuValidationHonoursEmptyAndBusyDocuments() throws {
        let f = try Fixture(); defer { f.close() }
        #expect(AnalysisWindows.can(.browseAnalysis, document: f.document))
        #expect(!AnalysisWindows.can(.selectFinding, document: f.document))
        let model = AnalysisWindows.model(f.document)
        model.editCaptions([.init(kind: .transcript, range: 100..<300, text: "Speech", confidence: nil)])
        #expect(AnalysisWindows.perform(.selectFinding, document: f.document))
        #expect(f.editor.selection == 100..<300)
        f.editor.documentAllowsEdits = { false }
        #expect(!AnalysisWindows.perform(.selectFinding, document: f.document))
        #expect(!AnalysisWindows.can(.browseAnalysis, document: f.document))
        f.editor.documentAllowsEdits = { true }
        f.editor.change(to: .empty, playhead: 0, selected: 0..<0, name: "Empty")
        #expect(!AnalysisWindows.can(.browseAnalysis, document: f.document))
    }

    @Test func silencingTranscriptAudioAndUndoPreserveSurroundingSamplesAndWordFocus() throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        let undo = UndoManager()
        undo.groupsByEvent = false; f.editor.undoManager = undo
        f.model.kind = .word; f.model.query = "second"
        let id = try #require(f.model.selectedID)
        f.model.rebuildList()
        #expect(f.model.selectedID == id)
        undo.beginUndoGrouping()
        // Apply the edit through the selected transcript finding while a native undo group is open. Muting
        // keeps document length, so the fixture can compare the exact samples around the phrase before and
        // after undo.
        f.model.editAudio(.mute)
        undo.endUndoGrouping()
        #expect(f.editor.clip.frameCount == 8000)
        #expect(f.editor.clip.interleaved(5119..<5121) == [0.125, 0])
        #expect(f.editor.clip.interleaved(6199..<6201) == [0, 0.125])
        // Keep the timed words on both sides of the missing word in
        // separate captions. The muted interval must be absent from search.
        let remaining = f.model.results.captions
        #expect(remaining.map(\.text) == ["First take.", "Keep the", "take."])
        #expect(remaining.map(\.range) == [160..<1600, 4000..<5120, 6400..<7200])
        #expect(remaining.flatMap(\.words).map(\.text) == ["First", "take.", "Keep", "the", "take."])
        #expect(f.model.visible.isEmpty)
        undo.undo()
        f.model.synchronize()
        #expect(f.editor.clip.interleaved(5119..<5121) == [0.125, 0.125])
        #expect(f.model.results.captions.map(\.text) == ["First take.", "Keep the second take."])
        #expect(f.model.selected?.range == 5120..<6200)
        #expect(f.model.selected?.id == id)
    }

    @Test func recordingImportsSurviveBusyFinishAndUndoableCaptionCorrections() throws {
        let f = try Fixture(); defer { f.close() }
        f.editor.documentAllowsEdits = { false }
        let row = AudioLandmark(kind: .transcript, range: 42..<419, text: "Before", sourceLabel: "Microphone")
        AnalysisWindows.importRecording([row], waveform: f.editor)
        AnalysisWindows.importRecording([row], waveform: f.editor)
        f.editor.documentAllowsEdits = { true }
        let state = AnalysisWindows.model(f.document)
        #expect(state.results.captions.count == 1)
        var edited = row; edited.correct("After")
        state.editCaptions([edited])
        state.undoAnalysis()
        #expect(state.selected?.title == "Before")
        state.redoAnalysis()
        #expect(state.selected?.title == "After")
    }

    @Test func overlappingNamedMicrophonesResumeTheFirstTurnAtTheCorrectFrame() {
        let a = UUID(), b = UUID()
        let captions = [AudioLandmark(kind: .transcript, range: 10..<90, text: "First", sourceLabel: "Host", sourceTrack: a),
                        AudioLandmark(kind: .transcript, range: 25..<50, text: "Second", sourceLabel: "Guest", sourceTrack: b)]
        let turns = TranscriptTurns.findings(in: captions)
        #expect(turns.map(\.range) == [10..<25, 25..<50, 50..<90])
        #expect(turns.map(\.trackID) == [a, nil, a])
        #expect(turns[1].title == "Guest + Host")
    }

    @Test func repeatedTakesRetainSourceAndReportSeparateOccurrences() async throws {
        let a = UUID(), b = UUID()
        let rows = [AudioLandmark(kind: .transcript, range: 30..<340, text: "Keep this take.", sourceLabel: "Presenter", sourceTrack: a),
                    AudioLandmark(kind: .transcript, range: 450..<930, text: "Keep this take.", sourceLabel: "Guest", sourceTrack: b)]
        let found = try await RepeatedTakes.find(in: rows, range: 0..<1000)
        #expect(found.map(\.range) == rows.map(\.range))
        #expect(found.map(\.trackID) == [a, b])
        #expect(found[1].detail.contains("2 of 2"))
    }

    @Test func aRepeatedLongSentenceProducesOneWholePassagePerTake() async throws {
        let text = "The morning train is waiting at the station for passengers to arrive"
        let rows = [AudioLandmark(kind: .transcript, range: 10..<300, text: text),
                    AudioLandmark(kind: .transcript, range: 700..<990, text: text)]
        let found = try await RepeatedTakes.find(in: rows, range: 0..<1000)
        #expect(found.map(\.title) == [text, text])
        #expect(found.map(\.range) == [10..<300, 700..<990])
    }

    @Test func boundFindingCommandsUseTheDocumentMenuAndKeepTheOtherBracket() throws {
        let f = try Fixture(); defer { f.close() }
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 420, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let controller = NSWindowController(window: window)
        f.document.addWindowController(controller)
        let store = ShortcutStore(defaults: f.defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { window })
        menus.install()
        let state = AnalysisWindows.model(f.document)
        state.editCaptions([.init(kind: .transcript, range: 42..<419, text: "Line")])
        f.editor.select(0..<600)
        try store.assign(.init("9", [.command, .option]), to: .setStartAtFinding)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "9", charactersIgnoringModifiers: "9", isARepeat: false, keyCode: 25))
        #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: window, performCommand: menus.performShortcut))
        #expect(f.editor.selection == 42..<600)
        let analysis = try #require(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu)
        menus.menuNeedsUpdate(analysis)
        let submenu = try #require(analysis.item(withTitle: "Findings")?.submenu)
        let item = try #require(submenu.item(withTitle: EditorCommand.setFinishAtFinding.title))
        try #require(item.isEnabled && menus.validateMenuItem(item))
        submenu.performActionForItem(at: submenu.index(of: item))
        #expect(f.editor.selection == 42..<419)
        f.editor.documentAllowsEdits = { false }
        #expect(!menus.performShortcut(.setStartAtFinding))
    }

    @Test func measurementArchiveRestoresTheAccessibleGraph() async throws {
        let f = try Fixture(); defer { f.close() }
        f.model.run(.quality); await f.model.waitForOperation()
        let original = try #require(f.model.results.quality)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await AnalysisArchive.save(f.model.results, for: f.editor.clip, to: url)
        let restored = try #require(try await AnalysisArchive.load(url, for: f.editor.clip).quality)
        #expect(restored.findings == original.findings)
        #expect(restored.envelope.map(\.range) == original.envelope.map(\.range))
    }

    @Test(.enabled("Requires the local Apple Intelligence system model") { AnalysisLanguage.available })
    func systemModelProposesMeasuredCommandAndGroundsChapterTimes() async throws {
        let proposed = try await AnalysisLanguage.interpret("Find the loudest passage on the left channel.")
        #expect(proposed == .loudest(0))
        let excerpts = [AnalysisFinding(kind: .transcript, range: 12..<100, title: "First, we discuss the price of tickets and how to buy a weekly pass."),
                        AnalysisFinding(kind: .transcript, range: 201..<499, title: "Now we turn to a new topic: how the railway repairs its trains overnight.")]
        // Treat generated chapter text as a proposal but require its range and supporting details to come
        // from a supplied excerpt. This keeps model output grounded in the document times.
        let chapters = try await AnalysisLanguage.chapters(in: excerpts)
        #expect(!chapters.isEmpty)
        #expect(chapters.allSatisfy { chapter in excerpts.contains { $0.title == chapter.detail && $0.range == chapter.range } })
    }

    @Test func analysisBrowserAndSettingsRenderOffscreen() async throws {
        let f = try Fixture(); defer { f.close() }; f.populate()
        f.editor.seek(to: 4000)
        f.model.run(.quality)
        await f.model.waitForOperation()
        f.model.kind = .transcript
        for name in ["findings", "captions", "measurements", "playback", "commands", "settings"] {
            let controller: NSViewController
            if let tab = AnalysisTab.allCases.first(where: { $0.rawValue.lowercased() == name }) {
                f.model.tab = tab
                controller = ShortcutSurface.hosting(AnalysisBrowser(model: f.model))
            } else {
                controller = ShortcutSurface.hosting(AnalysisSettings().defaultAppStorage(f.defaults))
            }
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            for (appearance, width, height) in [(NSAppearance.Name.darkAqua, 580, 460), (.aqua, 740, 620), (.darkAqua, 1200, 860)] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(.init(width: width, height: height))
                let content = try #require(window.contentView)
                content.layoutSubtreeIfNeeded()
                let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: rep)
                let data = try #require(rep.representation(using: .png, properties: [:]))
                #expect(data.count > 2000)
                if let output = ProcessInfo.processInfo.environment["AUDIT_ANALYSIS_PREVIEWS"] {
                    try data.write(to: URL(filePath: output).appending(path: "\(name)-\(width).png"))
                }
            }
        }
    }
}

extension AnalysisWorkflowTests {
    @Test func namedRecipeRestoresThresholdsAndKeepsPreviousMeasurementsInterpretable() async throws {
        let f = try Fixture()
        defer { f.close() }
        let defaults = f.defaults
        defaults.set(-18.0, forKey: "analysis.target")
        defaults.set(0.6, forKey: "analysis.tolerance")
        defaults.set(2.5, forKey: "analysis.loudnessWindow")
        defaults.set(10, forKey: "analysis.overloadMinimumFrames")
        defaults.set(false, forKey: AnalysisRecipe.key(.measurement))
        defaults.set(AnalysisRecipe.Order.category.rawValue, forKey: "analysis.order")
        let dialogue = SavedAnalysisRecipe(name: "Dialogue", value: AnalysisRecipe(defaults))
        let data = try JSONEncoder().encode([dialogue])
        defaults.set(data, forKey: SavedAnalysisRecipe.key)
        defaults.set(dialogue.name, forKey: SavedAnalysisRecipe.selectedKey)
        let recipe = try #require(SavedAnalysisRecipe.decode(data).first)
        #expect(recipe == dialogue)
        f.editor.select(1_000..<6_000)
        f.model.markedOnly = true
        f.model.run(.quality)
        await f.model.waitForOperation()
        let first = try #require(f.model.results.runs.first)
        #expect(first.recipeName == "Dialogue" && first.range == 1_000..<6_000 && first.recipe == recipe.value)
        #expect(!f.model.results.rows.contains { $0.kind == .measurement })
        defaults.set(-25.0, forKey: "analysis.target")
        defaults.set(true, forKey: AnalysisRecipe.key(.measurement))
        f.editor.select(0..<100)
        f.model.repeatRun(first, marked: false)
        await f.model.waitForOperation()
        let run = try #require(f.model.results.runs.last)
        #expect(run.changedRecipe && run.recipe.target == -25 && run.recipeName == "Dialogue (modified)")
        #expect(run.range == first.range && run.id != first.id)
        #expect(run.count > 0 && run.rows == Set(f.model.results.rows.map(\.id)))
        #expect(f.model.results.runs.first?.recipe.target == -18)
        #expect(run.recipe.targetReading(-25.5).contains("Within tolerance"))
        #expect(run.recipe.targetReading(-26.5).contains("below target"))
        recipe.value.apply(to: defaults)
        #expect(AnalysisRecipe(defaults) == recipe.value)
    }

    @Test func measuredRangeCanBeSelectedOnlyWhenItsAudioSurvives() async throws {
        let f = try Fixture()
        defer { f.close() }
        let original = f.editor.clip
        f.editor.select(3_000..<6_000)
        f.model.markedOnly = true
        f.model.run(.quality)
        await f.model.waitForOperation()
        let current = try #require(f.model.results.runs.last)
        #expect(current.state(on: f.model.source.revision) == .current)
        f.editor.change(to: original.sliced(2_000..<8_000), playhead: 0, selected: 0..<100, name: "Trim")
        f.model.synchronize()
        let moved = try #require(f.model.results.runs.last)
        #expect(moved.state(on: f.model.source.revision) == .historical && moved.mapped == 1_000..<4_000)
        f.model.selectRun(moved)
        #expect(f.editor.selection == 1_000..<4_000)
        f.editor.change(to: original.sliced(4_000..<8_000), playhead: 0, selected: 0..<100, name: "Trim")
        f.model.synchronize()
        let damaged = try #require(f.model.results.runs.last)
        #expect(damaged.state(on: f.model.source.revision) == .changed)
        #expect(!f.model.canReturn(to: damaged) && !f.model.canRepeat(damaged, marked: false))
        #expect(f.model.canRepeat(damaged, marked: true))
        f.editor.change(to: original, playhead: 0, selected: 0..<100, name: "Restore")
        f.model.synchronize()
        #expect(f.model.results.runs.last?.state(on: f.model.source.revision) == .current)
    }

    @Test func privacyDisablesAutomaticHistoryWhileExplicitArchivesStillRestoreLoudness() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.defaults.set(false, forKey: "privacy.keepAnalysis")
        f.model.run(.loudness)
        await f.model.waitForOperation()
        let run = try #require(f.model.results.runs.first)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        f.model.archive(to: url, saving: true)
        await f.model.waitForOperation()
        f.model.channel = 0
        f.model.synchronize()
        f.model.channel = nil
        f.model.synchronize()
        #expect(f.model.results.runs.isEmpty && f.model.loudnessReport == nil)
        f.model.archive(to: url, saving: false)
        await f.model.waitForOperation()
        #expect(f.model.results.runs.first?.id == run.id)
        #expect(f.model.loudnessReport?.range == 0..<8_000)
    }

    @Test func analysisRecipeAndRunDetailsAppearAtBothSizes() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.model.run(.quality)
        await f.model.waitForOperation()
        let run = try #require(f.model.results.runs.first)
        f.model.run(.loudness)
        await f.model.waitForOperation()
        f.model.tab = .measurements
        let settings = Form { AnalysisRecipeSettings() }.formStyle(.grouped).defaultAppStorage(f.defaults)
        let windows = [
            ("analysis-recipes", NSWindow(contentViewController: ShortcutSurface.hosting(settings))),
            ("analysis-runs", NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisRunView(model: f.model, initial: run.id)))),
            ("analysis-measurements", NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: f.model))))
        ]
        for (name, window) in windows {
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.title = name == "analysis-runs" ? "Analysis Runs" : "Audio Analysis"
            window.setContentSize(.init(width: 580, height: 490))
            try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
            window.setContentSize(.init(width: 730, height: name == "analysis-recipes" ? 900 : 620))
            try captureQualityWindow(window, name: name, appearance: .aqua)
            if name == "analysis-runs" {
                window.contentView?.layoutSubtreeIfNeeded()
                let button = try #require(InterfaceShortcuts().controls(in: window).first {
                    AnalysisRunView.targets.contains($0.target) && $0.target.title.contains("Select Passage")
                })
                #expect(button.perform())
                #expect(f.editor.selection == run.range)
            }
        }
    }
}

extension AnalysisWorkflowTests {
    @Test func fiftyMixedFindingsKeepTheirIdentityThroughReviewFilteringAndUndo() throws {
        let f = try Fixture()
        defer { f.close() }
        let rows = (0..<50).map { i in
            AudioLandmark(kind: i.isMultiple(of: 2) ? .sound : .transcript, range: i * 100..<(i * 100 + 80), text: "Take \(i)")
        }
        f.model.editCaptions(rows)
        f.model.kind = .sound
        f.model.reviewFilter = .toReview
        f.model.query = "Take"
        #expect(f.model.pendingCount == 25)
        f.model.setReview(.keep, for: rows[0].id)
        #expect(f.model.selectedID == rows[2].id)
        f.model.skipFinding()
        #expect(f.model.selectedID == rows[4].id && f.model.pendingCount == 24)
        f.model.setReview(.dismissed, for: rows[4].id)
        #expect(f.model.selectedID == rows[6].id && f.model.pendingCount == 23)
        f.model.clearFindingFilters()
        f.model.undoAnalysis()
        #expect(f.model.kind == .sound && f.model.reviewFilter == .toReview && f.model.query == "Take")
        #expect(f.model.selectedID == rows[4].id && f.model.pendingCount == 24)
        f.model.redoAnalysis()
        #expect(f.model.reviewStatus(of: rows[4].id) == .dismissed)
        f.model.kind = .sound
        f.model.query = "Take"
        f.model.reviewFilter = .toReview
        for _ in 0..<23 {
            let selected = try #require(f.model.selectedID)
            f.model.setReview(.keep, for: selected)
        }
        #expect(f.model.pendingCount == 0 && f.model.visible.isEmpty)
        #expect(f.model.status.contains("No unresolved findings in this filter"))
        f.model.reviewFilter = .dismissed
        #expect(f.model.selectedID == rows[4].id)
        f.model.setReview(.toReview, for: rows[4].id)
        f.model.clearFindingFilters()
        #expect(f.model.pendingCount == 26 && f.model.visible.count == 50)
        #expect(f.editor.clip.frameCount == 8_000)
    }

    @Test func findingReviewControlsUseTheVisibleSelectionAndRespectDisabledStates() throws {
        let f = try Fixture()
        defer { f.close() }
        f.populate()
        f.model.kind = .transcript
        f.model.reviewFilter = .toReview
        let first = try #require(f.model.selectedID)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: f.model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Audio Analysis"
        window.setContentSize(.init(width: 580, height: 460))
        func action(_ title: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let controls = InterfaceShortcuts().controls(in: window)
            return try #require(controls.first {
                AnalysisFindingsView.shortcutTargets.contains($0.target) &&
                    ShortcutTarget(id: $0.target.id)?.title.contains(" › analysis." + title + " — Activate") == true
            })
        }
        try captureQualityWindow(window, name: "analysis-finding-review-dark", appearance: .darkAqua)
        #expect(try !action("revisit").perform())
        #expect(try action("accept").perform())
        #expect(f.model.pendingCount == 1 && f.model.selectedID != first)
        #expect(try action("undoDecision").perform())
        #expect(f.model.selectedID == first)
        window.setContentSize(.init(width: 790, height: 590))
        try captureQualityWindow(window, name: "analysis-finding-review", appearance: .aqua)
        #expect(try action("dismiss").perform())
        #expect(f.model.reviewStatus(of: first) == .dismissed)
    }
}

extension AnalysisWorkflowTests {
    @Test func loudestPassageShowsItsOriginAndAReviewQueue() async throws {
        let f = try Fixture()
        defer { f.close() }
        f.model.method = .strongest
        f.model.run(.strongest)
        await f.model.waitForOperation()
        let row = try #require(f.model.selected)
        #expect(f.model.displayedRun?.rows.contains(row.id) == true)
        #expect(!f.model.canSkipFinding)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: f.model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 770, height: 550))
        try captureQualityWindow(window, name: "analysis", appearance: .aqua)
        window.setContentSize(.init(width: 580, height: 460))
        try captureQualityWindow(window, name: "analysis-dark", appearance: .darkAqua)
    }
}

@MainActor struct DocumentActivityTests {
    @Test func identicalTitlesDoNotConfuseDocumentsAndCancellationWaitsForPublication() throws {
        let first = SoundDocument(), second = SoundDocument()
        defer { first.close(); second.close() }
        first.displayName = "Interview"
        second.displayName = "Interview"
        let ledger = ActivityLedger(), filter = ActivityFilter()
        let file = URL(filePath: "/Private/Interview.wav")
        var stops = 0, retries = 0
        let a = ledger.begin(.export, "Interview", document: first, destination: file, total: 1) { stops += 1 }
        let b = ledger.begin(.batch, "Interview", document: second, destination: file, total: 3)
        let scan = ledger.begin(.scan, "Scan Plug-ins")
        filter.focus(first)
        a.cancel()
        a.cancel()
        #expect(stops == 1 && a.state == .stopping && b.state == .running)
        #expect(filter.visible(ledger).map(\.id) == [a.id])
        b.update(file.path, completed: 2)
        b.failed(ToolFailure.problem("Private interview failed at " + file.path), outputs: [file],
                 recovery: "Retry Interview") { retries += 1; return true }
        #expect(b.state == .failed && b.outputs == [file] && b.count == "2 of 3")
        #expect(!b.diagnostic().contains("Private") && !b.diagnostic().contains("Interview"))
        #expect(b.diagnostic(includingDetails: true).contains(file.path))
        #expect(b.diagnostic().contains("Published outputs 1"))
        filter.focus(second)
        filter.results = .issues
        #expect(filter.visible(ledger).map(\.id) == [b.id])
        b.retry()
        b.retry()
        #expect(retries == 1 && !b.canRetry)
        ledger.clear(ledger.entries)
        #expect(ledger.entries.map(\.id) == [scan.id, a.id])
        // A completed rename wins the race with cancellation. The result is
        // visible and a late completion cannot retract that publication.
        a.finish(.completed, "Saved.", outputs: [file])
        a.failed(CancellationError())
        #expect(a.state == .completed && a.stopRequested && a.outputs == [file])
        filter.scope = .app
        filter.results = .running
        #expect(filter.visible(ledger).map(\.id) == [scan.id])
    }

    @Test func toolCancellationDoesNotMaskAPartialFailureInAnotherWindow() async throws {
        let first = SoundDocument(), second = SoundDocument()
        defer { first.close(); second.close() }
        let ledger = ActivityLedger.shared
        let one = ToolWork(), two = ToolWork()
        one.document = first
        two.document = second
        let output = URL(filePath: "/Example/First.wav")
        defer {
            ledger.clear(ledger.entries(for: first))
            ledger.clear(ledger.entries(for: second))
        }
        one.run(count: 3) { _ in try Task.checkCancellation() }
        two.run(count: 2) { work in
            work.outputs = [.init(text: "First.wav", file: output)]
            work.completed = 1
            work.activity = "Second.wav"
            throw ToolFailure.problem("Could not save the second recording.")
        }
        let a = try #require(ledger.entries(for: first).first)
        let b = try #require(ledger.entries(for: second).first)
        a.cancel()
        #expect(a.state == .stopping && b.state == .running)
        await one.operation?.value
        await two.operation?.value
        #expect(a.state == .cancelled && a.outputs.isEmpty && !one.running)
        #expect(b.state == .failed && b.outputs == [output] && b.completed == 1)
        #expect(b.stage == "Second.wav" && !two.running)
        two.run(count: 1) { work in
            work.outputs = [.init(text: "First.wav", file: output)]
            work.needsReview("The file is saved. Verification stopped.")
        }
        await two.operation?.value
        let verification = try #require(ledger.entries(for: second).first)
        #expect(verification.state == .attention && verification.outputs == [output])
    }

    @Test func savePublishesOnlyOnSuccessAndForwardsAppKitCancellation() throws {
        let document = SoundDocument(), ledger = ActivityLedger()
        defer { document.close() }
        let url = URL(filePath: "/Example/audit-demo.wav")
        var outcomes: [Error?] = []
        let save = ledger.saving(document, to: url, operation: .saveOperation) { outcomes.append($0) }
        let row = try #require(ledger.entries.first)
        #expect(row.state == .running && row.outputs.isEmpty && !row.canCancel)
        save(CocoaError(.userCancelled))
        #expect(row.state == .cancelled && row.outputs.isEmpty)
        let saveAs = ledger.saving(document, to: url, operation: .saveAsOperation) { outcomes.append($0) }
        saveAs(nil)
        #expect(ledger.entries.first?.outputs == [url])
        let autosave = ledger.saving(document, to: url, operation: .autosaveElsewhereOperation) { outcomes.append($0) }
        autosave(nil)
        #expect(ledger.entries.count == 2 && outcomes.count == 3)
        #expect((outcomes[0] as? CocoaError)?.code == .userCancelled && outcomes[1] == nil)
    }

    @Test func importFailureKeepsTheProjectUnchangedAndRetryReadsTheRestoredFile() async throws {
        let document = TimelineDocument(), ledger = ActivityLedger.shared
        let domain = UUID().uuidString, file = FileManager.default.temporaryDirectory.appending(path: domain + ".wav")
        let defaults = try #require(UserDefaults(suiteName: domain))
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        defer {
            ledger.clear(ledger.entries(for: document))
            document.close()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: file)
        }
        document.attach(session)
        session.importFiles([file], at: 12)
        await session.operation?.value
        let issue = try #require(ledger.entries(for: document).first)
        #expect(issue.state == .failed && issue.canRetry && session.project.assets.isEmpty)
        let rate = session.rate
        try await Task.detached {
            let audio = try AudioClip(samples: [[Float](repeating: 0.125, count: 400)], sampleRate: rate)
            try AudioFiles.write(audio, to: file, encoding: .wave)
        }.value
        issue.retry()
        await session.operation?.value
        let retry = try #require(ledger.entries(for: document).first)
        #expect(retry.state == .completed && retry.completed == 1 && !issue.canRetry)
        #expect(session.project.assets.count == 1 && session.project.assets.first?.value.frameCount == 400)
        #expect(session.selection == 12..<412)
    }

    @Test func activityWindowShowsPartialResultsAndRunsOnlyEnabledActions() throws {
        let document = SoundDocument(), ledger = ActivityLedger(), filter = ActivityFilter()
        document.displayName = "audit-demo.wav"
        defer { document.close() }
        let folder = URL(filePath: "/Example/Exports")
        var stopped = false, retried = false
        let scan = ledger.begin(.scan, "Scan Plug-ins")
        scan.finish(.completed, "All plug-ins available.")
        let running = ledger.begin(.analysis, "Transcribe Selected Tracks", document: document, total: 4) { stopped = true }
        running.update("Transcribing Studio microphone…", completed: 2)
        let issue = ledger.begin(.batch, "Batch Processing", document: document, destination: folder, total: 3)
        issue.update("Writing Episode 2.wav", completed: 1)
        issue.finish(.attention, "The second source file is unavailable.",
                     outputs: [folder.appending(path: "Episode 1.wav")],
                     recovery: "Locate the missing recording, then check the remaining inputs.", retryTitle: "Check Remaining") {
            retried = true
            return true
        }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(ActivityView(ledger: ledger, filter: filter)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Activity"
        window.setContentSize(.init(width: 650, height: 470))
        func action(_ title: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let controls = InterfaceShortcuts().controls(in: window)
            return try #require(controls.first {
                ActivityView.targets.contains($0.target) &&
                    ShortcutTarget(id: $0.target.id)?.title.contains(" › activity." + title + " — Activate") == true
            })
        }
        try captureQualityWindow(window, name: "activity-minimum", appearance: .aqua)
        #expect(try !action("cancel").perform())
        window.setContentSize(.init(width: 730, height: 550))
        try captureQualityWindow(window, name: "activity", appearance: .aqua)
        #expect(try action("retry").perform())
        #expect(retried && !stopped)
        filter.focus(document)
        filter.results = .running
        window.setContentSize(.init(width: 820, height: 580))
        try captureQualityWindow(window, name: "activity-dark", appearance: .darkAqua)
        #expect(try !action("retry").perform())
        #expect(try action("cancel").perform())
        #expect(stopped && running.state == .stopping)
    }
}

extension AnalysisWorkflowTests {
    @Test func activityRetriesAFailedAnalysisInTheOriginalRange() async throws {
        let f = try Fixture()
        let ledger = ActivityLedger.shared
        defer { ledger.clear(ledger.entries(for: f.document)); f.close() }
        f.model.run(.takes, bounds: 130..<7300)
        await f.model.waitForOperation()
        let issue = try #require(ledger.entries(for: f.document).first)
        #expect(issue.state == .failed && issue.canRetry)
        #expect(issue.message.contains("Transcribe"))
        f.populate()
        f.editor.select(200..<300)
        issue.retry()
        await f.model.waitForOperation()
        #expect(ledger.entries(for: f.document).first?.state == .completed)
        #expect(f.model.results.runs.last?.range == 130..<7300)
    }
}

extension AnalysisWorkflowTests {
    @Test func addingTheDisplayedFindingsMakesOneUndoableEditAndPreservesNames() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        fixture.populate()
        let undo = UndoManager()
        undo.groupsByEvent = false
        fixture.editor.undoManager = undo
        fixture.model.kind = .word
        fixture.model.query = "second"
        let matches = fixture.model.visible
        let row = try #require(matches.first)
        undo.beginUndoGrouping()
        fixture.model.addCues(matches)
        undo.endUndoGrouping()
        #expect(fixture.editor.cues == [row.range.lowerBound])
        #expect(undo.undoActionName == "Add Analysis Markers")
        fixture.model.query = ""
        let existing = fixture.editor.clip.cuePoints
        let original = try #require(existing.first)
        undo.beginUndoGrouping()
        fixture.model.addCues(fixture.model.visible)
        undo.endUndoGrouping()
        #expect(fixture.editor.cues.count > 1 && fixture.editor.clip.cuePoints.contains(original))
        undo.undo()
        #expect(fixture.editor.clip.cuePoints == existing)
        undo.undo()
        #expect(fixture.editor.cues.isEmpty)
    }
}

extension DocumentActivityTests {
    @Test func finishedActivityReviewProtectsRecoveryAndTasksFinishingDuringTheDecision() {
        let ledger = ActivityLedger()
        let saved = ledger.begin(.save, "Save")
        saved.finish(.completed)
        let later = ledger.begin(.analysis, "Analysis")
        #expect(!FinishedActivities(ledger.entries).needsReview)
        let failed = ledger.begin(.export, "Export")
        failed.finish(.failed, "No space", recovery: "Try another folder.")
        let decision = FinishedActivities(ledger.entries)
        #expect(decision.needsReview)
        later.finish(.completed)
        ledger.clear(decision.rows)
        #expect(ledger.entries.map(\.id) == [later.id])
    }

    @Test func aSuccessfulTaskCanBeClearedWithoutASecondDecision() throws {
        let ledger = ActivityLedger()
        let row = ledger.begin(.tool, "Measure")
        row.finish(.completed)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(ActivityView(ledger: ledger, filter: ActivityFilter())))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Activity"
        window.setContentSize(.init(width: 650, height: 470))
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: "Activity", name: "activity.clear", action: "Activate")
        let clear = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        #expect(clear.perform() && ledger.entries.isEmpty)
        #expect(window.attachedSheet == nil)
    }
}
