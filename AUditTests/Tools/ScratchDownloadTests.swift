import Foundation
import Testing
@testable import AUdit

struct ScratchDownloadTests {
    @Test func downloadedSoundOpensWithItsSuggestedNameAndOriginalSamples() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PacketFixture.self]
        // The ephemeral session intercepts this nonresolving host and serves controlled data. The test can
        // check the complete download-and-decode path without network access.
        let url = try #require(RemoteSound.address("https://fixture.invalid/phrase.wav"))
        let (clip, name) = try await RemoteSound.download(url, configuration: configuration)
        #expect(name == "phrase")
        #expect(clip.sampleRate == 8_000)
        #expect(clip.channelCount == 1)
        #expect(clip.interleaved(0..<clip.frameCount) == [0.25, -0.5])
    }

    @Test(arguments: [200, 503])
    func receivesAudioDirectlyIntoScratchAndCleansUpFailedTransfers(status: Int) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "download")
        let url = try #require(URL(string: "https://fixture.invalid/" + String(status)))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PacketFixture.self]
        if status == 200 {
            let response = try await ScratchDownload.receive(url, into: file, configuration: configuration)
            #expect(response.statusCode == 200)
            #expect(try Data(contentsOf: file) == PacketFixture.packets.reduce(into: Data()) { $0.append($1) })
        } else {
            await #expect(throws: ToolFailure.self) { try await ScratchDownload.receive(url, into: file, configuration: configuration) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }
}

private final class PacketFixture: URLProtocol, @unchecked Sendable {
    static let packets = [Data("RIFF".utf8), Data(repeating: 0x53, count: 65_536), Data([7])]
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let wave = url.lastPathComponent == "phrase.wav"
        guard let status = wave ? 200 : Int(url.lastPathComponent),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if wave {
            // RIFF/WAVE, mono PCM16 at 8 kHz, samples 8192 and -16384.
            var header = Data("RIFF".utf8) + Data([40, 0, 0, 0]) + Data("WAVEfmt ".utf8)
            header.append(contentsOf: [16, 0, 0, 0, 1, 0, 1, 0, 64, 31, 0, 0, 128, 62, 0, 0, 2, 0, 16, 0])
            header.append(Data("data".utf8))
            header.append(contentsOf: [4, 0, 0, 0])
            client?.urlProtocol(self, didLoad: header)
            client?.urlProtocol(self, didLoad: Data([0, 32, 0, 192]))
        } else if status == 200 {
            for packet in Self.packets { client?.urlProtocol(self, didLoad: packet) }
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
