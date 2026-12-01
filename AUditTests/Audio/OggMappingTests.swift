import AppKit
import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct OggMappingTests {
    // FFmpeg/libopus reference: three independent inputs, with a 600 Hz tone on the third only.
    private func reference() throws -> Data {
        try #require(Data(base64Encoded:
            "T2dnUwACAAAAAAAAAAAAAAAAAAAAAO6P8DMBGE9wdXNIZWFkAQM4AYC7AAAAAP8DAAABAk9nZ1MAAAAAAAAAAAAAAAAAAAEAAABJlb5UAS5PcHVzVGFncwYAAABmZm1wZWcBAAAAFAAAAGVuY29kZXI9TGF2YyBsaWJvcHVzT2dnUwAEOBAAAAAAAAAAAAAAAgAAAGQdub8FQjgvMStIBwvkwTbsxYBIBwvkwTbsxYBIg/kPWMlvhAO9GsSdEZyZtLgQLFoeQiWqwoato2wxFexP3ifKPpLtWV3hxLqQ0NpICAfJcifhROpQSAgHyXIn4UTqUEixSddFinUPp8ZMdSG1dUXheqarUT9tFoQo3jm0Sqfy8Oa6FEgHB8l5yMlXwEgHB8l5yMlXwEimZHLdEVf+FOjiWZMxMy4Z/25i3nmcJr3eZ/bASAcHyXnIyVfASAcHyXnIyVfASKZkct0RV/381VLYjO59J5MN6CscXKf5vDNlE95ckEgHB8l5yMlXwEgHB8l5yMlXwEgGapiCYpZHEC0mKyTikMQkjiQKCPchO8o="))
    }

    private func sourceURL() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".opus")
        try reference().write(to: url)
        return url
    }

    private func peaks(_ clip: AudioClip) -> [Double] {
        let values = clip.interleaved(960..<2880)
        return (0..<clip.channelCount).map { channel in
            stride(from: channel, to: values.count, by: clip.channelCount).map { abs(values[$0]) }.max() ?? 0
        }
    }

    @Test func discreteOpusOpensWithTheOriginalInputOrder() throws {
        let url = try sourceURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clip = try AudioFiles.read(url)
        #expect(clip.frameCount == 3840)
        #expect(clip.channelCount == 3)
        #expect(StereoDownmix.labels(clip) == nil)
        // Only the third stream has a strong signal. Its position detects an accidental speaker-layout remap
        // even when the decoded frame and channel counts are correct.
        let levels = peaks(clip)
        #expect(levels[0] < 0.005 && levels[1] < 0.005 && levels[2] > 0.2)
    }

    @MainActor @Test func editedSaveRetainsDiscreteOpusMappingAndInputOrder() async throws {
        let url = try sourceURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let type = "org.xiph.opus"
        let document = try SoundDocument(contentsOf: url, ofType: type)
        defer { document.close() }
        document.makeWindowControllers()
        let editor = try #require(document.session)
        editor.change(to: try AudioEffects.gain(editor.clip, decibels: -6), playhead: 0, selected: 0..<0, name: "Change Volume")
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            document.save(to: url, ofType: type, for: .saveOperation) { error in
                if let error { completion.resume(throwing: error) } else { completion.resume() }
            }
        }
        let bytes = try Data(contentsOf: url)
        let head = try #require(bytes.range(of: Data("OpusHead".utf8)))
        #expect(bytes[head.lowerBound + 18] == 255)
        let saved = try AudioFiles.read(url)
        #expect(saved.frameCount == 3840 && saved.channelCount == 3)
        let levels = peaks(saved)
        #expect(levels[0] < 0.005 && levels[1] < 0.005)
        #expect((0.12...0.3).contains(levels[2]))
    }

    @Test func newUnlabelledMultichannelOpusUsesIndependentStreams() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".opus")
        defer { try? FileManager.default.removeItem(at: url) }
        let clip = try AudioClip(samples: Array(repeating: Array(repeating: 0, count: 960), count: 4), sampleRate: 48_000)
        try AudioFiles.write(clip, to: url, encoding: .opus)
        #expect(try OggCodec.format(of: url).mapping == .discrete)
    }

    @Test func chainedOpusRejectsALayoutChangeBetweenLinks() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".opus")
        defer { try? FileManager.default.removeItem(at: url) }
        var surround = try AudioClip(samples: Array(repeating: Array(repeating: 0, count: 960), count: 3), sampleRate: 48_000)
        surround.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24, floatingPoint: false,
                                      metadata: [:], channelLayout: StereoDownmix.standardFileLayout(channels: 3))
        try AudioFiles.write(surround, to: url, encoding: .opus)
        #expect(try OggCodec.format(of: url).mapping == .surround)
        var links = try Data(contentsOf: url)
        try links.append(reference())
        try links.write(to: url)
        #expect(throws: AudioEditError.self) { try AudioFiles.read(url) }
    }
}
