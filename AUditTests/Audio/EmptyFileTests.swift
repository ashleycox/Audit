import Foundation
import Testing
@testable import AUdit

struct EmptyFileTests {
    @Test(arguments: AudioEncoding.allCases)
    func zeroFrameSaveReopensEmptyOrPreservesExistingFile(_ encoding: AudioEncoding) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appending(path: "Existing." + encoding.fileExtension)
        let original = try AudioClip(samples: [[0, 0.125, 0, -0.125]], sampleRate: 44_100)
        try AudioFiles.write(original, to: destination, encoding: encoding)
        // Capture the original encoded bytes before requesting the empty save. A format that rejects zero
        // frames must leave that existing file byte-for-byte intact.
        let bytes = try Data(contentsOf: destination)
        do {
            try AudioFiles.write(.empty, to: destination, encoding: encoding)
        } catch {
            #expect(encoding != .wave && encoding != .aiff)
            #expect(try Data(contentsOf: destination) == bytes)
            return
        }
        let reopened = try AudioFiles.read(destination)
        #expect(reopened.frameCount == 0)
        #expect(reopened.channelCount == 1 && reopened.sampleRate == (encoding == .opus ? 48_000 : 44_100))
    }
}
