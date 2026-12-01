import Foundation
import Testing
@testable import AUdit

struct BatchSplitPreviewTests {
    @Test func previewReportsPiecesEstimatedSizeAndSkippedFilesWithoutWritingOutput() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recording = try write("Recording.wav", frames: 9, in: folder)
        // The short file cannot produce three nonempty pieces. Putting it next to a valid recording exercises
        // skipped and ready entries in the same preview without starting publication.
        let short = try write("Short.wav", frames: 2, in: folder)

        let preview = try await BatchSplit.preview(inputs: [recording, short], criterion: .pieceCount(3))

        let ready = preview.entries[0]
        #expect(ready.file == recording)
        #expect(ready.plan?.count == 3)
        #expect(ready.sampleRate == 8_000)
        #expect(ready.encoding == .wave)
        #expect((ready.estimatedBytes ?? 0) >= 9 * 3)
        #expect(ready.trashEligible)
        let skipped = preview.entries[1]
        #expect(skipped.file == short)
        #expect(skipped.plan == nil && skipped.estimatedBytes == nil && !skipped.trashEligible)
        #expect(skipped.problem?.contains("fewer sample frames") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Recording.wav", "Short.wav"])
    }

    @Test func cuePreviewAuditionsTwoSecondsOnEachSideOfTheCut() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Sections.wav")
        let left = (0..<48_000).map { Float($0 % 97 - 48) / 128 }
        let right = left.map { -$0 }
        var clip = try AudioClip(samples: [left, right], sampleRate: 8_000)
        clip.cuePoints = [.init(frame: 0, name: "Intro"), .init(frame: 20_000, name: "Chapter 2"),
                          .init(frame: 47_900, name: "Outro")]
        try AudioFiles.write(clip, to: source)
        let preview = try await BatchSplit.preview(inputs: [source], criterion: .cues)
        let entry = try #require(preview.entries.first)
        #expect(entry.cutName(at: 1) == "Chapter 2")

        let audition = BatchSplit.Audition()
        let excerpt = try await audition.clip(for: entry, cut: 1)
        #expect(excerpt.sampleRate == 8_000 && excerpt.channelCount == 2)
        #expect(excerpt.frameCount == 32_000)
        #expect(excerpt.interleaved(0..<excerpt.frameCount) == clip.interleaved(4_000..<36_000))
        let finalExcerpt = try await audition.clip(for: entry, cut: 2)
        #expect(finalExcerpt.interleaved(0..<finalExcerpt.frameCount) == clip.interleaved(31_900..<48_000))
    }

    @Test func auditionUsesAnAdjustedCutEvenIfTheSourceIsAlreadyCached() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Recording.wav")
        let samples = (0..<48_000).map { Float($0 % 97 - 48) / 128 }
        let audio = try AudioClip(samples: [samples], sampleRate: 8_000)
        try AudioFiles.write(audio, to: source)
        let preview = try await BatchSplit.preview(inputs: [source], criterion: .pieceCount(2))
        let original = try #require(preview.entries.first)
        let audition = BatchSplit.Audition()
        _ = try await audition.clip(for: original, cut: 1)

        let adjusted = try preview.movingCut(1, for: source, toFrame: 22_500)
        let changed = try #require(adjusted.entries.first)
        let replay = try await audition.clip(for: changed, cut: 1)

        #expect(replay.frameCount == 32_000)
        #expect(replay.samples(channel: 0, in: 0..<replay.frameCount) == Array(samples[6_500..<38_500]))
    }

    @Test func exportedPiecesUseAdjustedFramesAndPreserveRecordedCuePositions() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Sections.wav")
        let output = folder.appending(path: "Sections Chapters", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let samples = (0..<12).map { Float($0) / 32 }
        var clip = try AudioClip(samples: [samples], sampleRate: 8_000)
        // Save real source cues before manually adjusting the cut. Publication should use the adjusted split
        // boundary while preserving the original cue labels at their rebased positions.
        clip.cuePoints = [.init(frame: 3, name: "Beginning"), .init(frame: 10, name: "End")]
        try AudioFiles.write(clip, to: source)
        let naming = BatchSplit.Naming(folderSuffix: "Chapters", piecePrefix: "Chapter")
        let preview = try await BatchSplit.preview(inputs: [source], criterion: .cues, naming: naming)
        let adjusted = try preview.movingCut(1, for: source, toFrame: 6)
        #expect(adjusted.entries.first?.cutName(at: 1) == "Beginning")
        #expect(adjusted.entries.first?.plan?[0] == 0..<6)

        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .cues, trashOriginals: true, naming: naming, preview: adjusted,
            trash: { url in try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("moved")) }
        )

        #expect(report.failures.isEmpty)
        let completed = try #require(report.completed.first)
        #expect(completed.originalTrashed)
        #expect(completed.folder.lastPathComponent == "Sections Chapters (2)")
        let parts = try FileManager.default.contentsOfDirectory(at: completed.folder, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(parts.map(\.lastPathComponent) == ["Chapter 001.wav", "Chapter 002.wav", "Chapter 003.wav"])
        for (part, range) in zip(parts, [0..<6, 6..<10, 10..<12]) {
            let reopened = try AudioFiles.read(part)
            #expect(reopened.frameCount == range.count)
            #expect(reopened.samples(channel: 0, in: 0..<reopened.frameCount) == Array(samples[range]))
        }
        #expect(try AudioFiles.read(parts[0]).cuePoints == [.init(frame: 3, name: "Beginning")])
        #expect(try AudioFiles.read(parts[2]).cuePoints == [.init(frame: 0, name: "End")])
    }

    @Test(arguments: [false, true])
    func aRetryPreviewRetainsAnAdjustmentOnlyWhileTheOriginalIsUnchanged(replaced: Bool) async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let completed = try write("Completed.wav", frames: 12, in: folder)
        let source = try write("Retry.wav", frames: 12, in: folder)
        let original = try await BatchSplit.preview(inputs: [completed, source], criterion: .pieceCount(2))
        let adjusted = try original.movingCut(1, for: source, toFrame: 7)
        if replaced { _ = try write("Retry.wav", frames: 16, in: folder) }

        let retry = try await BatchSplit.preview(inputs: [source], criterion: .pieceCount(2), retainingAdjustmentsFrom: adjusted)

        #expect(retry.entries.map(\.file) == [source])
        #expect(retry.entries.first?.plan?[0].upperBound == (replaced ? 8 : 7))
        #expect(retry.entries.first?.plan?.hasUserAdjustments == !replaced)
        #expect(retry.clearedAdjustments == (replaced ? [source] : []))
    }

    @Test func replacingAFileAfterPreviewPreventsAuditionAndExport() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try write("Recording.wav", frames: 12, in: folder)
        let preview = try await BatchSplit.preview(inputs: [source], criterion: .pieceCount(2))
        let entry = try #require(preview.entries.first)
        let audition = BatchSplit.Audition()
        _ = try await audition.clip(for: entry, cut: 1)
        let updated = try AudioClip(samples: [Array(repeating: 0.25, count: 12)], sampleRate: 8_000)
        try AudioFiles.write(updated, to: source)

        await #expect(throws: ToolFailure.self) { try await audition.clip(for: entry, cut: 1) }
        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: true, preview: preview,
            trash: { _ in Issue.record("The changed original should stay in place.") }
        )

        #expect(report.completed.isEmpty)
        #expect(report.failures.first?.message.contains("Preview the batch again.") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Recording.wav"])
        #expect(try AudioFiles.read(source).samples(channel: 0, in: 0..<12) == Array(repeating: 0.25, count: 12))
    }

    @Test func previewedOriginalsThatWereIneligibleStayInPlaceEvenAfterClosingThem() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try write("Opened.wav", frames: 12, in: folder)
        let preview = try await BatchSplit.preview(inputs: [source], criterion: .pieceCount(2), canTrash: { _ in false })
        #expect(preview.entries.first?.trashEligible == false)

        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: true, preview: preview,
            trash: { _ in Issue.record("The preview said to keep this original.") }
        )

        #expect(report.completed.first?.pieceCount == 2)
        #expect(report.completed.first?.originalTrashed == false)
        #expect(report.failures.first?.message.contains("was open in AUdit during the preview") == true)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func write(_ name: String, frames: Int, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try AudioFiles.write(AudioClip.silence(frames: frames, sampleRate: 8_000, channels: 1), to: url)
        return url
    }
}
