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
        window.setContentSize(.init(width: 640, height: 440))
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
