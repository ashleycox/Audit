import Darwin
import Foundation
import Synchronization
import Testing
@testable import AUdit

/// Exercise both sound writers against real directory entries. No test changes
/// permissions on a shared location or needs the host volume to run out of space.
struct FilePublicationTests {
    private let folder: URL
    private let audio: AudioClip

    init() throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        audio = try AudioClip(samples: [[0.25, 0, -0.25]], sampleRate: 48_000)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    private func write(_ destination: URL, copy: Bool, beforePublishing: @escaping (URL) throws -> Void = { _ in }) throws {
        if copy {
            let source = folder.appending(path: "Source.wav")
            try AudioFiles.write(audio, to: source)
            let original = try #require(OriginalAudioFile(source))
            try original.copy(to: destination, encoding: .wave, patch: nil, beforePublishing: beforePublishing)
        } else {
            try AudioFiles.write(audio, to: destination, beforePublishing: beforePublishing)
        }
    }

    @Test(arguments: [false, true])
    func audioWriteCannotReplaceAFolderAndItsContents(copy: Bool) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appending(path: "Mix.wav")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let notes = destination.appending(path: "Notes.txt")
        let original = Data("Keep me".utf8)
        try original.write(to: notes)
        #expect(throws: (any Error).self) { try write(destination, copy: copy) }
        #expect(try Data(contentsOf: notes) == original)
    }

    @Test(arguments: [false, true], [false, true])
    func simultaneousSaveKeepsTheOtherEditorsFile(copy: Bool, replacing: Bool) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appending(path: "Session.wav")
        if replacing { try AudioFiles.write(audio, to: destination) }
        let incoming = try AudioClip(samples: [[0.375, 0.5], [-0.25, -0.5]], sampleRate: 44_100)
        // Simulate a second editor completing its own save while the first
        // writer attaches named ranges. The second file now owns this name.
        #expect(throws: (any Error).self) {
            try write(destination, copy: copy) { _ in
                try AudioFiles.write(incoming, to: destination)
            }
        }
        let kept = try AudioFiles.read(destination)
        #expect(kept.channelCount == 2 && kept.frameCount == 2 && kept.sampleRate == 44_100)
        #expect(kept.interleaved(0..<2) == incoming.interleaved(0..<2))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix(".AUdit-") })
    }

    @Test(arguments: [false, true])
    func truncatedStageCannotReplaceTheValidatedSound(copy: Bool) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appending(path: "Interview.wav")
        try AudioFiles.write(audio, to: destination)
        let original = try Data(contentsOf: destination)
        #expect(throws: (any Error).self) {
            try write(destination, copy: copy) { stage in
                // Model a metadata writer that truncates the stage but reports success.
                let file = try FileHandle(forWritingTo: stage)
                try file.truncate(atOffset: 1)
                try file.close()
            }
        }
        #expect(try Data(contentsOf: destination) == original)
    }

    @Test func aMetadataOnlyChangeAfterSaveAsAllowsAnotherSave() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Session.wav")
        try AudioFiles.write(audio, to: url)
        let target = try SaveDestination(url)
        let original = try #require(SaveDestination.Revision(at: url))
        // Model a delayed file attribute update from the document system.
        // No audio bytes, permissions or modification date change.
        var value: UInt8 = 1
        try #require(setxattr(url.path, "com.tbmw.audit.test", &value, 1, 0, 0) == 0)
        let updated = try #require(SaveDestination.Revision(at: url))
        #expect(original != updated)
        try target.requireUnchanged()
    }

    @Test func oneRevisionCanBeReplacedOnlyOnceEvenWhenFourWritersAreReady() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Session.wav")
        try AudioFiles.write(audio, to: url)
        let target = try SaveDestination(url)
        // Give each writer a complete, distinct waveform before releasing
        // them together. Exactly one may succeed in any execution order.
        let samples: [Double] = [-0.625, -0.5, 0.5, 0.625]
        let stages = try samples.enumerated().map { index, value in
            let stage = folder.appending(path: "Render-\(index).wav")
            try AudioFiles.write(.init(samples: [[Float(value)]], sampleRate: 48_000), to: stage)
            return stage
        }
        let published = Mutex<[Int]>([])
        DispatchQueue.concurrentPerform(iterations: stages.count) { index in
            do {
                try target.publish(stages[index])
                published.withLock { $0.append(index) }
            } catch is ToolFailure {
                // A concurrent writer claimed the same revision.
            } catch { Issue.record(error) }
        }
        let winners = published.withLock { $0 }
        try #require(winners.count == 1)
        let saved = try AudioFiles.read(url)
        #expect(saved.frameCount == 1 && saved.interleaved(0..<1) == [samples[winners[0]]])
    }

    @Test func partialStreamCopyDiscardsItsUnfinishedOutput() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Source.caf")
        try Data(repeating: 0x35, count: 262_155).write(to: source)
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let target = folder.appending(path: "Partial.caf")
        // Force the fallback copy past one full block and into an unexpected EOF.
        #expect(throws: AudioEditError.self) {
            try StagedFileCopy.stream(from: handle.fileDescriptor, byteCount: 262_156, to: target)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func cancellationAfterStagingLeavesOnlyTheLastGoodPackage() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let slot = folder.appending(path: "Slot")
        try LocalAudioPackage.publish(at: slot) { staging in
            try LocalAudioPackage.save([1], in: staging)
            try LocalAudioPackage.write(audio, to: staging.appending(path: "Audio.caf"))
        }
        // Cancel this child alone, after the last byte is written. Reopen
        // the prior revision in the uncancelled test task.
        let writer = Task {
            try LocalAudioPackage.publish(at: slot) { staging in
                try LocalAudioPackage.save([2], in: staging)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await writer.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Slot"])
        #expect(try LocalAudioPackage.load([Int].self, in: slot) == [1])
        let kept = try LinearPCM.read(slot.appending(path: "Audio.caf"))
        #expect(kept.interleaved(0..<3) == audio.interleaved(0..<3))
    }
}

extension FilePublicationTests {
    @Test @MainActor func saveAsDoesNotAdoptAFileChangedDuringTheFormatWarning() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let opened = folder.appending(path: "Edited.wav")
        let chosen = folder.appending(path: "Interview.aiff")
        try AudioFiles.write(audio, to: opened)
        try AudioFiles.write(audio, to: chosen)
        let document = try SoundDocument(contentsOf: opened, ofType: "com.microsoft.waveform-audio")
        defer { document.close() }
        let competitor = try AudioClip(samples: [[-0.625, 0.25]], sampleRate: 44_100)
        var reviewed = false
        // Simulate a different editor completing its save while the user
        // reviews the new format. Returning false means no FLAC exception.
        document.confirmAudioReplacement = { location, _, _, _, _, _ in
            reviewed = true
            try AudioFiles.write(competitor, to: location)
            return false
        }
        await #expect(throws: (any Error).self) {
            try await document.save(to: chosen, ofType: "public.aiff-audio", for: .saveAsOperation)
        }
        #expect(reviewed)
        #expect(document.fileURL?.standardizedFileURL == opened.standardizedFileURL)
        let kept = try AudioFiles.read(chosen)
        #expect(kept.frameCount == 2 && kept.sampleRate == 44_100)
        #expect(kept.interleaved(0..<2) == competitor.interleaved(0..<2))
    }

    @Test(arguments: [false, true])
    func readOnlyOutputDirectoryPreservesPreviousAudio(copy: Bool) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "Output")
        let target = output.appending(path: "Interview.wav")
        let manager = FileManager.default
        try manager.createDirectory(at: output, withIntermediateDirectories: false)
        try AudioFiles.write(audio, to: target)
        let previous = try Data(contentsOf: target)
        // Only the private child directory becomes read-only. Keep the
        // source and test cleanup writable even if an assertion fails.
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: output.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: output.path) }
        #expect(throws: (any Error).self) { try write(target, copy: copy) }
        #expect(try Data(contentsOf: target) == previous)
        #expect(try manager.contentsOfDirectory(atPath: output.path) == ["Interview.wav"])
    }

    @Test func runningOutOfSpaceWhileBuildingASessionLeavesTheLastSessionReadable() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let slot = folder.appending(path: "Session")
        try LocalAudioPackage.publish(at: slot) { staging in
            try LocalAudioPackage.save([1], in: staging)
            try LocalAudioPackage.write(audio, to: staging.appending(path: "Audio.caf"))
        }
        // Inject the volume error between the large payload and the
        // small manifest. A reader must see the complete old pair.
        #expect(throws: POSIXError(.ENOSPC)) {
            try LocalAudioPackage.publish(at: slot) { staging in
                try LocalAudioPackage.write(audio.sliced(1..<2), to: staging.appending(path: "Audio.caf"))
                throw POSIXError(.ENOSPC)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Session"])
        #expect(try LocalAudioPackage.load([Int].self, in: slot) == [1])
        let kept = try LinearPCM.read(slot.appending(path: "Audio.caf"))
        #expect(kept.interleaved(0..<3) == audio.interleaved(0..<3))
    }

    @Test func failedSpillCannotPublishATruncatedClip() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let spool = try AudioSpool(sampleRate: 48_000, channels: 1, diskBacked: true) {
            throw POSIXError(.ENOSPC)
        }
        #expect(throws: POSIXError(.ENOSPC)) { try spool.append([0.25]) }
        #expect(throws: AudioEditError.self) { try spool.finish() }
    }

    @Test func unfinishedScratchAudioHasNoPathToReplaceOrLeaveBehind() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let spool = try AudioSpool(sampleRate: 48_000, channels: 2, diskBacked: true, scratch: { folder })
        let values = [0.5, -0.25, 0.75, -0.625]
        try spool.append(values)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(try spool.readFrames(0..<2) == values)
        let clip = try spool.finish()
        #expect(clip.interleaved(0..<2) == values)
    }
}
