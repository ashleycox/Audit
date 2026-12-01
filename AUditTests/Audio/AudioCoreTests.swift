import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct AudioCoreTests {
    @Test func overviewOfADayLongEditPreservesPeaksAtBothBoundaries() async throws {
        let rate = 48_000
        let frames = 24 * 3600 * rate
        // Sparse silence keeps the fixture compact. Distinct peaks at both ends exercise the first and last
        // overview columns at a scale above the signed 32-bit frame limit.
        let silence = try AudioClip.silence(frames: frames, sampleRate: Double(rate), channels: 2)
        let edge = try AudioClip(samples: [[-0.75, 0.5], [0.25, -1]], sampleRate: Double(rate))
        let edited = try silence.replacing(0..<2, with: edge).replacing((frames - 2)..<frames, with: edge)
        let overview = try await WaveformPeaks.build(clip: edited, range: 0..<frames, width: 128)
        #expect(overview.channels[0].first?.low == -0.75 && overview.channels[0].last?.high == 0.5)
        #expect(overview.channels[1].last?.low == -1 && overview.channels[1][64].high == 0)
        let end = try await WaveformPeaks.build(clip: edited, range: (frames - 3)..<frames, width: 10)
        #expect(end.channels[0].map(\.low) == [0, -0.75, 0])
        #expect(end.channels[1].map(\.high) == [0, 0.25, 0])
        #expect(throws: AudioEditError.self) { try AudioSpool(sampleRate: 48_000, channels: Int.max) }
    }

    @Test func editsShareStorageAndLeaveSourceUnchanged() throws {
        let original = try AudioClip(samples: [[1, 2, 3, 4, 5], [-1, -2, -3, -4, -5]], sampleRate: 48_000)
        let twoFrames = original.sliced(2..<4)
        let edited = try original.replacing(0..<2, with: twoFrames)
        #expect(edited.samples(channel: 0, in: 0..<5) == [3, 4, 3, 4, 5])
        #expect(edited.samples(channel: 1, in: 1..<4) == [-4, -3, -4])
        #expect(original.samples(channel: 1, in: 0..<2) == [-1, -2])
        #expect(throws: AudioEditError.self) { try original.replacing(-1..<2, with: twoFrames) }
        #expect(throws: AudioEditError.self) {
            _ = try original.replacing(0..<0, with: AudioClip(samples: [[1]], sampleRate: 44_100))
        }
        let multiHour = try AudioClip.silence(frames: 4_000_000_000, sampleRate: 48_000, channels: 2)
        #expect(multiHour.samples(channel: 1, in: 3_999_999_999..<4_000_000_000) == [0])
    }

    @Test func gainNormalizeAndNoisePrintOperateOnSamples() throws {
        let frames = 8_177
        let noise = (0..<frames).map { Float(0.15 * sin(Double($0) * 2 * .pi * 8 / 1_024)) }
        let desired = (0..<frames).map { Float(0.3 * sin(Double($0) * 2 * .pi * 160 / 1_024)) }
        let input = try AudioClip(samples: [zip(noise, desired).map(+)], sampleRate: 48_000)
        let profile = try AudioClip(samples: [noise], sampleRate: 48_000)
        let result = try AudioEffects.reduceNoise(input, using: profile, strength: 1)
        let signal = result.samples(channel: 0, in: 0..<frames)
        let interior = 1_024..<(frames - 1_024)
        let error = interior.reduce(0.0) { $0 + pow(Double(signal[$1] - desired[$1]), 2) }
        #expect(result.frameCount == frames)
        #expect(sqrt(error / Double(interior.count)) < 0.012)
        let normalized = try AudioEffects.normalize(input, peakDB: -6)
        let peak = normalized.samples(channel: 0, in: 0..<frames).map(abs).max() ?? 0
        #expect(abs(Double(peak) - pow(10, -6.0 / 20)) < 0.000_001)
        let muted = try AudioClip.silence(frames: 10, sampleRate: 8_000, channels: 1)
        #expect(try AudioEffects.normalize(muted, peakDB: 0).interleaved(0..<10) == [Double](repeating: 0, count: 10))
    }

    @Test func shuttleUsesReversedFramesAndPreservesStereo() throws {
        let clip = try AudioClip(samples: [[1, 2, 3, 4], [-1, -2, -3, -4]], sampleRate: 48_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 96_000, channels: 2))
        let reversed = try #require(AudioTransport.buffer(clip: clip, range: 1..<4, reverse: true, format: format))
        #expect(Array(UnsafeBufferPointer(start: reversed.floatChannelData![0], count: 3)) == [4, 3, 2])
        #expect(Array(UnsafeBufferPointer(start: reversed.floatChannelData![1], count: 3)) == [-4, -3, -2])
        #expect(reversed.format.sampleRate == 2 * clip.sampleRate)
    }

    @Test func losslessPreserves32BitSourceAndNamedCues() throws {
        let values: [Int32] = [-2_147_483_647, -12_345_679, -1, 0, 1, 12_345_679, 2_147_483_646]
        let precise = values.map { Double($0) / 2_147_483_648 }
        var clip = try AudioClip(stored: precise.withUnsafeBytes { Data($0) }, frames: values.count,
                                 rate: 44_100, channels: 1)
        clip.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 32,
                                  floatingPoint: false, metadata: [:], channelLayout: nil)
        clip.cuePoints = [.init(frame: 2, name: "Phrase"), .init(frame: 6, name: "End")]
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for encoding in [AudioEncoding.wave, .aiff, .alac, .flac] {
            let url = directory.appendingPathComponent("source." + encoding.fileExtension)
            try AudioFiles.write(clip, to: url, encoding: encoding)
            let loaded = try AudioFiles.read(url)
            #expect(loaded.interleaved(0..<values.count) == precise)
            if encoding == .wave || encoding == .aiff { #expect(loaded.cuePoints == clip.cuePoints) }
            #expect(loaded.sourceFormat?.bits == 32)
            let cut = try loaded.replacing(0..<1, with: .empty)
            try AudioFiles.write(cut, to: url)
            let reopened = try AudioFiles.read(url)
            #expect(reopened.interleaved(0..<cut.frameCount) == Array(precise.dropFirst()))
            if encoding == .wave || encoding == .aiff { #expect(reopened.cueFrames == [1, 5]) }
        }
    }

    @Test func requiredEncodersProduceReadableStereoAndPreserveExistingDestinationOnError() throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let length = 9_317
        let wave = (0..<length).map { Float(sin(Double($0) * 2 * .pi * 440 / 48_000)) }
        let clip = try AudioClip(samples: [wave.map { $0 * 0.3 }, wave.map { $0 * -0.5 }], sampleRate: 48_000)
        for encoding in AudioEncoding.allCases {
            let url = directory.appendingPathComponent(encoding.rawValue + "." + encoding.fileExtension)
            try AudioFiles.write(clip, to: url, encoding: encoding)
            let decoded = try AudioFiles.read(url)
            #expect(decoded.frameCount == length)
            #expect(decoded.channelCount == 2)
            #expect(decoded.sampleRate == 48_000)
            // Measure well inside the clip so the check tolerates encoder transients while detecting channel
            // swaps and reversal of polarity.
            let interval = 3_000..<6_000
            let reference = wave[interval]
            let left = zip(decoded.samples(channel: 0, in: interval), reference).reduce(0.0) { $0 + Double($1.0 * $1.1) }
            let right = zip(decoded.samples(channel: 1, in: interval), reference).reduce(0.0) { $0 + Double($1.0 * $1.1) }
            #expect(left > Double(interval.count) * 0.1)
            #expect(right < Double(interval.count) * -0.17)
        }
        let bad = directory.appendingPathComponent("original.mp3")
        let original = Data("original contents".utf8)
        try original.write(to: bad)
        let surround = try AudioClip.silence(frames: 128, sampleRate: 44_100, channels: 6)
        #expect(throws: AudioEditError.self) { try AudioFiles.write(surround, to: bad, encoding: .mp3) }
        #expect(try Data(contentsOf: bad) == original)
    }

    @Test func aSavePreservesContainerMetadataAfterAnEdit() throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = Data("Session one".utf8)
        // ID3v1 includes a fixed-width title field. The other fixtures are native
        // AIFF text and a QuickTime user-data atom containing an opaque free atom.
        let id3 = Data("TAG".utf8) + name + Data(repeating: 0, count: 125 - name.count)
        let udta = Data([0, 0, 0, 20]) + Data("udta".utf8) + Data([0, 0, 0, 12]) + Data("freeTest".utf8)
        let cases: [(AudioEncoding, String, Data)] = [(.mp3, "ID3v1", id3), (.aiff, "NAME", name), (.alac, "udta", udta)]
        for (encoding, key, bytes) in cases {
            let url = directory.appendingPathComponent("file." + encoding.fileExtension)
            var clip = try AudioClip.silence(frames: 9_000, sampleRate: 48_000, channels: 1)
            clip.sourceFormat = .init(fileExtension: encoding.fileExtension,
                                      formatID: encoding == .alac ? kAudioFormatAppleLossless : kAudioFormatLinearPCM,
                                      bits: 16, floatingPoint: false, metadata: [:], channelLayout: nil,
                                      containerTags: [key: bytes])
            try AudioFiles.write(clip, to: url, encoding: encoding)
            let edited = try AudioFiles.read(url).sliced(0..<8_000)
            try AudioFiles.write(edited, to: url)
            let reopened = try AudioFiles.read(url)
            #expect(reopened.frameCount == 8_000)
            #expect(reopened.sourceFormat?.containerTags[key] == bytes)
        }
    }

    private static func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
