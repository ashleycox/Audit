import AVFAudio
import Testing
@testable import AUdit

struct MonitorMixTests {
    @Test(arguments: [false, true])
    func liveGainAndBalanceMatchTheOfflineMix(withBacking: Bool) async throws {
        try await Fixture().checkGraph(withBacking: withBacking)
    }

    @Test func overdubBackingBeginsAtTheRequestedFrameOfASparseDay() async throws {
        try await Fixture().checkSparseBacking()
    }

    private actor Fixture {
        func checkSparseBacking() async throws {
            // Place a small backing clip one day into a sparse project. Silent lead-in and a distinct later
            // signal reveal frame truncation or a seek to the wrong position without storing a day's worth of
            // samples.
            let rate = 48_000.0, position = 24 * 3_600 * 48_000, id = UUID()
            let samples = [Float](repeating: 0, count: 512) + [Float](repeating: 0.5, count: 1024)
            let audio = try AudioClip(samples: [samples], sampleRate: rate)
            let track = TimelineTrack(name: "Backing", regions: [
                TimelineRegion(asset: id, name: "Tail", start: position, source: 0..<samples.count)
            ])
            let project = TimelineProject(sampleRate: rate, tracks: [track], assets: [id: audio])
            let backing = try await MonitorAudioSource.prepare(project)
            let mix = MonitorMix(sampleRate: rate, backingSource: backing, start: position + 512)
            let monitor = InputMonitor()
            defer { monitor.stop() }
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
            try monitor.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            try await monitor.prepare([], pipes: [], rate: rate, mix: mix)
            try monitor.start()
            let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
            #expect(try monitor.engine.renderOffline(512, to: output) == .success)
            let planes = try #require(output.floatChannelData)
            #expect(abs(planes[0][256] - 0.5) < 0.0001 && abs(planes[1][256] - 0.5) < 0.0001)
        }

        func checkGraph(withBacking: Bool) async throws {
            let monitor = InputMonitor()
            defer { monitor.stop() }
            let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
            let input = ArmedInput(track: UUID(), route: route, monitors: true, gainDB: 6, pan: 0.5)
            let pipe = MonitorPipe(track: input.track, first: 0, count: 2, monitored: true)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            try monitor.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            let backingSamples = [Float](repeating: 0.25, count: 2048)
            let backing = withBacking ? try AudioClip(samples: [backingSamples, backingSamples], sampleRate: 48_000) : nil
            try await monitor.prepare([input], pipes: [pipe], rate: 48_000,
                                      mix: MonitorMix(gainDB: -3, backing: backing, start: 128))
            let dry = Array(repeating: Float(0.125), count: 2048)
            pipe.receive(dry, frames: 1024, inputChannels: 2)
            try monitor.start()
            let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
            #expect(try monitor.engine.renderOffline(512, to: output) == .success)
            let data = try #require(output.floatChannelData)
            let expected = Float(pow(10, 3.0 / 20)) * 0.125
            let bed = withBacking ? Float(pow(10, -3.0 / 20)) * 0.25 : 0
            #expect(abs(data[0][256] - (expected * 0.5 + bed)) < 0.0001)
            #expect(abs(data[1][256] - (expected + bed)) < 0.0001)
        }
    }

    @Test func peakIsHeldBetweenRecordingStatusUpdates() {
        let pipe = MonitorPipe(track: UUID(), first: 0, count: 1, monitored: false)
        pipe.receive([1.1], frames: 1, inputChannels: 1)
        pipe.receive([0.125], frames: 1, inputChannels: 1)
        #expect(Float(bitPattern: pipe.peak.exchange(0, ordering: .relaxed)) == 1.1)
        pipe.receive([0.25], frames: 1, inputChannels: 1)
        #expect(Float(bitPattern: pipe.peak.exchange(0, ordering: .relaxed)) == 0.25)
    }

    @Test func audioUnitTailSurvivesFullProjectRenderButNotAnExplicitRange() async throws {
        let count = 4096
        var samples = [Float](repeating: 0, count: count)
        samples[count - 1] = 0.75
        let audio = try AudioClip(samples: [samples, samples], sampleRate: 48_000)
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Impulse", start: 0, source: 0..<count)
        let descriptor = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                          subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        let delay = PluginInsert(descriptor: descriptor, parameters: [
            String(kDelayParam_DelayTime): 0.05, String(kDelayParam_Feedback): 0, String(kDelayParam_WetDryMix): 100
        ])
        let track = TimelineTrack(name: "Source", regions: [region], inserts: [delay])
        let project = TimelineProject(tracks: [track], assets: [id: audio])
        let mix = try await TimelineMixer.render(project)
        #expect(mix.frameCount > count)
        #expect(mix.samples(channel: 0, in: count..<mix.frameCount).contains { abs($0) > 0.001 })
        let range = try await TimelineMixer.render(project, within: 0..<count)
        #expect(range.frameCount == count)
    }
}
