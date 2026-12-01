import AVFAudio
import Testing
@testable import AUdit

struct TrackPositionTests {
    @Test func stereoPanCanMoveAnIsolatedChannelAcrossCentre() {
        let matrix = TrackPan(gainDB: 0, pan: -1, stereo: true)
        let positioned = matrix.apply(0, 0.75)
        #expect(positioned.0 > 0 && positioned.1 == 0)
        // The older balance route attenuates the isolated right channel, while stereo positioning moves it
        // across center. A single active input makes the two behaviors distinguishable.
        let legacy = TrackPan(gainDB: 0, pan: -1, stereo: false).apply(0, 0.75)
        #expect(legacy.0 == 0 && legacy.1 == 0)
    }

    @Test func scopedInsertDrySideAccountsForWetLatencyAcrossBlocks() throws {
        let route = try MonitorChannelRoute(side: 1, latency: 0.002, rate: 1000, maxFrames: 4)
        var left: [Float] = [1, 2, 3, 4], right: [Float] = [7, 8, 9, 10]
        func run(_ left: inout [Float], _ right: inout [Float]) {
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    route.isolate(l.baseAddress!, r.baseAddress!, frames: 4)
                    #expect(Array(l) == Array(r))
                    route.reunite(l.baseAddress!, r.baseAddress!, frames: 4)
                }
            }
        }
        run(&left, &right)
        #expect(left == [0, 0, 1, 2] && right == [7, 8, 9, 10])
        left = [5, 6, 7, 8]
        run(&left, &right)
        #expect(left == [3, 4, 5, 6])
    }

    @Test(arguments: [false, true])
    func monitoredStereoPlacementMatchesRenderedTrack(withRightInsert: Bool) async throws {
        try await MonitorFixture().compare(withRightInsert: withRightInsert)
    }

    @Test func depthAddsShortEarlyReflectionsAndNeutralIsAnExactBypass() throws {
        let audio = try AudioClip(samples: [[1], [0]], sampleRate: 48_000)
        let front = try TrackDepth(distance: 0, rate: audio.sampleRate).render(audio)
        #expect(front.frameCount == 1 && front.interleaved(0..<1) == [1, 0])
        let back = try TrackDepth(distance: 1, rate: audio.sampleRate).render(audio)
        #expect(back.frameCount > 1056 && back.frameCount < 1200)
        #expect(back.samples(channel: 0, in: 432..<433)[0] > 0.01)
        #expect(back.samples(channel: 1, in: 1056..<1057)[0] > 0.01)
        #expect(back.samples(channel: 1, in: 1040..<1056).allSatisfy { abs($0) < 0.000001 })
    }

    private actor MonitorFixture {
        func compare(withRightInsert: Bool) async throws {
            let samples: [[Float]] = [
                (0..<1024).map { Float(sin(Double($0) * 0.03) * 0.25) },
                (0..<1024).map { Float(cos(Double($0) * 0.15) * 0.75) }
            ]
            let clip = try AudioClip(samples: samples, sampleRate: 48_000)
            let key = UUID()
            var track = TimelineTrack(name: "Stereo", regions: [.init(asset: key, name: "Stereo", start: 0, source: 0..<1024)],
                                      gainDB: -3, pan: -0.4, format: .stereo)
            track.depth = 0.7
            if withRightInsert {
                let delay = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                             subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
                track.inserts = [PluginInsert(descriptor: delay, channelTarget: .right, parameters: [
                    String(kDelayParam_DelayTime): 0.005, String(kDelayParam_Feedback): 0, String(kDelayParam_WetDryMix): 100
                ])]
            }
            let project = TimelineProject(tracks: [track], assets: [key: clip])
            let offline = try await TimelineMixer.render(project)
            let monitor = InputMonitor()
            defer { monitor.stop() }
            let route = RecordingRoute(source: .system, firstChannel: 0, channels: 2)
            let input = ArmedInput(track: track.id, route: route, monitors: true, gainDB: track.gainDB, pan: track.pan,
                                   stereoPanning: true, depth: track.depth, format: .stereo, inserts: track.inserts)
            let pipe = MonitorPipe(track: track.id, first: 0, count: 2, monitored: true)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            try monitor.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            try await monitor.prepare([input], pipes: [pipe], rate: 48_000)
            let interleaved = clip.interleaved(0..<1024).map(Float.init)
            pipe.receive(interleaved, frames: 1024, inputChannels: 2)
            try monitor.start()
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
            for start in stride(from: 0, to: min(offline.frameCount, 3072), by: 512) {
                #expect(try monitor.engine.renderOffline(512, to: buffer) == .success)
                let data = try #require(buffer.floatChannelData)
                for channel in 0..<2 {
                    let expected = offline.samples(channel: channel, in: start..<(start + 512))
                    let maximumError = expected.indices.map { abs(data[channel][$0] - expected[$0]) }.max() ?? 1
                    let worst = expected.indices.max { abs(data[channel][$0] - expected[$0]) < abs(data[channel][$1] - expected[$1]) } ?? 0
                    #expect(maximumError < 0.00001, "Channel \(channel), frame \(start + worst), live \(data[channel][worst]), offline \(expected[worst]).")
                }
            }
        }
    }
}
