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

extension TrackPositionTests {
    @Test func envelopesAreSampleAccurateAcrossSeeksAndRippleEdits() throws {
        var envelope = MixEnvelope()
        envelope.set(.init(frame: 0, value: 0))
        envelope.set(.init(frame: 100, value: -20, ramp: .hold))
        envelope.set(.init(frame: 200, value: -5))
        #expect(envelope.value(50, fallback: 0) == -10)
        #expect(envelope.value(199, fallback: 0) == -20)
        #expect(envelope.value(200, fallback: 0) == -5)
        try envelope.move(100, to: 101)
        #expect(throws: TimelineFailure.self) { try envelope.move(101, to: 200) }
        let value = envelope.value(80, fallback: 0)
        envelope.ripple(50..<80)
        #expect(abs(envelope.value(50, fallback: 0) - value) < 0.00001)
        #expect(envelope.points.last?.frame == 170)
        envelope.bypass = true
        #expect(envelope.value(50, fallback: 3) == 3)
    }

    @Test func nearbyDucksShareOneAttackAndRelease() throws {
        var lane = MixEnvelope()
        try lane.duck([40..<60, 70..<90], by: -12, fade: 10, duration: 100)
        #expect(lane.points.map(\.frame) == [30, 40, 90, 100])
        #expect(lane.value(35, fallback: 0) == -6)
        #expect(lane.value(65, fallback: 0) == -12)
        #expect(lane.value(95, fallback: 0) == -6)
    }

    @Test func effectBlendKeepsCompensatedTails() throws {
        let dry = try AudioClip(samples: [[0.5, 0.5], [-0.5, -0.5]], sampleRate: 8000)
        let wet = try AudioClip(samples: [[1, 1, 0.75], [1, 1, 0.25]], sampleRate: 8000)
        var mix = TrackAutomation()
        mix.wet.set(.init(frame: 0, value: 0))
        mix.wet.set(.init(frame: 2, value: 100))
        let output = try mix.blend(dry: dry, processed: wet)
        #expect(output.interleaved(0..<3) == [0.5, -0.5, 0.75, 0.25, 0.75, 0.25])
    }

    @Test func busSendPlaybackStemAndArchiveUseTheSameAutomatedMix() async throws {
        let id = UUID()
        let audio = try AudioClip(samples: [Array(repeating: 0.2, count: 4096)], sampleRate: 8000)
        var source = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "Take", start: 0, source: 0..<4096)])
        let bus = TimelineTrack(name: "Group", gainDB: -6)
        let aux = TimelineTrack(name: "Return", pan: 1)
        var routing = TrackAutomation(output: bus.id, sends: [aux.id: -12])
        routing.gain.set(.init(frame: 0, value: 0))
        routing.gain.set(.init(frame: 4095, value: -10))
        routing.pan.set(.init(frame: 0, value: -1))
        routing.pan.set(.init(frame: 4095, value: 1))
        source.automation = routing
        var project = TimelineProject(sampleRate: 8000, tracks: [source, bus, aux], assets: [id: audio])
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(project, to: url)
        let saved = try TimelineArchive.read(from: url)
        #expect(saved.tracks[0].automation == routing)
        let audioSource = try await TimelinePlaybackSource.prepare(saved)
        let playback = try audioSource.planes(within: 0..<4096, metering: true)
        let mix = try await TimelineMixer.render(saved)
        let export = ExportSource.timeline(saved, [source.id])
        let item = try #require(try export.items(scope: .stems, documentName: "Voice").first)
        let stem = try await TimelineMixer.renderStem(export.scopedMix(saved, ids: [source.id], scope: .stems, item: item))
        #expect(stem.interleaved(0..<4096) == mix.interleaved(0..<4096))
        for i in 0..<2 { #expect(mix.samples(channel: i, in: 0..<4096) == playback.audio[i]) }
        let first = Double(playback.audio[0][0])
        #expect(abs(first - 0.2 * pow(10, -6.0 / 20)) < 0.00001)
        let last = Double(playback.audio[1][4095])
        #expect(abs(last - 0.2 * (pow(10, -16.0 / 20) + pow(10, -22.0 / 20))) < 0.00001)
        project.tracks[0].automation?.pan.bypass = true
        #expect(!audioSource.matches(project))
        project.tracks[1].automation = .init(output: source.id)
        #expect(throws: TimelineFailure.self) { try project.validate() }
    }
}

extension TrackPositionTests {
    @Test func aMissingBusFailsValidationButAnIsolatedTrackStillPlays() throws {
        let bus = TimelineTrack(name: "Music")
        var voice = TimelineTrack(name: "Voice")
        voice.automation = TrackAutomation(output: bus.id)
        var project = TimelineProject(sampleRate: 8000, tracks: [voice, bus], assets: [:])
        let isolated = project.trackMix([voice.id], honourAudibility: false)
        try isolated.validateRouting()
        #expect(isolated.tracks.first?.automation?.output == nil)
        project.tracks.removeLast()
        #expect(throws: TimelineFailure.self) { try project.validate() }
        project.tracks[0].automation = TrackAutomation(sends: [bus.id: -6])
        #expect(throws: TimelineFailure.self) { try project.validate() }
    }

    @Test func splittingPrintsPanAndGainOnceAndKeepsPostFaderSends() async throws {
        let asset = UUID()
        let clip = try AudioClip(samples: [Array(repeating: 0.35, count: 500), Array(repeating: -0.15, count: 500)], sampleRate: 8000)
        var source = TimelineTrack(name: "Stereo", regions: [.init(asset: asset, name: "Take", start: 0, source: 0..<500)], format: .stereo)
        let bus = TimelineTrack(name: "Group", gainDB: -9)
        let aux = TimelineTrack(name: "Parallel", gainDB: -3)
        var mix = TrackAutomation(output: bus.id, sends: [aux.id: -14])
        mix.pan.set(.init(frame: 0, value: -0.4))
        mix.pan.set(.init(frame: 470, value: 0.2))
        mix.gain.set(.init(frame: 350, value: -3))
        mix.send.set(.init(frame: 150, value: -1))
        mix.send.set(.init(frame: 389, value: 4))
        source.automation = mix
        let project = TimelineProject(sampleRate: 8000, tracks: [source, bus, aux], assets: [asset: clip])
        let expected = try await TimelineMixer.render(project).interleaved(0..<500)
        for layout in [TrackFormat.mono, .stereo] {
            let (split, children) = try await project.splitting(source.id, into: layout, unavailable: [])
            try split.validate()
            for track in split.tracks where children.contains(track.id) {
                #expect(track.automation?.send == mix.send)
                #expect(track.automation?.output == bus.id)
                #expect(track.automation?.sends == mix.sends)
            }
            let actual = try await TimelineMixer.render(split).interleaved(0..<500)
            #expect(actual.count == expected.count)
            let difference = zip(actual, expected).map { abs($0 - $1) }.max() ?? 1
            #expect(difference < 0.000001)
        }
    }

    @Test func combinePreservesMutedGroupAndRefusesToBreakBusLinks() async throws {
        let id = UUID()
        let audio = try AudioClip(samples: [Array(repeating: 0.2, count: 100)], sampleRate: 8000)
        let group = TimelineTrack(name: "Muted group", muted: true)
        var voice = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "Take", start: 0, source: 0..<100)])
        voice.automation = TrackAutomation(output: group.id)
        let music = TimelineTrack(name: "Music", regions: [.init(asset: id, name: "Theme", start: 0, source: 0..<100)])
        let project = TimelineProject(sampleRate: 8000, tracks: [voice, group, music], assets: [id: audio])
        #expect(!project.routesContained(in: [voice.id, music.id]))
        #expect(!project.routesContained(in: [music.id, group.id]))
        await #expect(throws: TimelineFailure.self) {
            _ = try await project.combining([voice.id, music.id], unavailable: [])
        }
        let (combined, track) = try await project.combining([voice.id, group.id], unavailable: [])
        let reference = try await TimelineMixer.render(project).interleaved(0..<100)
        let rendered = try await TimelineMixer.render(combined).interleaved(0..<100)
        #expect(rendered == reference)
        let (restored, _) = try combined.restoringSources(of: track)
        try restored.validate()
        #expect(restored.tracks.first?.automation?.output == group.id)
    }
}

extension TrackPositionTests {
    @Test func analysisRequiresNewSamplesAfterChangingAnEnvelopeOrSoloingASendReturn() throws {
        let asset = UUID()
        let clip = try AudioClip(samples: [Array(repeating: 0.2, count: 100)], sampleRate: 8000)
        let bus = TimelineTrack(name: "Return")
        var voice = TimelineTrack(name: "Voice", regions: [.init(asset: asset, name: "Speech", start: 0, source: 0..<100)])
        var automation = TrackAutomation(sends: [bus.id: -4])
        automation.gain.set(.init(frame: 20, value: -1))
        voice.automation = automation
        let before = TimelineProject(sampleRate: 8000, tracks: [voice, bus], assets: [asset: clip])
        let passage = 40..<65
        var changed = before
        changed.tracks[0].automation?.gain.set(.init(frame: 20, value: -12))
        #expect(TimelineAnalysisSpanMap(from: before, to: changed, track: voice.id).relocated(passage) == nil)
        #expect(TimelineAnalysisSpanMap(from: before, to: changed, track: nil).relocated(passage) == nil)
        var solo = before
        solo.tracks[1].solo = true
        #expect(TimelineAnalysisSpanMap(from: before, to: solo, track: nil).relocated(passage) == nil)
        // Solo changes what reaches the master. A selected input stem is
        // still the same signal, as is a project with a renamed strip.
        #expect(TimelineAnalysisSpanMap(from: before, to: solo, track: voice.id).relocated(passage) == passage)
        var renamed = before
        renamed.tracks[0].name = "Presenter"
        #expect(TimelineAnalysisSpanMap(from: before, to: renamed, track: nil).relocated(passage) == passage)
    }
}
