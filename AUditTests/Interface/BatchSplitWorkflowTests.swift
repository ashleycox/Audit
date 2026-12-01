import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct BatchSplitWorkflowTests {
    @Test func splitButtonCreatesThirtyPiecesPerFileAndKeepsOriginalsByDefault() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let destination = folder.appending(path: "Output", directoryHint: .isDirectory)
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }

        let files = try await writeRecordings(to: folder)
        let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
        try manager.createDirectory(at: nested, withIntermediateDirectories: false)
        // Place a valid recording inside a nested directory to confirm folder scan selects only recordings
        // directly in the chosen folder.
        try manager.copyItem(at: files[0], to: nested.appending(path: "Nested Recording.wav"))
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        setup.addFolder(folder)
        let scan = try #require(job.operation)
        await scan.value
        #expect(Set(setup.inputs.map(\.standardizedFileURL)) == Set(files.map(\.standardizedFileURL)))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            BatchSplitAudioView(job: job, setup: setup, chooseOutputFolder: { $0(destination) })
        ))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 580, height: 520))
        window.contentView?.layoutSubtreeIfNeeded()

        let target = ShortcutTarget(kind: "control", context: BatchSplitShortcuts.scope, name: "batchSplit.start", action: "Activate")
        let start = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        try #require(start.perform())
        let operation = try #require(job.operation)
        await operation.value

        let report = try #require(setup.report)
        #expect(report.failures.isEmpty)
        #expect(report.completed.map(\.pieceCount) == [30, 30])
        #expect(report.completed.allSatisfy { !$0.originalTrashed })
        #expect(setup.summary == "2 files split.")
        for result in report.completed {
            #expect(manager.fileExists(atPath: result.file.path))
            let parts = try manager.contentsOfDirectory(at: result.folder, includingPropertiesForKeys: nil)
            #expect(parts.count == 30)
        }
        #expect(!window.isVisible)
    }

    @Test func previewAuditionsAndExportsTheManuallyMovedCut() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let destination = folder.appending(path: "Output", directoryHint: .isDirectory)
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appending(path: "Interview.wav")
        let samples = try await writeRecordingWithQuietGap(to: source)

        let job = ToolWork()
        let player = SilentPlayback()
        player.didStart = { [weak player] in player?.isRunning = false }
        let setup = BatchSplitSetup(job: job, announce: { _ in }, player: player)
        setup.count = "2"
        setup.snapToSilence = true
        setup.searchSeconds = "1"
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            BatchSplitAudioView(job: job, setup: setup, chooseOutputFolder: { $0(destination) })
        ))
        window.isReleasedWhenClosed = false
        defer { setup.close(); window.close() }
        window.setContentSize(.init(width: 580, height: 520))

        let router = InterfaceShortcuts()
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: BatchSplitShortcuts.scope, name: "batchSplit." + name, action: "Activate")
            return try #require(router.controls(in: window).first { $0.target == target })
        }

        #expect(try !action("preview").perform())
        setup.addFiles([source])
        try #require(action("preview").perform())
        let preview = try #require(job.operation)
        await preview.value
        let plan = try #require(setup.selectedPreviewEntry?.plan)
        try #require(plan.count == 2 && plan[0].upperBound == 34_700)

        _ = try action("moveCut")
        let cut = try #require(setup.cutAdjustment)
        let move = BatchSplitMoveCutView(cut: cut, cancel: {}) { try setup.moveCut(cut, to: $0) }
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(move.background(Color(nsColor: .windowBackgroundColor))))
        sheet.styleMask = [.titled]
        sheet.setContentSize(.init(width: 420, height: 220))
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        func moveAction(_ name: String, verb: String) throws -> InterfaceShortcuts.Action {
            sheet.contentView?.layoutSubtreeIfNeeded()
            let target = ShortcutTarget(kind: "control", context: BatchSplitShortcuts.moveCutScope,
                                        name: "batchSplit." + name, action: verb)
            return try #require(router.controls(in: sheet).first { $0.target == target })
        }
        #expect(try !moveAction("applyMove", verb: "Activate").perform())
        try #require(moveAction("cutPosition", verb: "Focus").perform())
        let editor = try #require(sheet.firstResponder as? NSTextView)
        editor.insertText("33200", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        try #require(moveAction("applyMove", verb: "Activate").perform())
        #expect(setup.cutAdjustment?.frame == 33_200)

        try #require(action("listen").perform())
        let audition = try #require(setup.auditionTask)
        await audition.value
        #expect(setup.listeningError == nil)
        #expect(player.start == 0 && player.finish == 32_000)
        #expect(player.clip.samples(channel: 0, in: 0..<player.clip.frameCount) == Array(samples[17_200..<49_200]))

        try #require(action("start").perform())
        let exporting = try #require(job.operation)
        await exporting.value
        let report = try #require(setup.report)
        let exported = try #require(report.completed.first)
        #expect(report.failures.isEmpty && exported.pieceCount == 2)
        #expect(try await frames(in: exported.folder.appending(path: "Part 001.wav")) == 33_200)
        #expect(manager.fileExists(atPath: source.path) && !window.isVisible && !sheet.isVisible)
    }

    @concurrent private func writeRecordingWithQuietGap(to url: URL) async throws -> [Float] {
        var samples = [Float](repeating: 0.25, count: 64_000)
        samples.replaceSubrange(34_500..<35_300, with: repeatElement(0, count: 800))
        let clip = try AudioClip(samples: [samples], sampleRate: 8_000)
        try AudioFiles.write(clip, to: url)
        return samples
    }

    @concurrent private func frames(in url: URL) async throws -> Int {
        try AudioFiles.read(url).frameCount
    }

    @concurrent private func writeRecordings(to folder: URL) async throws -> [URL] {
        let first = folder.appending(path: "First.wav")
        let second = folder.appending(path: "Second.flac")
        let clip = try AudioClip(samples: [Array(repeating: 0.25, count: 91)], sampleRate: 48_000)
        try AudioFiles.write(clip, to: first)
        try AudioFiles.write(clip, to: second)
        return [first, second]
    }
}
