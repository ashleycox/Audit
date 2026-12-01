import AppKit
import Foundation
import Testing
@testable import AUdit

struct FLACCueSheetTests {
    @MainActor @Test func editingTagsPreservesAnUnsupportedMultiFileSheetAndProtectsADifferentDestination() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Disc.flac"), other = folder.appending(path: "Other.flac")
        let sound = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        func fixture(at url: URL, first: String) throws -> Data {
            let cue = Data(("CuEsHeEt=FILE " + first + " WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00\nFILE B.wav WAVE\nTRACK 02 AUDIO\nINDEX 01 00:00:00").utf8)
            // Confirm the editor cannot interpret the two-file sheet before embedding it. The
            // preservation assertion then exercises copying its opaque metadata block.
            #expect(FLACDiscLayout.TextSheet(cue) == nil)
            try AudioFiles.write(sound, to: url, encoding: .flac)
            try EncodedFileMetadata.apply([FLACDiscLayout.textKey: cue], to: url, encoding: .flac)
            return cue
        }
        let cue = try fixture(at: file, first: "A.wav")
        _ = try fixture(at: other, first: "Other.wav")
        let original = try #require(OriginalAudioFile(file))
        let needsConsent = try original.discReplacementNeedsConsent(at: file, encoding: .flac)
        try #require(!needsConsent)
        let otherBytes = try Data(contentsOf: other)
        #expect(try original.discReplacementNeedsConsent(at: other, encoding: .flac))
        let doc = try SoundDocument(contentsOf: file, ofType: "org.xiph.flac")
        defer { doc.close() }
        doc.makeWindowControllers()
        let editor = try #require(doc.session)
        var tagged = editor.clip
        var info = tagged.sourceFormat?.fileInformation ?? .init()
        var values = info.values
        values.text["TITLE"] = ["New title"]
        info.update(values)
        tagged.sourceFormat?.fileInformation = info
        editor.change(to: tagged, playhead: 0, selected: 0..<1, name: "Edit File Information")
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            doc.save(to: file, ofType: "org.xiph.flac", for: .saveOperation) { error in
                if let error { result.resume(throwing: error) } else { result.resume() }
            }
        }
        #expect(try EncodedFileMetadata.read(file, encoding: .flac)[FLACDiscLayout.textKey] == cue)
        #expect(try EmbeddedSoundInfo.read(file)?.values.text["TITLE"] == ["New title"])
        #expect(try !original.discReplacementNeedsConsent(at: file, encoding: .flac))
        #expect(try Data(contentsOf: other) == otherBytes)
    }

    @Test(arguments: [false, true])
    func editingWarnsBeforeLosingNativeOrTextCueSheet(native: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Disc.flac")
        let source = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        try AudioFiles.write(source, to: file, encoding: .flac)

        let encoded = try Data(contentsOf: file)
        let streamInfoEnd = 4 + 4 + 34
        var audioStart = 4
        while true {
            let kind = encoded[audioStart]
            let length = encoded[(audioStart + 1)..<(audioStart + 4)].reduce(0) { $0 << 8 | Int($1) }
            audioStart += 4 + length
            if kind & 0x80 != 0 { break }
        }
        var fixture = Data(encoded.prefix(streamInfoEnd))
        fixture[4] = 0
        let userFields = ["TITLE=Live takes", "ARTIST=Session"]
        let cueField = "CuEsHeEt=FILE \"Disc.flac\" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00"
        let applicationData = Data("test".utf8) + Data([1, 7])
        let artwork = pictureBlock()
        fixture.append(block(2, payload: applicationData))
        fixture.append(block(6, payload: artwork))
        fixture.append(block(4, payload: comments(native ? userFields : userFields + [cueField]), last: !native))
        if native {
            fixture.append(block(5, payload: cueSheet(end: source.frameCount), last: true))
        }
        fixture.append(encoded.suffix(from: audioStart))
        try fixture.write(to: file)

        let loaded = try AudioFiles.read(file)
        #expect(loaded.frameCount == source.frameCount)
        #expect(loaded.cueFrames == [0])
        var moved = loaded
        moved.cuePoints[0].frame = 640
        moved.cuePoints[0].name = "Movement I"
        let copy = folder.appending(path: "Renumbered.flac")
        try AudioFiles.write(moved, to: copy, encoding: .flac)
        let reread = try AudioFiles.read(copy)
        #expect(reread.cueFrames == [640])
        #expect(reread.cuePoints.first?.name == "Movement I")
        #expect(reread.cuePoints.first?.discIndex?.track == 1)
        #expect(reread.cuePoints.first?.discIndex?.index == 1)
        #expect(try !AudioFiles.discReplacementNeedsConsent(at: file, with: moved, encoding: .flac))
        let edited = loaded.sliced(800..<loaded.frameCount)
        let warning = try #require(AudioFiles.overwriteNotice(edited, encoding: .flac))
        #expect(warning.contains("cue sheet") && warning.contains("track and index"))
        #expect(try EncodedFileMetadata.flacCueSheetInDestination(file))
        #expect(throws: AudioFiles.CueSheetReplacementRequiresConfirmation.self) {
            try AudioFiles.write(edited, to: file, encoding: .flac)
        }
        #expect(try Data(contentsOf: file) == fixture)
        let fresh = folder.appendingPathComponent("Unused.flac")
        #expect(try !EncodedFileMetadata.flacCueSheetInDestination(fresh))
        try AudioFiles.write(edited, to: file, encoding: .flac, allowingCueSheetReplacement: true)
        let reopened = try AudioFiles.read(file)
        #expect(reopened.frameCount == 47_200)
        #expect(AudioFiles.overwriteNotice(reopened, encoding: .flac) == nil)
        let tags = try #require(reopened.sourceFormat?.containerTags["FLAC tags"])
        #expect(tags == block(2, payload: applicationData) + block(6, payload: artwork) + block(4, payload: comments(userFields)))
    }

    private func block(_ type: UInt8, payload: Data, last: Bool = false) -> Data {
        Data([type | (last ? 0x80 : 0), UInt8(truncatingIfNeeded: payload.count >> 16),
              UInt8(truncatingIfNeeded: payload.count >> 8), UInt8(truncatingIfNeeded: payload.count)]) + payload
    }

    private func comments(_ fields: [String]) -> Data {
        let vendor = Data("Fixture".utf8)
        var data = integer(UInt32(vendor.count).littleEndian) + vendor + integer(UInt32(fields.count).littleEndian)
        for field in fields {
            let encoded = Data(field.utf8)
            data.append(integer(UInt32(encoded.count).littleEndian))
            data.append(encoded)
        }
        return data
    }

    private func pictureBlock() -> Data {
        let mime = Data("-->".utf8)
        let pictureURL = Data("https://example.org/cover.png".utf8)
        return integer(UInt32(3).bigEndian) + integer(UInt32(mime.count).bigEndian) + mime +
            Data(repeating: 0, count: 20) + integer(UInt32(pictureURL.count).bigEndian) + pictureURL
    }

    private func cueSheet(end: Int) -> Data {
        var data = Data(repeating: 0, count: 395)
        data.append(2)
        data.append(integer(UInt64(0).bigEndian))
        data.append(1)
        data.append(Data(repeating: 0, count: 26))
        data.append(1)
        data.append(integer(UInt64(0).bigEndian))
        data.append(contentsOf: [1, 0, 0, 0])
        data.append(integer(UInt64(end).bigEndian))
        data.append(255)
        data.append(Data(repeating: 0, count: 27))
        return data
    }

    private func integer<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value) { Data($0) }
    }
}
