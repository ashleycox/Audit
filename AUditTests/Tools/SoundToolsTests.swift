import Foundation
import Testing
@testable import AUdit

struct SoundToolsTests {
    @Test func perChannelStatisticsAndAbsoluteFrameNumbers() async throws {
        let clip = try AudioClip(samples: [[0, -1, 0.5], [1, 0, 0]], sampleRate: 48_000)
        // Exclude the right-channel peak at frame zero and keep the left peak at frame one. This catches
        // measurements that read past the range or report positions relative to the excerpt.
        let stats = try await SoundAnalysis.statistics(clip, range: 1..<3)
        #expect(stats[0].peakFrame == 1)
        #expect(stats[0].mean == -0.25)
        #expect(stats[0].rms == sqrt(0.625))
        #expect(stats[0].fullScale == 1)
        #expect(stats[1].peak == 0)
        #expect(stats[1].peakFrame == 1)
    }

    @Test func comparisonSeparatesValueLayoutAndLengthDifferences() async throws {
        let a = try AudioClip(samples: [[1, 0, 0], [0, 0, 0]], sampleRate: 44_100)
        let b = try AudioClip(samples: [[1, 0, 0, 0], [0, -0.25, 0, 0]], sampleRate: 44_100)
        let comparison = try await SoundAnalysis.compare(a, b)
        #expect(!comparison.identical && comparison.comparable)
        #expect(comparison.firstDifference == 1 && comparison.firstChannel == 1)
        #expect(comparison.differingSamples == 1 && comparison.peakDifference == 0.25)
        #expect(try await SoundAnalysis.compare(a, a).identical)
        let mono = try AudioClip(samples: [[1, 0, 0]], sampleRate: 44_100)
        #expect(try await !SoundAnalysis.compare(a, mono).comparable)
        #expect(try await SoundAnalysis.compare(a, a.sliced(0..<2)).firstDifference == 2)
    }

    @Test func batchCollisionsNeverOverwriteSources() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Recording.wav")
        let clip = try AudioClip(samples: [[0.5, -0.5]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: source)
        let before = try Data(contentsOf: source)
        let step = BatchStep(effect: .waveform(.gain), values: ["value": -6])
        async let first = SoundFileTools.batch(input: source, folder: folder, encoding: .wave, steps: [step], clipboard: nil)
        async let second = SoundFileTools.batch(input: source, folder: folder, encoding: .wave, steps: [], clipboard: nil)
        let urls = try await [first, second]
        #expect(Set(urls).count == 2)
        #expect(!urls.contains(source))
        #expect(try Data(contentsOf: source) == before)
        let sample = try AudioFiles.read(urls[0]).samples(channel: 0, in: 0..<1)[0]
        #expect(abs(sample - 0.5 * pow(10, -6.0 / 20)) < 0.0001)
    }

    @Test func mergeAndSplitPreserveSampleOrderAndBoundaryCues() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appending(path: "A.wav"), b = folder.appending(path: "B.wav"), out = folder.appending(path: "Result.wav")
        try AudioFiles.write(AudioClip(samples: [[0.25, -0.25]], sampleRate: 48_000), to: a)
        try AudioFiles.write(AudioClip(samples: [[0.5]], sampleRate: 48_000), to: b)
        await #expect(throws: ToolFailure.self) { try await SoundFileTools.merge([a, b], to: b, encoding: .wave, addCues: true) }
        try await SoundFileTools.merge([b, a], to: out, encoding: .wave, addCues: true)
        let result = try AudioFiles.read(out)
        #expect(result.samples(channel: 0, in: 0..<3) == [0.5, 0.25, -0.25])
        #expect(result.cueFrames == [0, 1])
        let sections = SoundFileTools.sections(frames: 3, cues: [0, 1, 1, 3, 12])
        #expect(sections == [0..<1, 1..<3])
        let split = try await SoundFileTools.split(result, interval: sections[1], number: 2, name: "Result", folder: folder, encoding: .wave)
        #expect(try AudioFiles.read(split).samples(channel: 0, in: 0..<2) == [0.25, -0.25])
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
