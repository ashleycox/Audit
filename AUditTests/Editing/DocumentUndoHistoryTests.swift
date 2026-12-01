import AppKit
import Testing
@testable import AUdit

@MainActor struct DocumentUndoHistoryTests {
    @MainActor private struct WaveformFixture {
        let directory: URL
        let url: URL
        let document: SoundDocument
        let editor: EditorSession
        let manager: UndoManager
        let defaults: UserDefaults
        let preferenceSuite: String

        var history: DocumentUndoHistory { document.undoHistory }

        init() throws {
            let preferenceSuite = UUID().uuidString
            self.preferenceSuite = preferenceSuite
            let defaults = try #require(UserDefaults(suiteName: preferenceSuite))
            self.defaults = defaults
            directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            url = directory.appending(path: "History.wav")
            let clip = try AudioClip(samples: [[0.125, 0.25, 0.5, -0.25]], sampleRate: 48_000)
            try AudioFiles.write(clip, to: url, encoding: .wave)
            let document = try SoundDocument(contentsOf: url, ofType: "com.microsoft.waveform-audio")
            document.makeWaveformEditor = { clip, name in
                EditorSession(clip: clip, displayName: name,
                              speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                              defaults: defaults)
            }
            document.makeWindowControllers()
            self.document = document
            editor = try #require(document.session)
            manager = try #require(document.undoManager)
            manager.groupsByEvent = false
        }

        func close() {
            document.close()
            defaults.removePersistentDomain(forName: preferenceSuite)
            try? FileManager.default.removeItem(at: directory)
        }

        func group(_ edit: () -> Void) {
            manager.beginUndoGrouping()
            edit()
            manager.endUndoGrouping()
        }
    }

    @Test func historyRestoresSeveralWaveformEditsAndKeepsNativeRedo() throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        let editor = fixture.editor
        let history = fixture.history
        let initial = try #require(history.currentID)
        editor.select(1..<4)
        fixture.group { editor.perform(.trim) }
        editor.select(1..<2)
        fixture.group { editor.perform(.deleteSelection) }
        let latest = try #require(history.currentID)

        #expect(history.entries.map(\.name) == ["Starting State", "Trim", "Delete"])
        // Both edits are independent native undo groups. Restoring the starting ID should traverse that undo
        // path, leaving the newer edits available through native redo.
        #expect(fixture.manager.undoCount == 2)
        #expect(history.restore(initial))
        #expect(editor.clip.interleaved(0..<4) == [0.125, 0.25, 0.5, -0.25])
        #expect(editor.selection == 1..<4)
        #expect(fixture.manager.redoCount == 2)
        #expect(!fixture.document.isDocumentEdited)
        #expect(history.restore(latest))
        #expect(editor.clip.interleaved(0..<2) == [0.25, -0.25])
        #expect(editor.selection == 1..<1)
        #expect(fixture.document.isDocumentEdited)
    }

    @Test func nestedGroupsProduceOneRowThatFollowsNativeUndoAndRedo() throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        let history = fixture.history
        let initial = try #require(history.currentID)

        fixture.manager.beginUndoGrouping()
        fixture.editor.editCue(at: 1, to: 1, name: "Start")
        fixture.group { fixture.editor.editCue(at: 3, to: 3, name: "Finish") }
        #expect(history.entries.count == 1)
        #expect(!history.canRestore)
        fixture.manager.endUndoGrouping()

        let group = try #require(history.currentID)
        #expect(history.entries.map(\.name) == ["Starting State", "Set Marker"])
        fixture.editor.perform(.undo)
        #expect(history.currentID == initial)
        #expect(fixture.editor.clip.cuePoints.isEmpty)
        fixture.editor.perform(.redo)
        #expect(history.currentID == group)
        #expect(fixture.editor.clip.cuePoints.map(\.name) == ["Start", "Finish"])
    }

    @Test func aNewEditAfterRestoringDropsTheNativeRedoPath() throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        let history = fixture.history

        fixture.group { fixture.editor.editCue(at: 1, to: 1, name: "First") }
        let first = try #require(history.currentID)
        fixture.group { fixture.editor.editCue(at: 3, to: 3, name: "Old future") }
        let oldFuture = try #require(history.currentID)
        try #require(history.restore(first))
        fixture.group { fixture.editor.editCue(at: 2, to: 2, name: "New future") }

        #expect(!history.entries.contains { $0.id == oldFuture })
        #expect(!history.restore(oldFuture))
        #expect(fixture.manager.redoCount == 0)
        #expect(fixture.editor.clip.cuePoints.map(\.name) == ["First", "New future"])
    }

    @Test func undoLimitsDropUnreachableVersions() throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        // Limit native undo to one step, then create two independent edits. The history browser must stop
        // offering versions that AppKit can no longer restore.
        fixture.manager.levelsOfUndo = 1
        let history = fixture.history
        let initial = try #require(history.currentID)

        fixture.group { fixture.editor.editCue(at: 1, to: 1, name: "First") }
        let first = try #require(history.currentID)
        fixture.group { fixture.editor.editCue(at: 3, to: 3, name: "Second") }

        #expect(fixture.manager.undoCount == 1)
        #expect(history.entries.count == 2)
        #expect(history.entries.first?.id == first)
        #expect(!history.restore(initial))
        #expect(history.restore(first))
        #expect(fixture.editor.clip.cuePoints.map(\.name) == ["First"])
    }

    @Test func savingMarksTheVersionWrittenToTheDocument() async throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        let history = fixture.history
        let initial = try #require(history.currentID)
        #expect(history.savedID == initial)

        fixture.group { fixture.editor.editCue(at: 1, to: 1, name: "Saved cue") }
        let saved = try #require(history.currentID)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            fixture.document.save(to: fixture.url, ofType: "com.microsoft.waveform-audio", for: .saveOperation) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }

        #expect(history.savedID == saved)
        try #require(history.restore(initial))
        #expect(history.savedID == saved)
    }

    @Test func restoringAcrossTheFirstTrackEditChangesTheSameDocumentEditor() throws {
        let fixture = try WaveformFixture()
        defer { fixture.close() }
        let history = fixture.history
        let window = try #require(fixture.document.windowControllers.first?.window)
        fixture.editor.select(1..<3)
        fixture.group { fixture.editor.perform(.trim) }
        let waveform = try #require(history.currentID)
        fixture.group { fixture.document.performTrackCommand(.addMonoTrack) }
        let project = try #require(history.currentID)
        let timeline = try #require(fixture.document.timelineSession)
        #expect(timeline.project.tracks.count == 2)

        #expect(history.restore(waveform))
        #expect(fixture.document.session === fixture.editor)
        #expect(history.restore(project))
        #expect(fixture.document.timelineSession === timeline)
        #expect(timeline.project.tracks.count == 2)
        #expect(fixture.document.windowControllers.first?.window === window)
    }

    @Test func aTimelineCaptureKeepsItsSelectionInTheHistoryPreview() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let timeline = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                       defaults: defaults)
        let document = TimelineDocument()
        document.attach(timeline)
        defer { document.close() }
        let manager = try #require(document.undoManager)
        manager.groupsByEvent = false
        let audio = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Take", start: 10, source: 0..<2)
        let track = TimelineTrack(name: "Speech", regions: [region])
        let project = TimelineProject(tracks: [track], assets: [asset: audio])

        try #require(timeline.commitCapture(project, action: "Record Tracks", selecting: 10..<12))
        let entry = try #require(document.undoHistory.entries.last)
        guard case .timeline(let snapshot, let position, let selection) = entry.snapshot else {
            Issue.record("The history entry does not contain a project snapshot.")
            return
        }
        #expect(snapshot.assets[asset]?.interleaved(0..<2) == [0.25, 0.5])
        #expect(position == 10 && selection == 10..<12)
    }
}
