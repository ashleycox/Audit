import AVFAudio
import Foundation
import Testing
@testable import AUdit

struct RF64MarkerTests {
    @Test func namedCuesAfterFourGiBOfAudioUseTheFullFramePosition() throws {
        let url = temporaryWave()
        defer { try? FileManager.default.removeItem(at: url) }
        // One byte per frame. APFS leaves the silent data payload as a hole.
        let frames = UInt64(UInt32.max) + 7
        try writeFixture(to: url, frames: frames)
        // Keep one cue near the beginning and one beyond the 32-bit limit, with a multibyte name on the
        // latter. This exercises position width and label recovery together.
        let cues = [AudioClip.Cue(frame: 1, name: "Intro"), .init(frame: Int(frames - 1), name: String(repeating: "音", count: 90))]
        let xml = Data("<take/>".utf8)
        try ContainerMarkers.append(to: url, wave: true, frameCount: Int(frames), cues: cues, tags: ["iXML": xml])

        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        let length = try reader.seekToEnd()
        try reader.seek(toOffset: 0)
        let header = try #require(try reader.read(upToCount: 48))
        #expect(header[4..<8] == Data(repeating: 255, count: 4))
        #expect(header[20..<28] == le64(length - 8))
        #expect(header[28..<36] == le64(frames))
        #expect(header[36..<44] == le64(frames))
        let audio = try AVAudioFile(forReading: url)
        #expect(audio.length == Int64(frames))
        let reopened = try ContainerMarkers.read(url)
        #expect(reopened.cues == cues)
        #expect(reopened.tags["iXML"] == xml)
    }

    @Test func metadataThatPushesRIFFOverFourGiBPromotesItToRF64() throws {
        let url = temporaryWave()
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = UInt32.max - 101
        let reserved = chunk("JUNK", Data(repeating: 0, count: 28))
        let chunks = reserved + pcmFormat + Data("data".utf8) + le32(frames)
        let size = UInt32(4 + chunks.count) + frames
        let header = Data("RIFF".utf8) + le32(size) + Data("WAVE".utf8) + chunks
        try header.write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: UInt64(header.count) + UInt64(frames))
        try file.close()
        let cues = [AudioClip.Cue(frame: Int(frames) - 1, name: "Outro")]
        try ContainerMarkers.append(to: url, wave: true, frameCount: Int(frames), cues: cues, tags: [:])
        let audio = try AVAudioFile(forReading: url)
        #expect(audio.length == Int64(frames))
        #expect(try ContainerMarkers.read(url).cues == cues)
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        #expect(try reader.read(upToCount: 4) == Data("RF64".utf8))
    }

    @Test func soundDocumentCodecPreservesLegacyRF64CuesThroughAnEditAndSave() throws {
        let url = temporaryWave()
        defer { try? FileManager.default.removeItem(at: url) }
        let cue = chunk("cue ", le32(1) + le32(7) + le32(2) + Data("data".utf8) + le64(0) + le32(2))
        let label = chunk("LIST", Data("adtl".utf8) + chunk("labl", le32(7) + Data("Start\0".utf8)))
        // Marker chunks sit after sentinel-sized audio and a table-sized private chunk.
        try writeFixture(to: url, frames: 4, trailing: cue + label, tableChunk: true)
        let clip = try AudioFiles.read(url)
        #expect(clip.cuePoints == [.init(frame: 2, name: "Start")])
        let edited = clip.sliced(1..<4)
        try AudioFiles.write(edited, to: url)
        let saved = try AudioFiles.read(url)
        #expect(saved.interleaved(0..<3) == edited.interleaved(0..<3))
        #expect(saved.cuePoints == [.init(frame: 1, name: "Start")])
    }

    @Test func nativeMarkersTakePrecedenceAndInvalidEntriesAreSkipped() throws {
        let url = temporaryWave()
        defer { try? FileManager.default.removeItem(at: url) }
        var valid = le32(1) + le64(2) + Data(repeating: 0, count: 16)
        valid.append(contentsOf: [0x43, 0x61, 0x66, 0xe9, 0]) // ANSI "Café".
        valid.append(Data(repeating: 0, count: 320 - valid.count))
        let native = chunk("r64m", Data(repeating: 0, count: 320) + valid)
        let legacy = chunk("cue ", le32(1) + le32(1) + le32(1) + Data("data".utf8) + le64(0) + le32(1))
        try writeFixture(to: url, frames: 4, trailing: native + legacy)
        #expect(try ContainerMarkers.read(url).cues == [.init(frame: 2, name: "Café")])
    }

    @Test func aDataSizeBeyondEndOfFileIsRejected() throws {
        let url = temporaryWave()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeFixture(to: url, frames: 8)
        let writer = try FileHandle(forWritingTo: url)
        try writer.seek(toOffset: 28)
        try writer.write(contentsOf: le64(UInt64.max))
        try writer.close()
        #expect(throws: AudioEditError.self) { try ContainerMarkers.read(url) }
    }

    private func temporaryWave() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
    }

    private func writeFixture(to url: URL, frames: UInt64, trailing: Data = Data(), tableChunk: Bool = false) throws {
        // PCM, mono, 48 kHz, unsigned 8-bit. Size declarations are independent of the app writer.
        let table = tableChunk ? Data("JUNK".utf8) + le64(3) : Data()
        let extra = tableChunk ? Data("JUNK".utf8) + le32(.max) + Data(repeating: 0, count: 4) : Data()
        let size = UInt64(4 + 36 + table.count + pcmFormat.count + extra.count + 8 + trailing.count) + frames + frames % 2
        let ds64 = chunk("ds64", le64(size) + le64(frames) + le64(frames) + le32(tableChunk ? 1 : 0) + table)
        let header = Data("RF64".utf8) + le32(.max) + Data("WAVE".utf8) + ds64 + pcmFormat + extra + Data("data".utf8) + le32(.max)
        try header.write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let endOfAudio = UInt64(header.count) + frames + frames % 2
        try file.truncate(atOffset: endOfAudio)
        try file.seek(toOffset: endOfAudio)
        try file.write(contentsOf: trailing)
        try file.close()
    }

    private var pcmFormat: Data {
        chunk("fmt ", Data([1, 0, 1, 0]) + le32(48_000) + le32(48_000) + Data([1, 0, 8, 0]))
    }

    private func chunk(_ name: String, _ payload: Data) -> Data {
        Data(name.utf8) + le32(UInt32(payload.count)) + payload + Data(repeating: 0, count: payload.count % 2)
    }

    private func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func le64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}
