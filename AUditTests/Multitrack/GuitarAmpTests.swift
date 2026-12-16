import AVFAudio
import Foundation
import Testing

@testable import AUdit

struct GuitarAmpTests {
    /// The amp smooths its drive once per processing block. Monitor, playback
    /// and mixdown must agree even when the timeline requests uneven chunks.
    @Test func projectAndLiveGraphRestoreAmpDrive() async throws {
        let insert = try await TestVST.amp(percent: 85).insert()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let dry = try guitar()

        let test = try await AmpGraph().render(dry, insert: insert)
        let state = try #require(test.saved.state)
        #expect(state != insert.state)
        let preset = try PropertyListDecoder().decode([String: Data].self, from: state)
        #expect(preset["component"] == Data([85]))
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Guitar", start: 0, source: 0..<dry.frameCount)
        let track = TimelineTrack(name: "Guitar", regions: [region], inserts: [test.saved])
        let project = TimelineProject(tracks: [track], assets: [id: dry])
        let package = folder.appending(path: "Guitar.auditproject")
        try TimelineArchive.write(project, to: package)
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.tracks.first?.inserts == [test.saved])
        let stored = try #require(reopened.assets[id])
        #expect(stored.interleaved(0..<dry.frameCount) == dry.interleaved(0..<dry.frameCount))
        let wet = try await TimelineMixer.render(reopened, within: 0..<dry.frameCount)
        try #require(test.left.count >= dry.frameCount + 512)
        try #require(wet.frameCount == dry.frameCount)
        let live = Array(test.left.dropFirst(512).prefix(dry.frameCount))
        let offline = wet.samples(channel: 0, in: 0..<dry.frameCount)
        let samples = dry.samples(channel: 0, in: 0..<dry.frameCount)
        // Check the attack and the settled level independently of the three
        // host paths. Matching each other would also pass with the wrong preset.
        for frame in [32, 288, 32_032] {
            let drive = 0.85 * (1 - pow(0.75, Double(frame / 256 + 1)))
            let expected = 0.6 * tanh(Double(samples[frame]) * 10 * drive)
            #expect(abs(Double(offline[frame]) - expected) < 0.00001)
        }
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
            let channels = try #require(block.floatChannelData)
            playback += UnsafeBufferPointer(start: channels[0], count: count)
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
                try #require(try monitor.engine.renderOffline(256, to: buffer) == .success)
                try #require(buffer.frameLength == 256)
                let channels = try #require(buffer.floatChannelData)
                result.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: 256))
                try await bridge.waitForOutput(min(start + 256, 512))
            }
            monitor.stop()
            return (result, try #require(monitor.savedVST[insert.id]), bridge.missing.load(ordering: .relaxed))
        }
    }
}
