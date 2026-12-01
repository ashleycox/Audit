import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct AudioStoragePerformanceTests {
    private static func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test func openedPCMRetainsExactSamplesAfterSourceTruncation() throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "precise.wav")
        // These signed PCM words include low bits that Float32 cannot keep. Comparing Double samples after
        // source truncation catches both precision loss and a dependency on the vanished source bytes.
        let words = [Int32(1_073_741_825), -1_073_741_826, 16_777_217, -16_777_219]
        let values = (0..<100_000).map { Double(words[$0 % words.count]) / 2_147_483_648 }
        var clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: 50_000, rate: 48_000, channels: 2)
        clip.sourceFormat = .init(fileExtension: "wav", formatID: 0x6C70636D, bits: 32, floatingPoint: false, metadata: [:], channelLayout: nil)
        try AudioFiles.write(clip, to: url, encoding: .wave)
        let metrics = AudioWorkMetrics()
        let opened = try AudioWorkMetrics.$current.withValue(metrics) { try AudioFiles.read(url) }
        let changed = try FileHandle(forWritingTo: url)
        try changed.truncate(atOffset: 0)
        try changed.close()
        let cut = try opened.replacing(1..<49_999, with: .empty)
        #expect(cut.interleaved(0..<2) == Array(values.prefix(2)) + Array(values.suffix(2)))
        #expect(opened.samples(channel: 1, in: 49_999..<50_000) == [Float(values.last!)])
        if metrics.counts.sourceClones > 0 { #expect(metrics.counts.scratchPCMBytes == 0) }
    }

    @Test func spoolReadsAcrossMemoryAndDiskBoundary() throws {
        let root = try Self.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let spool = try AudioSpool(sampleRate: 48_000, channels: 1, scratch: { root })
        let metrics = AudioWorkMetrics()
        let result = try AudioWorkMetrics.$current.withValue(metrics) {
            try spool.append([0.5, -0.25])
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
            #expect(try spool.readFrames(0..<2) == [0.5, -0.25])
            try spool.append(Array(repeating: 0.75, count: 131_072))
            #expect(try spool.readFrames(1..<3) == [-0.25, 0.75])
            return try spool.finish()
        }
        #expect(metrics.counts.scratchPCMBytes == 131_074 * 8)
        #expect(result.interleaved(131_073..<131_074) == [0.75])
    }

    @Test func chosenScratchFolderKeepsExternalCopiesPackedAndResetRestoresDefault() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let inputFolder = try Self.directory()
        let alternate = ProcessInfo.processInfo.environment["AUDIT_TEST_SCRATCH_VOLUME"].map { URL(fileURLWithPath: $0) }
        let scratch = (alternate ?? FileManager.default.temporaryDirectory).appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: inputFolder); try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        let bookmark = try WorkingFolders.bookmark(for: scratch)
        defaults.set(bookmark, forKey: "scratchFolder")
        let resolved = WorkingFolders.scratch(in: defaults)
        #expect(resolved.resolvingSymlinksInPath().path == scratch.resolvingSymlinksInPath().path)
        let values = (0..<90_000).map { Float(($0 % 65) - 32) / 64 }
        var clip = try AudioClip(samples: [values], sampleRate: 48_000)
        clip.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 16, floatingPoint: false, metadata: [:], channelLayout: nil)
        let url = inputFolder.appending(path: "input.wav")
        try AudioFiles.write(clip, to: url, encoding: .wave)
        let metrics = AudioWorkMetrics()
        let loaded = try AudioWorkMetrics.$current.withValue(metrics) {
            try LinearPCM.read(url, scratch: { resolved })
        }
        #expect(loaded.samples(channel: 0, in: 0..<values.count) == values)
        if alternate != nil { #expect(metrics.counts.sourceClones == 0) }
        if metrics.counts.sourceClones == 0 { #expect(metrics.counts.scratchPCMBytes == values.count * 2) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
        defaults.removeObject(forKey: "scratchFolder")
        #expect(WorkingFolders.scratch(in: defaults) == FileManager.default.temporaryDirectory)
    }

    @Test func unavailableScratchFolderFallsBackWithoutLosingThePreference() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try Self.directory()
        let bookmark = try WorkingFolders.bookmark(for: folder)
        defaults.set(bookmark, forKey: "scratchFolder")
        #expect(WorkingFolders.scratch(in: defaults).resolvingSymlinksInPath() == folder.resolvingSymlinksInPath())
        try FileManager.default.removeItem(at: folder)
        #expect(WorkingFolders.scratch(in: defaults) == FileManager.default.temporaryDirectory)
        #expect(defaults.data(forKey: "scratchFolder") == bookmark)
    }

    @Test func channelLevelReadoutAgreesWithIndependentMonoAndWritesNoPCM() throws {
        let rate = 8_000.0
        let samples = (0..<32_769).map { Float(sin(Double($0) * 0.17)) }
        let clip = try AudioClip(samples: [samples, samples.map { $0 * 0.25 }, samples.map { $0 * 0.5 }], sampleRate: rate)
        for loudness in [false, true] {
            let metrics = AudioWorkMetrics()
            let readings = try AudioWorkMetrics.$current.withValue(metrics) {
                try LevelAnalysis.readings(clip, channels: [2, 0], loudness: loudness, includeRange: true)
            }
            #expect(metrics.counts.scratchPCMBytes == 0)
            let stereo = try LevelAnalysis.measure(clip.selectingChannels([2, 0]), loudness: loudness, includeRange: true)
            #expect(abs(try #require(stereo.level) - #require(readings.combined.level)) < 1e-10)
            for (index, ch) in [2, 0].enumerated() {
                let mono = try LevelAnalysis.measure(clip.selectingChannels([ch]), loudness: loudness, includeRange: true)
                #expect(mono.peak == readings.channels[index].peak)
                #expect(abs(try #require(mono.level) - #require(readings.channels[index].level)) < 1e-10)
                if let range = mono.range {
                    let measured = try #require(readings.channels[index].range)
                    #expect(abs(range - measured) < 1e-10)
                } else {
                    #expect(readings.channels[index].range == nil)
                }
            }
        }
    }
}
