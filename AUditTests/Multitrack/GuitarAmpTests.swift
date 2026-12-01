import AVFAudio
import Foundation
import Testing

@testable import AUdit

struct GuitarAmpTests {
    /// Use a saved GuitarML Chameleon 1.2 VST3 insert at gain 0.85. Its per-block gain smoothing
    /// makes this regression audible when the offline and monitoring hosts use different block sizes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AUDIT_TEST_CHAMELEON_INSERT"] != nil))
    func projectAndLiveGraphRestoreARealAmp() async throws {
        // Load saved settings for an installed amp only when this fixture is supplied. The project round trip
        // exercises real plug-in state that a built-in processor would not cover.
        let settings = try #require(ProcessInfo.processInfo.environment["AUDIT_TEST_CHAMELEON_INSERT"])
        let insert = try JSONDecoder().decode(PluginInsert.self, from: Data(contentsOf: URL(fileURLWithPath: settings)))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let dry = try guitar()

        let test = try await AmpGraph().render(dry, insert: insert)
        let id = UUID()
        let project = TimelineProject(tracks: [TimelineTrack(name: "Guitar", regions: [.init(asset: id, name: "Guitar", start: 0, source: 0..<dry.frameCount)], inserts: [test.saved])], assets: [id: dry])
        let package = folder.appending(path: "Guitar.auditproject")
        try TimelineArchive.write(project, to: package)
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.tracks[0].inserts == [test.saved])
        let stored = try #require(reopened.assets[id])
        #expect(stored.interleaved(0..<dry.frameCount) == dry.interleaved(0..<dry.frameCount))
        let wet = try await TimelineMixer.render(reopened, within: 0..<dry.frameCount)
        let live = Array(test.left.dropFirst(512).prefix(dry.frameCount))
        let offline = wet.samples(channel: 0, in: 0..<dry.frameCount)
        let samples = dry.samples(channel: 0, in: 0..<dry.frameCount)
        func difference(_ lhs: [Float], _ rhs: [Float]) -> Double {
            sqrt(zip(lhs, rhs).reduce(0) { $0 + pow(Double($1.0 - $1.1), 2) } / Double(lhs.count))
        }
        let stream = try #require(try await TimelineForwardPlayback.prepare(reopened))
        defer { stream.cancel() }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: reopened.sampleRate, channels: 2))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 769))
        var playback: [Float] = []
        while playback.count < dry.frameCount {
            let start = playback.count, count = min(Int(block.frameCapacity), dry.frameCount - playback.count)
            block.frameLength = UInt32(count)
            #expect(try stream.fill(block, within: start..<(start + count)))
            try #require(block.frameLength == count)
            playback += UnsafeBufferPointer(start: block.floatChannelData![0], count: count)
        }
        #expect(difference(offline, playback) < 0.00001)
        #expect(difference(offline, live) < 0.00001)
        #expect(difference(offline, samples) > 0.08)
        #expect(test.missing == 0)
    }
    private func guitar() throws -> AudioClip {
        let notes = [(0.0, 82.4069), (0.065, 123.4708), (0.13, 164.8138), (0.38, 98), (0.44, 146.8324), (0.51, 195.9977)]
        let samples = (0..<48_000).map { frame -> Float in
            let time = Double(frame) / 48_000
            var sum = 0.0
            for (start, frequency) in notes where time >= start {
                let elapsed = time - start
                var harmonics = 0.0
                for harmonic in 1...7 {
                    let phase = 2 * Double.pi * frequency * elapsed * Double(harmonic)
                    harmonics += sin(phase) / Double(harmonic)
                }
                sum += harmonics * 0.075 * exp(-4 * elapsed)
            }
            return Float(sum)
        }
        return try AudioClip(samples: [samples, samples], sampleRate: 48_000)
    }

    private actor AmpGraph {
        func render(_ clip: AudioClip, insert: PluginInsert) async throws -> (left: [Float], saved: PluginInsert, missing: Int) {
            let monitor = InputMonitor()
            defer { monitor.stop() }
            let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
            let input = ArmedInput(track: UUID(), route: route, monitors: true, inserts: [insert])
            let pipe = MonitorPipe(track: input.track, first: 0, count: 2, monitored: true)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            try monitor.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
            try await monitor.prepare([input], pipes: [pipe], rate: 48000)
            try monitor.start()
            let bridge = try #require(monitor.vst[insert.id])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
            var result = [Float]()
            for start in stride(from: 0, to: clip.frameCount + 512, by: 256) {
                var signal = [Float](repeating: 0, count: 512)
                if start < clip.frameCount {
                    let slice = clip.interleaved(start..<min(start + 256, clip.frameCount)).map(Float.init)
                    signal.replaceSubrange(0..<slice.count, with: slice)
                }
                pipe.receive(signal, frames: 256, inputChannels: 2)
                #expect(try monitor.engine.renderOffline(256, to: buffer) == .success)
                let channels = try #require(buffer.floatChannelData)
                result.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: 256))
                let deadline = ContinuousClock.now + .seconds(2)
                while bridge.output.available < min(start + 256, 512), ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(1))
                }
            }
            monitor.stop()
            return (result, try #require(monitor.savedVST[insert.id]), bridge.missing.load(ordering: .relaxed))
        }
    }
}
