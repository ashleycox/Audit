import Foundation
import Testing
@testable import AUdit

struct EmbeddedSoundInfoTests {
    @Test func convertedFileKeepsMultipleArtistValuesAndSamplesAcrossLosslessContainers() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wave = folder.appending(path: "Source.wav"), flac = folder.appending(path: "Output.flac")
        let signal = try AudioClip(samples: [[0, 0.25, -0.25, 0]], sampleRate: 44_100)
        try AudioFiles.write(signal, to: wave, encoding: .wave)
        var source = try AudioFiles.read(wave)
        var tags = EmbeddedSoundInfo()
        // Give ARTIST two separate values before saving and converting. Reopen both containers to
        // verify that both entries survive as a list.
        tags.update(.init(text: ["TITLE": ["Test"], "ARTIST": ["One", "Two"]]))
        source.sourceFormat?.fileInformation = tags
        try AudioFiles.write(source, to: wave, encoding: .wave)
        let reopened = try AudioFiles.read(wave)
        try AudioFiles.write(reopened, to: flac, encoding: .flac)
        let converted = try AudioFiles.read(flac)
        #expect(converted.sourceFormat?.fileInformation?.values.text["ARTIST"] == ["One", "Two"])
        #expect(converted.interleaved(0..<4) == signal.interleaved(0..<4))
    }

    @Test(arguments: AudioEncoding.allCases) func editReadReplaceAndClearTags(_ encoding: AudioEncoding) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Signal").appendingPathExtension(encoding.fileExtension)
        let sound = try AudioClip(samples: [(0..<4_800).map { Float(sin(Double($0) / 16)) * 0.25 }], sampleRate: 48_000)
        try AudioFiles.write(sound, to: url, encoding: encoding)
        var clip = try AudioFiles.read(url)
        let picture = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg=="))
        var tags = clip.sourceFormat?.fileInformation ?? .init()
        tags.update(.init(text: ["TITLE": ["Björk – 音"], "ARTIST": ["Artist"], "ALBUM": ["Album"]], artwork: picture, mime: "image/png"))
        clip.sourceFormat?.fileInformation = tags
        try AudioFiles.write(clip, to: url, encoding: encoding)
        var reopened = try AudioFiles.read(url)
        var second = try #require(reopened.sourceFormat?.fileInformation)
        #expect(second.values.text["TITLE"] == ["Björk – 音"])
        #expect(second.values.artwork == picture)
        var changes = second.values
        changes.text["ARTIST"] = nil
        changes.artwork = nil; changes.mime = nil
        second.update(changes)
        reopened.sourceFormat?.fileInformation = second
        try AudioFiles.write(reopened, to: url, encoding: encoding)
        let result = try #require(AudioFiles.read(url).sourceFormat?.fileInformation?.values)
        #expect(result.text["ARTIST"] == nil)
        #expect(result.text["ALBUM"] == ["Album"])
        #expect(result.artwork == nil)
    }
}
