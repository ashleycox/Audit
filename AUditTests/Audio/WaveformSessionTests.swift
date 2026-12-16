import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct WaveformSessionTests {
    @Test func reopensTheReviewAndTheNativeRedoBranchWithoutChangingTheFile() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "audit-demo.wav")
        let sessions = folder.appending(path: "Sessions", directoryHint: .isDirectory)
        let clip = try AudioClip(samples: [[0, 0.25, 0.5, 0.25, 0, -0.25, -0.5, -0.25]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: file, encoding: .wave)
        let bytes = try Data(contentsOf: file)
        let document = try SoundDocument(contentsOf: file, ofType: "com.microsoft.waveform-audio")
        document.makeWindowControllers()
        defer { document.close() }
        let editor = try #require(document.session)
        let undo = try #require(document.undoManager)
        undo.groupsByEvent = false
        editor.select(2..<6)
        undo.beginUndoGrouping()
        editor.perform(.deleteSelection)
        undo.endUndoGrouping()
        #expect(WaveformSession(document: document, editor: editor) == nil)
        undo.undo()
        editor.seek(to: 4)
        editor.select(2..<6)
        editor.setVisibleRange(1..<7)
        let review = AnalysisWindows.model(document)
        review.collectMarkedAudio(.stageMarkedGain)
        let id = try #require(review.stagedEdits.selectedID)
        review.stagedEdits.entries[0].included = false
        let session = try #require(WaveformSession(document: document, editor: editor))
        try await session.write(for: file, source: OriginalAudioFile(file), folder: sessions)
        #expect(try Data(contentsOf: file) == bytes)
        let other = try SoundDocument(contentsOf: file, ofType: "com.microsoft.waveform-audio")
        other.makeWindowControllers()
        defer { other.close() }
        let reopened = try #require(other.session)
        let restored = try #require(try WaveformSession.read(for: file, audio: reopened.clip, folder: sessions))
        restored.install(in: other, editor: reopened)
        #expect(reopened.position == 4 && reopened.selection == 2..<6 && reopened.visibleRange == 1..<7)
        #expect(!other.isDocumentEdited)
        let list = AnalysisWindows.model(other).stagedEdits
        #expect(list.selectedID == id && list.entries.first?.included == false)
        #expect(list.entries.first?.revision == reopened.clip.sampleIdentity)
        #expect(other.undoHistory.canRestore)
        other.undoManager?.redo()
        #expect(reopened.clip.frameCount == 4)
        other.undoManager?.undo()
        #expect(reopened.clip.interleaved(0..<8) == editor.clip.interleaved(0..<8))
        try bytes.write(to: file, options: .atomic)
        #expect(try WaveformSession.read(for: file, audio: reopened.clip, folder: sessions) == nil)
        try await WaveformSession.clear(in: sessions)
        #expect(!FileManager.default.fileExists(atPath: sessions.path))
    }

    private final class CloseReply: NSObject {
        let result: CheckedContinuation<Bool, Never>
        init(_ result: CheckedContinuation<Bool, Never>) { self.result = result }
        @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
            result.resume(returning: shouldClose)
        }
    }

    @Test func closingASavedDocumentRestoresEditsOnBothSidesOfTheSave() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "audit-demo.wav")
        let folder = directory.appending(path: "Sessions", directoryHint: .isDirectory)
        let type = "com.microsoft.waveform-audio"
        let input = try AudioClip(samples: [[0, 0.125, 0.25, 0.5, 0.25, 0, -0.25, -0.5]], sampleRate: 48000)
        try AudioFiles.write(input, to: file, encoding: .wave)
        func open() throws -> SoundDocument {
            let document = SoundDocument(sessionLocation: { folder })
            document.fileURL = file
            document.fileType = type
            try document.read(from: file, ofType: type)
            document.makeWindowControllers()
            document.confirmAudioReplacement = { _, _, _, _, _, _ in false }
            document.closeAfterSessionFailure = { error in Issue.record(error); return false }
            return document
        }
        let first = try open()
        defer { first.close() }
        let editor = try #require(first.session)
        let undo = try #require(first.undoManager)
        undo.groupsByEvent = false
        func removeFrame() {
            editor.select(1..<2)
            undo.beginUndoGrouping()
            editor.perform(.deleteSelection)
            undo.endUndoGrouping()
        }
        removeFrame()
        removeFrame()
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            first.save(to: file, ofType: type, for: .saveOperation) { error in
                if let error { reply.resume(throwing: error) } else { reply.resume() }
            }
        }
        let saved = try Data(contentsOf: file)
        removeFrame()
        undo.undo()
        try #require(!first.isDocumentEdited)
        let allowed = await withCheckedContinuation { reply in
            first.canClose(withDelegate: CloseReply(reply),
                           shouldClose: #selector(CloseReply.document(_:shouldClose:contextInfo:)), contextInfo: nil)
        }
        try #require(allowed)
        #expect(try Data(contentsOf: file) == saved)
        let second = try open()
        defer { second.close() }
        let restored = try #require(second.session)
        let stack = try #require(second.undoManager)
        try #require(!second.isDocumentEdited && stack.canUndo && stack.canRedo)
        #expect(restored.clip.frameCount == 6)
        stack.undo()
        #expect(restored.clip.frameCount == 7 && second.isDocumentEdited)
        stack.undo()
        #expect(restored.clip.interleaved(0..<8) == input.interleaved(0..<8))
        stack.redo()
        stack.redo()
        #expect(!second.isDocumentEdited)
        stack.redo()
        #expect(restored.clip.frameCount == 5 && second.isDocumentEdited)
    }

    @Test func storageControlsAreAssignable() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(StorageSettings(defaults: defaults)
            .defaultAppStorage(defaults).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor)).transaction { $0.disablesAnimations = true }))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        for (width, height, appearance) in [(600, 780, NSAppearance.Name.aqua), (540, 540, .darkAqua)] {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.contentView?.displayIfNeeded()
            let actions = InterfaceShortcuts().controls(in: panel).map(\.target)
            #expect(actions.contains { $0.title.contains("Remember waveform sessions") })
            #expect(actions.contains { $0.title.contains("Manage Saved Sessions") })
            try captureQualityWindow(panel, name: "sessions-\(width)", appearance: appearance)
        }
    }
}

extension WaveformSessionTests {
    @Test func reviewKeepsOpenReplacedAndUnselectedSessionsAndRackOriginals() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sessions = folder.appending(path: "Sessions", directoryHint: .isDirectory)
        let racks = folder.appending(path: "Racks", directoryHint: .isDirectory)
        let a = folder.appending(path: "audit-demo.wav")
        let b = folder.appending(path: "audit-interview.wav")
        let clip = try AudioClip(samples: [[0, 0.25, 0.5, 0.25, 0, -0.25, -0.5, -0.25]], sampleRate: 48_000)
        for file in [a, b] { try AudioFiles.write(clip, to: file, encoding: .wave) }
        let document = try SoundDocument(contentsOf: a, ofType: "com.microsoft.waveform-audio")
        document.makeWindowControllers()
        defer { document.close() }
        let editor = try #require(document.session)
        editor.seek(to: 4)
        let session = try #require(WaveformSession(document: document, editor: editor))
        for file in [a, b] { try await session.write(for: file, source: OriginalAudioFile(file), folder: sessions) }
        try await WaveformSession.saveRack(RackSnapshot(plan: RackPlan(), dry: clip), for: b, folder: racks)
        let list = try await WaveformSession.inventory(open: [b], sessions: sessions, racks: racks)
        #expect(list.count == 3 && list.allSatisfy { $0.bytes > 0 })
        let first = try #require(list.first { $0.name == a.lastPathComponent && $0.protection == nil })
        #expect(list.filter { $0.protection != nil }.count == 2)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(
            SavedSessionsView(sessions: sessions, racks: racks, inventory: list)))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 620, height: 380))
        try captureQualityWindow(panel, name: "sessions-review", appearance: .aqua)
        let trash: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        for item in list {
            await #expect(throws: (any Error).self) {
                try await WaveformSession.discard([item], open: [a], sessions: sessions, moveToTrash: trash)
            }
        }
        try await session.write(for: a, source: OriginalAudioFile(a), folder: sessions)
        await #expect(throws: (any Error).self) {
            try await WaveformSession.discard([first], open: [], sessions: sessions, moveToTrash: trash)
        }
        let current = try await WaveformSession.inventory(open: [], sessions: sessions, racks: racks)
        let replacement = try #require(current.first { $0.id == first.id })
        try await WaveformSession.discard([replacement], open: [], sessions: sessions, moveToTrash: trash)
        let left = try await WaveformSession.inventory(open: [], sessions: sessions, racks: racks)
        #expect(left.count == 2 && left.allSatisfy { $0.name == b.lastPathComponent })
        #expect(FileManager.default.fileExists(atPath: a.path))
    }
}

extension WaveformSessionTests {
    @Test func staleDecisionsRemainIdentifiableAfterReopeningWithAndWithoutTheirSourceVersion() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "audit-demo.wav")
        let clip = try AudioClip(samples: [[0, 0.25, 0.5, 0.25, 0, -0.25, -0.5, -0.25]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: file, encoding: .wave)
        let document = try SoundDocument(contentsOf: file, ofType: "com.microsoft.waveform-audio")
        document.makeWindowControllers()
        defer { document.close() }
        let editor = try #require(document.session)
        let manager = try #require(document.undoManager)
        manager.groupsByEvent = false
        editor.select(1..<4)
        manager.beginUndoGrouping()
        editor.perform(.mute)
        manager.endUndoGrouping()
        let model = AnalysisWindows.model(document)
        editor.select(1..<4)
        model.collectMarkedAudio(.stageMarkedCut)
        editor.select(3..<6)
        model.collectMarkedAudio(.stageMarkedGain)
        try #require(model.stagedEdits.entries.count == 2)
        // Simulate a decision whose source has already left the undo stack.
        model.stagedEdits.entries[1].revision = UUID()
        manager.undo()
        let archive = try #require(WaveformSession(document: document, editor: editor))
        try await archive.write(for: file, source: OriginalAudioFile(file), folder: folder)
        let restored = try #require(try WaveformSession.read(for: file, audio: editor.clip, folder: folder))
        #expect(restored.decisions.map(\.id) == model.stagedEdits.entries.map(\.id))
        #expect(restored.decisions.allSatisfy { $0.revision != editor.clip.sampleIdentity })
        #expect(restored.decisions.first?.revision == restored.states.last?.audio.sampleIdentity)
        var checked = try restored.decisions.map { try $0.rechecked(in: editor.clip) }
        #expect(checked.allSatisfy { !$0.included && $0.revision == editor.clip.sampleIdentity })
        #expect(StagedEdit.conflict(in: checked) != nil)
        checked[0].included = true
        let result = try await StagedEditRender.build(.waveform(editor.clip), applying: checked)
        #expect(result.duration == 5)
    }
}
