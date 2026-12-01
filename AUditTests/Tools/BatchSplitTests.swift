import Foundation
import Testing
@testable import AUdit

struct BatchSplitTests {
    @Test func pieceCountCoversEveryFrameAndChannelWithBalancedLengths() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Recording.wav")
        // Use an opposing stereo ramp that round-trips exactly through 16-bit PCM. It exposes dropped,
        // duplicated, or swapped samples when the published pieces are joined.
        let left = (0..<64).map { Float($0 - 32) / 64 }
        let right = left.map { -$0 }
        var clip = try AudioClip(samples: [left, right], sampleRate: 48_000)
        clip.cuePoints = [.init(frame: 3, name: "Boundary")]
        try AudioFiles.write(clip, to: source, settings: .init(encoding: .wave, sampleType: .int16))

        let report = await BatchSplit.run(inputs: [source], outputFolder: folder, criterion: .pieceCount(30), trashOriginals: false)
        let result = try #require(report.completed.first)
        let parts = try partURLs(in: result.folder).map { try AudioFiles.read($0) }
        #expect(report.failures.isEmpty)
        #expect(result.pieceCount == 30)
        #expect(parts.map(\.frameCount) == Array(repeating: 3, count: 4) + Array(repeating: 2, count: 26))
        #expect(parts.allSatisfy { $0.sampleRate == 48_000 && $0.channelCount == 2 && $0.sourceFormat?.bits == 16 })
        #expect(parts.flatMap { $0.samples(channel: 0, in: 0..<$0.frameCount) } == left)
        #expect(parts.flatMap { $0.samples(channel: 1, in: 0..<$0.frameCount) } == right)
        #expect(parts[0].cuePoints.isEmpty)
        #expect(parts[1].cuePoints == [.init(frame: 0, name: "Boundary")])
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func fixedDurationRoundsToSampleFramesAndKeepsShortLastPiece() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try recording(in: folder, name: "Duration.aiff", frames: 10)

        let report = await BatchSplit.run(inputs: [source], outputFolder: folder,
                                          criterion: .duration(seconds: 3.4 / 8_000), trashOriginals: false)
        let result = try #require(report.completed.first)
        let urls = try partURLs(in: result.folder)
        #expect(urls.allSatisfy { $0.pathExtension == "aiff" })
        #expect(try urls.map { try AudioFiles.read($0).frameCount } == [3, 3, 3, 1])
    }

    @Test(arguments: [AudioEncoding.aac, .vorbis, .opus])
    func compressedInputKeepsDecodedSamplesInFloatingPointWAV(_ encoding: AudioEncoding) async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Lossy." + encoding.fileExtension)
        let samples = (0..<6_000).map { Float(sin(Double($0) / 5)) / 2 }
        try AudioFiles.write(AudioClip(samples: [samples], sampleRate: 48_000), to: source, encoding: encoding)
        let baseline = try AudioFiles.read(source)

        let report = await BatchSplit.run(inputs: [source], outputFolder: folder, criterion: .pieceCount(3), trashOriginals: false)
        let result = try #require(report.completed.first)
        let parts = try partURLs(in: result.folder).map { try AudioFiles.read($0) }
        #expect(parts.allSatisfy { $0.sourceFormat?.fileExtension == "wav" && $0.sourceFormat?.floatingPoint == true })
        #expect(parts.flatMap { $0.samples(channel: 0, in: 0..<$0.frameCount) } == baseline.samples(channel: 0, in: 0..<baseline.frameCount))
    }

    @Test(arguments: [AudioEncoding.alac, .flac])
    func losslessInputKeepsEncodingAndLowSampleBits(_ encoding: AudioEncoding) async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Lossless." + encoding.fileExtension)
        let samples = [0.25 + 1.0 / 2_147_483_648, -0.25, 0.5, 0, -0.5]
        let bytes = samples.withUnsafeBytes { Data($0) }
        let clip = try AudioClip(stored: bytes, frames: samples.count, rate: 48_000, channels: 1)
        try AudioFiles.write(clip, to: source, settings: .init(encoding: encoding, sampleType: .int32))
        #expect(try AudioFiles.read(source).interleaved(0..<samples.count) == samples)

        let report = await BatchSplit.run(inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: false)
        let result = try #require(report.completed.first)
        let parts = try partURLs(in: result.folder).map { try AudioFiles.read($0) }
        #expect(parts.allSatisfy { $0.sourceFormat?.fileExtension == encoding.fileExtension && $0.sourceFormat?.bits == 32 })
        #expect(parts.flatMap { $0.interleaved(0..<$0.frameCount) } == samples)
    }

    @Test func successfulFilesAreMovedOnlyAfterEverySplitAndExistingFoldersArePreserved() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = FileManager.default
        let other = folder.appending(path: "Other")
        let existing = folder.appending(path: "Recording Parts")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        try manager.createDirectory(at: existing, withIntermediateDirectories: false)
        // Seed a destination folder with a sentinel file and use two identical source names in separate
        // directories. This makes duplicate handling and preservation of existing files observable during the
        // batch.
        let marker = existing.appending(path: "Keep.txt")
        try Data([9]).write(to: marker)
        let first = try recording(in: folder, name: "Recording.wav")
        let second = try recording(in: other, name: "Recording.wav")
        let short = try recording(in: folder, name: "Short.wav", frames: 1)
        let report = await BatchSplit.run(
            inputs: [first, short, second], outputFolder: folder, criterion: .duration(seconds: 2.0 / 8_000), trashOriginals: true,
            trash: { url in
                let manager = FileManager.default
                let outputs = try manager.contentsOfDirectory(atPath: folder.path)
                #expect(outputs.contains("Recording Parts (2)"))
                #expect(outputs.contains("Recording Parts (3)"))
                // Stand in for Trash without touching the user's Trash.
                try manager.moveItem(at: url, to: url.appendingPathExtension("moved"))
            }
        )
        #expect(try Data(contentsOf: marker) == Data([9]))
        #expect(report.completed.map(\.pieceCount) == [6, 6])
        #expect(report.completed.allSatisfy { $0.originalTrashed })
        #expect(report.failures.map(\.file) == [short])
        #expect(manager.fileExists(atPath: short.path))
        #expect(!manager.fileExists(atPath: folder.appending(path: "Short Parts").path))
    }

    @Test func cancellationKeepsCompletedPartsAndDiscardsUnfinishedPartsBeforeAnyTrashMoves() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try recording(in: folder, name: "First.wav")
        let second = try recording(in: folder, name: "Second.wav")
        let report = await Task {
            await BatchSplit.run(
                inputs: [first, second], outputFolder: folder, criterion: .pieceCount(3), trashOriginals: true,
                trash: { _ in Issue.record("Cancellation should prevent moving originals.") },
                progress: { status in
                    if status.file == second && status.piecesWritten == 1 {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
            )
        }.value
        #expect(report.cancelled)
        #expect(report.failures.isEmpty)
        #expect(report.completed.map(\.file) == [first])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["First Parts", "First.wav", "Second.wav"])
    }

    @Test func replacementOfAnOriginalBeforeTrashKeepsTheReplacement() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try recording(in: folder, name: "Recording.wav")
        let replacement = Data([1, 2, 3])
        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: true,
            trash: { _ in Issue.record("A replacement file should stay in place.") },
            progress: { status in
                if status.isMovingOriginals { #expect(throws: Never.self) { try replacement.write(to: source, options: .atomic) } }
            }
        )
        #expect(try Data(contentsOf: source) == replacement)
        #expect(report.completed.first?.originalTrashed == false)
        #expect(report.failures.first?.message.contains("The original moved or changed") == true)
    }

    @Test func anOutputRemovedDuringTheOpenDocumentCheckKeepsTheOriginal() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try recording(in: folder, name: "Recording.wav")
        let output = folder.appending(path: "Recording Parts").appending(path: "Part 001.wav")
        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: true,
            canTrash: { _ in
                #expect(throws: Never.self) { try FileManager.default.removeItem(at: output) }
                return true
            },
            trash: { _ in Issue.record("An incomplete split should not cause the original to be moved.") }
        )
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(report.completed.first?.originalTrashed == false)
        #expect(report.failures.first?.message.contains("A saved part moved or changed") == true)
    }

    @Test func fileOpenedDuringBatchKeepsTheOriginal() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try recording(in: folder, name: "Recording.wav")
        let report = await BatchSplit.run(
            inputs: [source], outputFolder: folder, criterion: .pieceCount(2), trashOriginals: true,
            canTrash: { url in url != source },
            trash: { _ in Issue.record("An open document should stay in place.") }
        )
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(report.completed.first?.originalTrashed == false)
        #expect(report.failures.first?.message.contains("The original is open in AUdit") == true)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func recording(in folder: URL, name: String, frames: Int = 12) throws -> URL {
        let url = folder.appending(path: name)
        try AudioFiles.write(AudioClip.silence(frames: frames, sampleRate: 8_000, channels: 1), to: url)
        return url
    }

    private func partURLs(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
