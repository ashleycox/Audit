import Foundation
import Testing
@testable import AUdit

struct ExportCodecPreviewTests {
    @Test(arguments: [AudioEncoding.aac, .mp3])
    func previewUsesTheSameCodecSettingsAndSelectedChannelsAsExport(codec: AudioEncoding) async throws {
        let samples = (0..<24_000).map { frame -> Float in
            let time = Double(frame)
            let low = sin(time * 0.09) * 0.34
            let high = sin(time * 1.45) * 0.07
            return Float(low + high)
        }
        // Silence on the first channel makes a wrong channel selection audible in the fixture. The marked
        // second channel must feed both the preview and the encoded output.
        let silent = [Float](repeating: 0, count: samples.count)
        let clip = try AudioClip(samples: [silent, samples], sampleRate: 48_000)
        let range = 2400..<22_752
        let source = ExportSource.waveform(clip, range, [1])
        let settings = EncoderSettings(encoding: codec, sampleRate: 32_000, channels: 2, mp3Mode: .constant, bitrate: 80_000, aacQuality: 64)
        let plan = try ExportPlan(source: source, scope: .marked, documentName: "Voice", pattern: "{track_name}", settings: [settings])
        let item = try #require(plan.items.first)
        let input = ExportCodecPreview.Input(source: source, choice: .init(scope: .marked, item: item, settings: settings))
        let preview = try await ExportCodecPreview.prepare(input)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Export").appendingPathExtension(codec.fileExtension)
        try await ExportWriter.writeSingle(plan, to: url)
        let exported = try AudioFiles.read(url)
        let prepared = try settings.prepare(clip.sliced(range).selectingChannels([1]))
        let count = min(prepared.frameCount, exported.frameCount)
        try #require(count > 2_000)
        #expect(preview.original.frameCount == count)
        #expect(preview.encoded.frameCount == count)
        #expect(preview.original.sampleRate == 32_000 && preview.original.channelCount == 2)
        let excerpt = 1_000..<2_000
        let original = prepared.interleaved(excerpt)
        let decoded = exported.interleaved(excerpt)
        #expect(preview.original.interleaved(excerpt) == original)
        #expect(preview.encoded.interleaved(excerpt) == decoded)
        #expect(decoded != original)
    }

    @Test func previewExcerptStartsAtTheSelectedMarkerInterval() async throws {
        let sourceClip = try AudioClip(samples: [(0..<150).map(Float.init)], sampleRate: 10)
        var clip = sourceClip
        clip.cuePoints = [.init(frame: 30, name: "Chapter One"), .init(frame: 130, name: "Chapter Two")]
        let source = ExportSource.waveform(clip, 0..<0, [0])
        let items = try source.items(scope: .sound, documentName: "Readings", interval: .init(time: .cues, eachInterval: true))
        let input = ExportCodecPreview.Input(source: source, choice: .init(scope: .sound, item: items[1], settings: .init(encoding: .aac)))
        let excerpt = try await input.excerpt()
        #expect(excerpt.frameCount == 80)
        #expect(excerpt.samples(channel: 0, in: 0..<80) == clip.samples(channel: 0, in: 30..<110))
    }

    @Test func encoderPreviewKeepsAStemStereoWhenItsFirstEightSecondsMatch() async throws {
        let clip = try AudioClip(samples: [Array(repeating: 0, count: 80) + Array(repeating: 0.5, count: 10)], sampleRate: 10)
        let id = UUID()
        var voice = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "Take", start: 0, source: 0..<90)], format: .mono)
        voice.pan = -1
        let project = TimelineProject(sampleRate: 10, tracks: [voice], assets: [id: clip])
        let source = ExportSource.timeline(project, [voice.id])
        let item = try #require(try source.items(scope: .stems, documentName: "Session").first)
        let input = ExportCodecPreview.Input(source: source, choice: .init(scope: .stems, item: item, settings: .init(encoding: .mp3)))
        let excerpt = try await input.excerpt()
        #expect(excerpt.frameCount == 80 && excerpt.channelCount == 2)
    }
}
