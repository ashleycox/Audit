import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct BatchSplitRetryTests {
    @Test func retryKeepsLastRunSettingsAndExportsOnlyTheFailedRecording() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appending(path: "Good.wav")
        let short = folder.appending(path: "Short.wav")
        try await writeRecording(good, frames: 16)
        // Two frames cannot be split into the requested three nonempty pieces. That deterministic failure
        // leaves a second input which succeeds and must be excluded from retry.
        try await writeRecording(short, frames: 2)
        let setup = BatchSplitSetup(job: ToolWork(), announce: { _ in })
        let document = SoundDocument()
        setup.job.document = document
        defer { ActivityLedger.shared.clear(ActivityLedger.shared.entries(for: document)); document.close() }
        let locale = Locale(identifier: "en_GB")
        let options = BatchSplitPreset.Options(criterion: .pieceCount(3), silence: .init(searchSeconds: 1.25),
                                               naming: .init(folderSuffix: "Sections", piecePrefix: "Section"))
        setup.addFiles([good, short])
        setup.start(in: folder, options: options, trash: false)
        #expect(!setup.canRetryFailedFiles)
        let split = try #require(setup.job.operation)
        await split.value
        #expect(setup.report?.completed.map(\.file) == [good])
        #expect(setup.report?.failures.map(\.file) == [short])

        let activity = try #require(ActivityLedger.shared.entries(for: document).first)
        #expect(activity.state == .attention && activity.canRetry)
        #expect(activity.outputs == setup.report?.completed.map(\.folder))
        #expect(activity.destination == folder && activity.completed == 2)
        setup.trashOriginals = true
        #expect(setup.canRetryFailedFiles)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            BatchSplitAudioView(job: setup.job, setup: setup).environment(\.locale, locale)
        ))
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.title = BatchSplitShortcuts.scope
        window.isReleasedWhenClosed = false
        defer { setup.close(); window.close() }
        window.setContentSize(.init(width: 480, height: 500))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "batch-split-retry-results-light", appearance: .aqua, includesTitlebar: true)
        let target = ShortcutTarget(kind: "control", context: BatchSplitShortcuts.scope,
                                    name: "batchSplit.retryFailed", action: "Activate")
        #expect(BatchSplitShortcuts.targets.contains(target))
        let retryFailed = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        try #require(retryFailed.perform())
        #expect(setup.inputs == [short])
        #expect(setup.selectedInput == short)
        #expect(setup.options(locale: locale) == options)
        #expect(!setup.trashOriginals && !setup.showingResults && !setup.showingPreview)

        try await writeRecording(short, frames: 16)
        let retryOptions = try #require(setup.options(locale: locale))
        setup.start(in: folder, options: retryOptions, trash: setup.trashOriginals)
        let retry = try #require(setup.job.operation)
        await retry.value
        #expect(setup.report?.completed.map(\.file) == [short])
        #expect(!setup.canRetryFailedFiles)
        let outputFolders = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("Sections") }
        #expect(Set(outputFolders) == ["Good Sections", "Short Sections"])
        #expect(FileManager.default.fileExists(atPath: short.path) && !window.isVisible)
    }

    @Test func retryExcludesSavedOutputsWithTrashIssuesAndUnattemptedInputs() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let completed = folder.appending(path: "Completed.wav")
        let failed = folder.appending(path: "Failed.wav")
        let unattempted = folder.appending(path: "Unattempted.wav")
        let setup = BatchSplitSetup(job: ToolWork(), announce: { _ in })
        setup.addFiles([completed, failed, unattempted])
        let options = BatchSplitPreset.Options(criterion: .pieceCount(2), silence: nil, naming: .init())
        setup.start(in: folder.appending(path: "Unavailable"), options: options, trash: false)
        let split = try #require(setup.job.operation)
        await split.value
        setup.finish(.init(
            completed: [.init(file: completed, folder: folder.appending(path: "Completed Parts"), pieceCount: 2)],
            failures: [.init(file: completed, message: "The original stayed in place."),
                       .init(file: failed, message: "The output could not be written.")],
            cancelled: true
        ))

        #expect(setup.canRetryFailedFiles)
        setup.retryFailedFiles(locale: Locale(identifier: "en_GB"))
        #expect(setup.inputs == [failed])
    }

    @Test func retryPreviewKeepsManualCutsOnlyForUnchangedRecordings() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "First.wav")
        let second = folder.appending(path: "Second.wav")
        try await writeRecording(first, frames: 16)
        try await writeRecording(second, frames: 16)
        let setup = BatchSplitSetup(job: ToolWork(), announce: { _ in })
        let options = BatchSplitPreset.Options(criterion: .pieceCount(2), silence: nil, naming: .init())
        setup.addFiles([first, second])
        let draft = try await BatchSplit.preview(inputs: setup.inputs, criterion: options.criterion)
        let preview = try draft.movingCut(1, for: first, toFrame: 5).movingCut(1, for: second, toFrame: 6)
        setup.start(in: folder.appending(path: "Unavailable"), options: options, trash: false, preview: preview)
        let split = try #require(setup.job.operation)
        await split.value

        try await writeRecording(second, frames: 20)
        setup.retryFailedFiles(locale: Locale(identifier: "en_GB"))
        let check = try #require(setup.job.operation)
        await check.value
        #expect(setup.showingPreview && !setup.showingResults)
        let retried = try #require(setup.preview)
        #expect(retried.entries[0].plan?[0].upperBound == 5)
        #expect(retried.entries[1].plan?[0].upperBound == 10)
        #expect(retried.clearedAdjustments == [second])
        #expect(!setup.trashOriginals)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @concurrent private func writeRecording(_ file: URL, frames: Int) async throws {
        let clip = try AudioClip.silence(frames: frames, sampleRate: 48_000, channels: 1)
        try AudioFiles.write(clip, to: file)
    }
}
