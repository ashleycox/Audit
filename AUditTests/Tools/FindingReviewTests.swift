import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct FindingReviewTests {
    @Test func completingTheSelectedFindingAdvancesWithinTheFilteredQueue() throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        model.reviewFilter = .toReview
        // Select the middle item in the To Review filter. Completing it should remove only that item, advance
        // to the following finding, and leave the document's edit brackets alone.
        model.selectedID = fixture.rows[1].id
        fixture.editor.seek(to: 250)
        fixture.editor.select(190..<580)

        try #require(AnalysisWindows.perform(.markFindingRepaired, document: fixture.document))

        #expect(model.visible.map(\.id) == [fixture.rows[0].id, fixture.rows[2].id])
        #expect(model.selectedID == fixture.rows[2].id)
        #expect(model.reviewStatus(of: fixture.rows[1].id) == .repaired)
        #expect(fixture.editor.selection == 190..<580 && fixture.editor.position == 250)
    }

    @Test func changingAReviewStateCanBeUndoneAndRedone() throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        let id = fixture.rows[0].id
        model.setReview(.keep, for: id)
        model.undoAnalysis()
        #expect(model.reviewStatus(of: id) == .toReview)
        model.redoAnalysis()
        #expect(model.reviewStatus(of: id) == .keep)
    }

    @Test func reviewStateFollowsSurvivingFindingAfterRippleEdit() throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        let id = fixture.rows[2].id
        model.setReview(.keep, for: id)
        let before = fixture.editor.clip
        let gap = try AudioClip.silence(frames: 0, sampleRate: before.sampleRate, channels: before.channelCount)
        fixture.editor.change(to: try before.replacing(0..<50, with: gap), playhead: 0, selected: 0..<0, name: "Cut")

        model.synchronize()
        model.reviewFilter = .keep

        #expect(model.visible.map(\.range) == [550..<700])
        #expect(model.visible.first?.id == id)
    }

    @Test func changedWordsDoNotInheritTheReviewStateOfTheirOldCaption() throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        var edited = AudioLandmark(kind: .transcript, range: 100..<150, text: "old",
                                   words: [.init(text: "old", range: 100..<150, confidence: nil)])
        let stable = AudioLandmark(kind: .transcript, range: 500..<550, text: "same",
                                  words: [.init(text: "same", range: 500..<550, confidence: nil)])
        model.editCaptions([edited, stable])
        model.kind = .word
        let first = try #require(model.visible.first)
        let second = try #require(model.visible.last)
        model.setReview(.repaired, for: first.id)
        model.setReview(.keep, for: second.id)

        edited.text = "new"
        edited.words[0].text = "new"
        model.editCaptions([edited, stable])

        #expect(model.visible.first?.title == "new")
        #expect(model.reviewStatus(of: first.id) == .toReview)
        #expect(model.reviewStatus(of: second.id) == .keep)
    }

    @Test func projectLaneRoutesFindingsToTheirTrackAndMixToAudibleTracks() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let asset = UUID(), dialogue = UUID(), music = UUID()
        let clip = try fixtureClip()
        let session = TimelineSession(speech: silent(defaults), defaults: defaults)
        let trackA = TimelineTrack(id: dialogue, name: "Dialogue", regions: [.init(asset: asset, name: "Dialogue", start: 0, source: 0..<clip.frameCount)])
        // Both lanes share one asset, but only the dialogue is audible. Source-scoped findings still follow
        // their own track, while a mix finding should highlight only the audible lane.
        let trackB = TimelineTrack(id: music, name: "Music", regions: [.init(asset: asset, name: "Music", start: 0, source: 0..<clip.frameCount)], muted: true)
        session.load(.init(sampleRate: clip.sampleRate, tracks: [trackA, trackB], assets: [asset: clip]))
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        let model = AnalysisWindows.model(document)
        let spoken = AudioLandmark(kind: .sound, range: 100..<200, text: "Click", sourceTrack: dialogue)
        let mixed = AudioLandmark(kind: .sound, range: 400..<500, text: "Mix drop")
        let muted = AudioLandmark(kind: .sound, range: 700..<800, text: "Muted source", sourceTrack: music)
        model.importRecording([spoken, mixed, muted])

        #expect(model.laneRows(for: dialogue, includesMix: true).map(\.id) == [spoken.id, mixed.id])
        #expect(model.laneRows(for: music).map(\.id) == [muted.id])
    }

    @Test func analysisArchiveReadsOlderFilesAndRoundTripsReviewStates() async throws {
        let clip = try fixtureClip()
        let finding = AnalysisFinding(kind: .dropout, range: 100..<200, title: "Dropout")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let review = FindingReviewRecord(.repaired, finding: finding, sourceTrack: nil)
        try await AnalysisArchive.save(.init(rows: [finding], reviews: [finding.id: review]), for: clip, to: file)
        let restored = try await AnalysisArchive.load(file, for: clip)
        #expect(restored.reviews == [finding.id: review])

        let data = try Data(contentsOf: file)
        var old = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "reviews")
        try JSONSerialization.data(withJSONObject: old).write(to: file)
        let older = try await AnalysisArchive.load(file, for: clip)
        #expect(older.rows == [finding] && older.reviews.isEmpty)
    }

    @Test func findingsLaneRendersReviewStatesAndCanBeShownWithoutThePane() async throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        model.setReview(.repaired, for: fixture.rows[1].id)
        model.setReview(.keep, for: fixture.rows[2].id)
        model.selectInLane(fixture.rows[2].id)
        try #require(AnalysisWindows.perform(.toggleFindingsLane, document: fixture.document))
        #expect(AnalysisWindows.findingsLaneModel(fixture.document) === model)
        #expect(!AnalysisWindows.paneIsOpen(fixture.document))

        let editor = EditorView(session: fixture.editor).defaultAppStorage(fixture.editor.defaults)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(editor))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try #require(window.contentView)
        for (label, size, appearance) in [
            ("compact-light", CGSize(width: 420, height: 320), NSAppearance.Name.aqua),
            ("wide-dark", CGSize(width: 920, height: 540), .darkAqua),
            ("high-contrast", CGSize(width: 720, height: 450), .accessibilityHighContrastAqua)
        ] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if let input = waveform(in: host),
                   let values = input.accessibilityChildren() as? [NSAccessibilityElement],
                   values.contains(where: { ($0.accessibilityValue() as? String)?.contains("peak,") == true }) { break }
                await Task.yield()
            }
            try captureQualityWindow(window, name: "finding-review-" + label, appearance: appearance)
        }
        fixture.editor.defaults.set(EditorDisplay.TextSize.extraLarge.rawValue, forKey: EditorDisplay.Key.textSize)
        fixture.editor.setCues([150, 600])
        fixture.editor.perform(.toggleSpectrogram)
        window.setContentSize(.init(width: 420, height: 320))
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if waveform(in: host)?.bounds.height ?? 0 >= 64,
               let spectrum = findSpectrum(in: host), spectrum.bounds.height >= 24,
               let reading = spectrum.accessibilityValue() as? String,
               !reading.contains("Calculating") && !reading.contains("unavailable") { break }
            await Task.yield()
        }
        #expect(waveform(in: host)?.bounds.height ?? 0 >= 64)
        #expect(findSpectrum(in: host)?.bounds.height ?? 0 >= 24)
        try captureQualityWindow(window, name: "finding-review-with-spectrogram", appearance: .darkAqua)
        #expect(!window.isVisible)
        try #require(AnalysisWindows.perform(.toggleFindingsLane, document: fixture.document))
        #expect(AnalysisWindows.findingsLaneModel(fixture.document) == nil)
    }

    @Test func stagedFindingAppliesThroughTheReviewControlAndLeavesAReceipt() async throws {
        let fixture = try source()
        defer { fixture.document.close() }
        let model = fixture.model
        let finding = fixture.rows[1]
        model.selectedID = finding.id
        try #require(AnalysisWindows.perform(.stageFindingCut, document: fixture.document))
        #expect(model.stagedEdits.entries.count == 1)
        #expect(fixture.editor.clip.frameCount == 1_000)
        let view = StagedEditsView(model: model).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(.init(width: 650, height: 520))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "review-staged-edits", appearance: .aqua)

        let target = ShortcutTarget(kind: "control", context: StagedEditsView.scope, name: "stagedEdits.apply", action: "Activate")
        let apply = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        #expect(apply.perform())
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline && model.stagedEdits.receipts.isEmpty {
            await Task.yield()
        }
        #expect(fixture.editor.clip.frameCount == 920)
        #expect(model.stagedEdits.entries.isEmpty)
        #expect(model.stagedEdits.receipts.first?.title == "Chair squeak")
        #expect(!window.isVisible)
    }

    private func waveform(in view: NSView) -> WaveformInput? {
        if let input = view as? WaveformInput, !input.overview { return input }
        return view.subviews.lazy.compactMap { self.waveform(in: $0) }.first
    }

    private func findSpectrum(in view: NSView) -> SpectrogramInput? {
        if let input = view as? SpectrogramInput { return input }
        return view.subviews.lazy.compactMap { self.findSpectrum(in: $0) }.first
    }

    private func source() throws -> (document: SoundDocument, editor: EditorSession, model: AnalysisWorkspace, rows: [AudioLandmark]) {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let editor = EditorSession(clip: try fixtureClip(), displayName: "Review Findings", speech: silent(defaults), defaults: defaults)
        let document = SoundDocument()
        document.waveform = editor
        let model = AnalysisWindows.model(document)
        let rows = [AudioLandmark(kind: .sound, range: 100..<220, text: "First noise"),
                    AudioLandmark(kind: .sound, range: 350..<430, text: "Chair squeak"),
                    AudioLandmark(kind: .sound, range: 600..<750, text: "Guest laugh")]
        model.importRecording(rows)
        return (document, editor, model, rows)
    }

    private func fixtureClip() throws -> AudioClip {
        let samples = (0..<1_000).map { Float(sin(Double($0) * 0.1) * 0.55) }
        return try AudioClip(samples: [samples], sampleRate: 8_000)
    }

    private func silent(_ defaults: UserDefaults) -> EditorSpeech {
        EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
    }
}

extension FindingReviewTests {
    @Test func manualCommandsSaveLinkedDecisionsAndTheLastSelectedRow() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let clip = try fixtureClip()
        let asset = UUID()
        let tracks = ["Host", "Guest", "Music"].map {
            TimelineTrack(name: $0, regions: [.init(asset: asset, name: $0, start: 0, source: 0..<clip.frameCount)])
        }
        var project = TimelineProject(sampleRate: clip.sampleRate, tracks: tracks, assets: [asset: clip])
        project.namedRanges = [try #require(TimelineNamedRange(name: "Breath", frames: 400..<500)),
                               try #require(TimelineNamedRange(name: "Pause", frames: 600..<650))]
        let session = TimelineSession(speech: silent(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        session.load(project)
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        session.selectedTracks = Set(tracks.prefix(2).map(\.id))
        session.selection = 100..<200
        try #require(AnalysisWindows.perform(.stageMarkedCut, document: document))
        try #require(AnalysisWindows.perform(.stageNamedGain, document: document))
        let model = AnalysisWindows.model(document)
        let list = model.stagedEdits
        try #require(list.entries.count == 3)
        list.entries[2].included = false
        list.selectedID = list.entries[1].id
        model.saveReview()
        model.checkpoint("First listen")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(session.project, to: folder)
        let saved = try TimelineArchive.read(from: folder)
        let review = try #require(saved.review)
        #expect(review.selected == list.entries[1].id)
        let restored = try review.resolved(in: saved, revision: UUID())
        #expect(restored.map(\.included) == [true, true, false])
        #expect(restored[0].tracks == session.selectedTracks)
        let candidate = try await StagedEditRender.build(.project(saved), applying: restored.filter(\.included))
        guard case .project(let edited) = candidate else { throw AudioEditError.invalidRange }
        #expect(edited.tracks.map(\.duration) == [900, 900, 1000])
        #expect(edited.tracks[0].regions.filter { $0.gainDB != 0 }.map(\.source) == [400..<500])
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            StagedEditsView(model: model).background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 650, height: 680))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "review-linked", appearance: .aqua)
        try captureQualityWindow(window, name: "review-linked-dark", appearance: .darkAqua)
        let actions = InterfaceShortcuts().controls(in: window)
        for key in ["joins", "removed", "programme", "startEarlier", "saveVersion", "restore"] {
            let target = ShortcutTarget(kind: "control", context: StagedEditsView.scope, name: "stagedEdits." + key, action: "Activate")
            #expect(actions.contains { $0.target == target }, "Missing \(key)")
        }
    }
}

extension FindingReviewTests {
    @Test func heldNudgeMovesOneFramePerEventAndOnlyPlaysOnRelease() async throws {
        let fixture = try source()
        defer { fixture.document.close() }
        fixture.editor.select(100..<200)
        try #require(AnalysisWindows.perform(.stageMarkedCut, document: fixture.document))
        let player = SilentPlayback()
        let view = StagedEditsView(model: fixture.model, player: AuditionPlayback(player))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 650, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let router = InterfaceShortcuts()
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("b", [.command, .option, .shift]), to: ReviewNudge.startLater.target)
        func handle(_ phase: NSEvent.EventType, repeated: Bool = false) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: phase, location: .zero, modifierFlags: [.command, .option, .shift],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     characters: "b", charactersIgnoringModifiers: "b",
                                                     isARepeat: repeated, keyCode: 11))
            return router.handle(event, store: store, keyWindow: window)
        }
        #expect(try handle(.keyDown))
        #expect(try handle(.keyDown, repeated: true))
        #expect(!player.isRunning)
        #expect(fixture.model.stagedEdits.entries.first?.range == 102..<200)
        #expect(try handle(.keyUp))
        let deadline = ContinuousClock.now + .seconds(3)
        while !player.isRunning && ContinuousClock.now < deadline { await Task.yield() }
        #expect(player.clip.frameCount == 902)
        #expect(fixture.editor.clip.frameCount == 1000)
    }
}

extension FindingReviewTests {
    @Test func applyingAGroupPreservesTheDeletedMediaForReopenAndUndo() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let a = UUID(), b = UUID(), audio = try fixtureClip()
        let voice = TimelineTrack(name: "Guest", regions: [
            .init(asset: a, name: "Intro", start: 0, source: 0..<100),
            .init(asset: b, name: "Retake", start: 100, source: 0..<100)
        ])
        let session = TimelineSession(speech: silent(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        session.load(TimelineProject(sampleRate: audio.sampleRate, tracks: [voice], assets: [a: audio, b: audio]))
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        session.selectedTracks = [voice.id]
        session.selection = 100..<200
        try #require(AnalysisWindows.perform(.stageMarkedCut, document: document))
        session.selection = 20..<40
        try #require(AnalysisWindows.perform(.stageMarkedGain, document: document))
        let model = AnalysisWindows.model(document)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(StagedEditsView(model: model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 650, height: 670))
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: StagedEditsView.scope, name: "stagedEdits.apply", action: "Activate")
        let apply = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        let undo = try #require(session.undoManager)
        undo.beginUndoGrouping()
        try #require(apply.perform())
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline && model.stagedEdits.receipts.isEmpty { await Task.yield() }
        undo.endUndoGrouping()
        #expect(session.duration == 100)
        #expect(session.project.assets[b] != nil)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(session.project, to: folder)
        let opened = try TimelineArchive.read(from: folder)
        let saved = try #require(opened.reviewVersions.last)
        let original = try saved.restored(in: opened)
        #expect(original.duration == 200 && original.review?.decisions.count == 2)
        #expect(original.assets[b]?.samples(channel: 0, in: 0..<100) == audio.samples(channel: 0, in: 0..<100))
        undo.undo()
        model.synchronize()
        #expect(session.duration == 200)
        #expect(model.stagedEdits.entries.count == 2)
    }
}

extension FindingReviewTests {
    @Test func reopeningTwoBatchesRebasesOnlyAffectedMicrophonesAndPreservesLaterGain() async throws {
        let clip = try fixtureClip()
        let asset = UUID()
        let tracks = ["Host", "Guest", "Music"].map {
            TimelineTrack(name: $0, regions: [.init(asset: asset, name: $0, start: 0, source: 0..<clip.frameCount)])
        }
        let project = TimelineProject(sampleRate: clip.sampleRate, tracks: tracks, assets: [asset: clip])
        var removal = StagedEdit(findingID: UUID(), title: "False start", revision: UUID(), range: 100..<200,
                                 track: tracks[0].id, target: "Both mics", channels: [], clip: nil,
                                 action: .cut, linkedTracks: [tracks[1].id], crossfade: 10)
        let moved = removal.move(.rollLater, limit: clip.frameCount)
        try #require(moved)
        #expect(removal.range == 101..<201)
        guard case .project(var first) = try await StagedEditRender.build(.project(project), applying: [removal]) else {
            throw AudioEditError.invalidRange
        }
        #expect(first.tracks.prefix(2).allSatisfy { $0.regions[0].fadeOut == 10 && $0.regions[1].fadeIn == 10 })
        try first.recordApplication(from: project, entries: [removal], selected: removal.id)
        let gains = tracks.dropFirst().map {
            StagedEdit(findingID: UUID(), title: "Quiet", revision: UUID(), range: 300..<350, track: $0.id,
                       target: $0.name, channels: [], clip: nil, action: .gain(-5))
        }
        guard case .project(var second) = try await StagedEditRender.build(.project(first), applying: gains) else {
            throw AudioEditError.invalidRange
        }
        try second.recordApplication(from: first, entries: gains, selected: gains[0].id)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(second, to: folder)
        let copy = try TimelineArchive.read(from: folder)
        let draft = try copy.reopeningEdits()
        let list = try #require(draft.review)
        var rows = try list.resolved(in: draft, revision: UUID())
        #expect(rows.map(\.range) == [101..<201, 400..<450, 300..<350])
        #expect(list.selected == gains[0].id)
        #expect(rows[0].crossfade == 10)
        rows[0].included = false
        guard case .project(let revised) = try await StagedEditRender.build(.project(draft), applying: rows) else {
            throw AudioEditError.invalidRange
        }
        #expect(revised.tracks.map(\.duration) == [1000, 1000, 1000])
        #expect(revised.tracks[1].regions.filter { $0.gainDB == -5 }.map(\.source) == [400..<450])
        #expect(revised.tracks[2].regions.filter { $0.gainDB == -5 }.map(\.source) == [300..<350])
    }

    @Test func keepEditableUsesTheWaveformDocumentAndTheSameStagedSelection() async throws {
        let fixture = try source()
        defer { fixture.document.close() }
        fixture.editor.select(100..<220)
        try #require(AnalysisWindows.perform(.stageMarkedCut, document: fixture.document))
        let row = try #require(fixture.model.stagedEdits.selectedID)
        let view = StagedEditsView(model: fixture.model).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 650, height: 702))
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        let router = InterfaceShortcuts()
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            let id = ShortcutTarget(kind: "control", context: StagedEditsView.scope, name: "stagedEdits." + name, action: "Activate")
            window.contentView?.layoutSubtreeIfNeeded()
            return try #require(router.controls(in: window).first { $0.target == id })
        }
        try captureQualityWindow(window, name: "review-waveform", appearance: .aqua)
        try captureQualityWindow(window, name: "review-waveform-dark", appearance: .darkAqua)
        try #require(try action("editable").perform())
        await Task.yield()
        let timeline = try #require(fixture.model.source.timeline)
        #expect(timeline.project.review?.selected == row)
        #expect(timeline.project.review?.decisions.first?.range == 100..<220)
        try #require(try action("rollLater").enabled)
        try captureQualityWindow(window, name: "review-join", appearance: .aqua)
        try captureQualityWindow(window, name: "review-join-dark", appearance: .darkAqua)
        try #require(try action("apply").perform())
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline && timeline.project.appliedReview == nil { await Task.yield() }
        try #require(timeline.duration == 880)
        await Task.yield()
        try captureQualityWindow(window, name: "review-reopen", appearance: .aqua)
        try captureQualityWindow(window, name: "review-reopen-dark", appearance: .darkAqua)
        try #require(try action("reopen").perform())
        #expect(timeline.duration == 1000)
        #expect(fixture.model.stagedEdits.selectedID == row)
        #expect(fixture.model.stagedEdits.entries.first?.range == 100..<220)
    }
}

extension FindingReviewTests {
    @Test func movingAPassagePreservesGapsOverlapsAndWordTiming() async throws {
        let audio = try fixtureClip()
        let asset = UUID()
        let voice = TimelineTrack(name: "Guest", regions: [
            .init(asset: asset, name: "Intro", start: 0, source: 0..<140),
            .init(asset: asset, name: "Overlap", start: 120, source: 300..<330),
            .init(asset: asset, name: "End", start: 175, source: 175..<1000)
        ])
        let room = TimelineTrack(name: "Room", regions: [.init(asset: asset, name: "Mic", start: 0, source: 0..<1000)])
        var project = TimelineProject(sampleRate: audio.sampleRate, tracks: [voice, room], assets: [asset: audio])
        project.projectCues = [.init(frame: 115, name: "Cue")]
        project.namedRanges = [try #require(TimelineNamedRange(name: "Line", frames: 100..<200))]
        let move = try TimelinePassageMove(project: project, range: 100..<200, before: 500, tracks: [voice.id, room.id])
        let after = try move.applying(to: project)
        #expect(after.duration == 1000)
        #expect(after.projectCues.first?.frame == 415)
        #expect(after.namedRanges.first?.frames == 400..<500)
        #expect(after.tracks[0].regions.filter { $0.start <= 425 && 425 < $0.end }.count == 2)
        #expect(after.tracks[0].regions.allSatisfy { !(($0.start..<$0.end).contains(460)) })
        #expect(after.tracks[1].regions.first { $0.start == 400 }?.source == 100..<200)
        let targets = Set(project.tracks.map(\.id))
        let earlier = try TimelinePassageMove(project: after, range: 400..<500, before: 100, tracks: targets)
        let restored = try earlier.applying(to: after)
        #expect(restored.projectCues == project.projectCues)
        let words = [TranscriptWord(text: "Stay", range: 50..<70), TranscriptWord(text: "Move", range: 114..<141),
                     TranscriptWord(text: "Here", range: 320..<340)]
        let caption = AudioLandmark(kind: .transcript, range: 50..<340, text: "Stay Move Here", words: words, sourceTrack: voice.id)
        let changed = AnalysisResults(captions: [caption]).relocated(move.relocated)
        #expect(changed.captions.map(\.text) == ["Stay", "Here", "Move"])
        #expect(changed.captions.map(\.range) == [50..<70, 220..<240, 414..<441])
        project.tracks[1].locked = true
        #expect(throws: TimelineFailure.self) {
            try TimelinePassageMove(project: project, range: 100..<200, before: 500, tracks: targets)
        }
    }
}

extension FindingReviewTests {
    @Test func moveFromTranscriptAndSaveTheUpdatedAnalysis() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let asset = UUID(), audio = try fixtureClip()
        let track = TimelineTrack(name: "Guest", regions: [.init(asset: asset, name: "Interview", start: 0, source: 0..<1000)], format: .mono)
        let session = TimelineSession(speech: silent(defaults), defaults: defaults, transport: SilentTimelinePlayback())
        session.load(TimelineProject(sampleRate: audio.sampleRate, tracks: [track], assets: [asset: audio]))
        let document = TimelineDocument()
        document.attach(session)
        defer { document.close() }
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: SilentPlayback())
        session.selectedTracks = [track.id]
        session.selection = 100..<200
        session.position = 700
        let caption = AudioLandmark(kind: .transcript, range: session.selection, text: "Move this", sourceTrack: track.id)
        model.editCaptions([caption])
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            ContinuousTranscript(model: model).padding().background(Color(nsColor: .windowBackgroundColor))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 548, height: 285))
        let router = InterfaceShortcuts()
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            return try #require(router.controls(in: window).first { $0.target.title.contains(name) })
        }
        let deadline = ContinuousClock.now + .seconds(12)
        while ContinuousClock.now < deadline {
            window.contentView?.layoutSubtreeIfNeeded()
            if router.controls(in: window).contains(where: { $0.target.title.contains("Use Playhead") && $0.enabled }) { break }
            await Task.yield()
        }
        try #require(try action("Use Playhead").perform())
        await Task.yield()
        try captureQualityWindow(window, name: "transcript-move", appearance: .aqua)
        try captureQualityWindow(window, name: "transcript-move-dark", appearance: .darkAqua)
        try #require(try action("Move Passage").perform())
        #expect(session.selection == 600..<700)
        #expect(model.results.captions.first?.range == 600..<700)
        model.projectAnalysis(saving: true)
        await model.waitForOperation()
        try #require(session.project.attachedAnalysis != nil, "\(model.status)")
        model.editCaptions([])
        model.projectAnalysis(saving: false)
        await model.waitForOperation()
        #expect(model.results.captions.first?.range == 600..<700, "\(model.status)")
    }
}
