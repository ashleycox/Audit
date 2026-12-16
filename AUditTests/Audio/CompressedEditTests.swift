import Foundation
import Testing
@testable import AUdit

struct CompressedEditTests {
    private func fixture(_ encoding: AudioEncoding, stereo: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            .appendingPathExtension(encoding.fileExtension)
        let left = (0..<96000).map { Float(0.12 * sin(Double($0) * 0.038 + sin(Double($0) * 0.015))) }
        let clip = try AudioClip(samples: stereo ? [left, left.reversed()] : [left], sampleRate: 48000)
        try AudioFiles.write(clip, to: url, encoding: encoding)
        return url
    }

    @Test(arguments: [AudioEncoding.mp3, .aac], [false, true])
    func trimmedPacketCopiesMatchTheSourceAfterDecoderWarmup(_ format: AudioEncoding, stereo: Bool) async throws {
        let input = try fixture(format, stereo: stereo)
        let output = input.deletingLastPathComponent().appending(path: UUID().uuidString).appendingPathExtension(format.fileExtension)
        defer { for url in [input, output] { try? FileManager.default.removeItem(at: url) } }
        var items = try await CompressedEdit.inspect([input])
        items[0].start = 17338
        items[0].end = 71111
        items[0].title = "Part one"
        let edit = try CompressedEdit(items, method: .copy, mark: true)
        try await edit.save(to: output)
        let decoded = try AudioFiles.read(output)
        let original = try AudioFiles.read(input)
        #expect(decoded.frameCount == 53773)
        #expect(decoded.cuePoints.first?.name == "Part one")
        for channel in 0..<original.channelCount {
            let expected = original.samples(channel: channel, in: 17338..<71111)
            let actual = decoded.samples(channel: channel, in: 0..<decoded.frameCount)
            let difference = zip(expected, actual).map { abs($0 - $1) }
            #expect(difference.max() ?? 1 < 0.00001, "Peak error \(difference.max() ?? 1)")
        }
        if let folder = ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] {
            let name = "trim-\(stereo)-\(format.rawValue)." + format.fileExtension
            try Data(contentsOf: output).write(to: URL(filePath: folder).appending(path: name))
        }
    }
}

extension CompressedEditTests {
    @Test(arguments: [AudioEncoding.mp3, .aac])
    func splicesUseTheDisplayedBoundariesAndKeepTheDecoderClock(_ format: AudioEncoding) async throws {
        let input = try fixture(format)
        let output = input.deletingLastPathComponent().appending(path: UUID().uuidString).appendingPathExtension(format.fileExtension)
        defer { for url in [input, output] { try? FileManager.default.removeItem(at: url) } }
        var items = try await CompressedEdit.inspect([input, input])
        items[0].end = 24155
        items[1].start = 55587
        let edit = try CompressedEdit(items, method: .copy, mark: false)
        let left = edit.pieces[0].audio, right = edit.pieces[1].audio
        #expect(edit.pieces[1].outputStart == left.count)
        #expect(edit.pieces[0].boundaries.contains("end 24155 → \(left.upperBound) (\(left.upperBound - 24155))"))
        #expect(edit.pieces[1].boundaries.contains("Start 55587 → \(right.lowerBound) (+\(right.lowerBound - 55587))"))
        #expect(left.upperBound <= items[0].end)
        #expect(right.lowerBound >= items[1].start)
        try await edit.save(to: output)
        let decoded = try AudioFiles.read(output)
        let original = try AudioFiles.read(input)
        #expect(decoded.frameCount == left.count + right.count)
        let actual = decoded.samples(channel: 0, in: (left.count + 3000)..<decoded.frameCount)
        let expected = original.samples(channel: 0, in: (right.lowerBound + 3000)..<right.upperBound)
        let error = zip(actual, expected).map { abs($0 - $1) }.max() ?? 1
        #expect(error < 0.00001)
    }

    @Test func exactPCMRespectsTypedRangesAndCannotReplaceAnExistingFile() async throws {
        let url = try fixture(.aac)
        let output = url.deletingPathExtension().appendingPathExtension("wav")
        defer { for file in [url, output] { try? FileManager.default.removeItem(at: file) } }
        var items = try await CompressedEdit.inspect([url, url])
        items[0].end = 11000
        items[1].start = 23345
        let edit = try CompressedEdit(items, method: .pcm, mark: false)
        try await edit.save(to: output)
        let result = try AudioFiles.read(output)
        let source = try AudioFiles.read(url)
        #expect(result.frameCount == 11000 + source.frameCount - 23345)
        #expect(result.samples(channel: 0, in: 11000..<11010) == source.samples(channel: 0, in: 23345..<23355))
        await #expect(throws: ToolFailure.self) { try await edit.save(to: output) }
        try Data([1, 2]).write(to: url)
        await #expect(throws: ToolFailure.self) { try await edit.save(to: output) }
    }
}

extension CompressedEditTests {
    @Test(arguments: [AudioEncoding.mp3, .aac])
    func adjacentRangesShareOnePacketBoundary(_ format: AudioEncoding) async throws {
        let input = try fixture(format)
        defer { try? FileManager.default.removeItem(at: input) }
        var rows = try await CompressedEdit.inspect([input, input])
        rows[0].end = 48125
        rows[1].start = rows[0].end
        let plan = try CompressedEdit(rows, method: .copy, mark: true)
        #expect(plan.frames == rows[0].frames)
        #expect(plan.pieces[0].audio.upperBound == plan.pieces[1].audio.lowerBound)
        #expect(plan.cues.last?.frame == plan.pieces[0].audio.upperBound)
    }
}

extension CompressedEditTests {
    @Test func mergingChapteredSourcesDoesNotDuplicateTitlesAtEachJoin() async throws {
        let input = try fixture(.aac)
        let chaptered = input.deletingPathExtension().appendingPathExtension("mp3")
        let merged = input.deletingLastPathComponent().appending(path: UUID().uuidString + ".m4a")
        defer { for url in [input, chaptered, merged] { try? FileManager.default.removeItem(at: url) } }
        var clip = try AudioFiles.read(input)
        clip.cuePoints = [.init(frame: 0, name: "Opening")]
        try AudioFiles.write(clip, to: chaptered, encoding: .mp3)
        try await SoundFileTools.merge([chaptered, chaptered], to: merged, encoding: .aac, addCues: true)
        let result = try AudioFiles.read(merged)
        #expect(result.cueFrames == [0, clip.frameCount])
        #expect(result.cuePoints.map(\.name) == ["Opening", "Opening"])
    }
}
