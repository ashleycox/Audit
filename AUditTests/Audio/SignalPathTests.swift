import AVFAudio
import Testing
@testable import AUdit

/// Exercise the same conversion, playback, mix and encoding paths an editor
/// uses. No microphone, installed plug-in, speaker or personal file is needed.
struct SignalPathTests {
    @Test(arguments: [44_100, 48_000])
    func downsamplingPreservesPhaseAndSuppressesUltrasonicEnergy(_ target: Int) throws {
        // Different signals on each channel expose crosstalk as well as
        // aliasing. A quarter second spans multiple converter input blocks.
        let inputRate = 96_000
        func tone(_ frequency: Double) -> [Float] {
            (0..<(inputRate / 4)).map { Float(0.5 * sin(2 * .pi * frequency * Double($0) / Double(inputRate))) }
        }
        let source = try AudioClip(samples: [tone(1_000), tone(32_000)], sampleRate: Double(inputRate))
        let result = try source.converted(toSampleRate: Double(target), channels: 2)
        try #require(result.frameCount == target / 4 && result.channelCount == 2)
        // Ignore filter transients at the ends, but keep every internal join.
        let interior = 512..<(result.frameCount - 512)
        let audible = result.samples(channel: 0, in: interior)
        let rejected = result.samples(channel: 1, in: interior)
        var error = 0.0
        var residual = 0.0
        for i in audible.indices {
            let reference = 0.5 * sin(2 * .pi * 1_000 * Double(i + interior.lowerBound) / Double(target))
            let difference = Double(audible[i]) - reference
            error += difference * difference
            residual += Double(rejected[i]) * Double(rejected[i])
        }
        #expect(sqrt(error / Double(interior.count)) < 0.0001)
        #expect(sqrt(residual / Double(interior.count)) < 0.0001)
    }

    @Test func repeatedEditPreviewKeepsEverySampleAtJoinsAndPauses() async throws {
        // Deliberately choose lengths that do not divide the buffer size.
        // A shortened final callback is part of this sequence, too.
        let samples = (0..<12_000).map { Float(($0 % 1151) - 575) / 1024 }
        let clip = try AudioClip(samples: [samples, samples.map { -$0 }], sampleRate: 48_000)
        let id = UUID()
        let track = TimelineTrack(name: "Edit", regions: [
            .init(asset: id, name: "Take", start: 0, source: 0..<clip.frameCount)
        ])
        let source = try await TimelinePlaybackSource.prepare(.init(tracks: [track], assets: [id: clip]))
        let pass = [593..<4097, 8191..<9102]
        let sequence = try PlaybackSequence.repeating(pass, count: 3, pauseFrames: 37,
                                                      intro: 500..<593, tail: 9102..<9250)
        var expected = Array(samples[500..<593])
        for i in 0..<3 {
            if i > 0 { expected += repeatElement(0, count: 37) }
            for slice in pass { expected += samples[slice] }
        }
        expected += samples[9102..<9250]
        #expect(sequence.streamLength == expected.count)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: clip.sampleRate, channels: 2))
        let timeline = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 719))
        for start in stride(from: 0, to: expected.count, by: 719) {
            let count = min(719, expected.count - start)
            let wave = try #require(AudioTransport.buffer(clip: clip, sequence: sequence, offset: start,
                                                          length: count, format: format, selectedChannels: nil))
            timeline.frameLength = UInt32(count)
            try #require(try source.fill(timeline, sequence: sequence, offset: start))
            for output in [wave, timeline] {
                let data = try #require(output.floatChannelData)
                let reference = expected[start..<(start + count)]
                #expect(UnsafeBufferPointer(start: data[0], count: count).elementsEqual(reference))
                #expect(UnsafeBufferPointer(start: data[1], count: count).elementsEqual(reference.lazy.map { -$0 }))
            }
        }
    }

    /// A short FM phrase with a separate bass line. Each note has a short
    /// attack and release so playback discontinuities are easy to hear.
    private func phrase(_ notes: [Double]) throws -> AudioClip {
        let frames = 12_000
        var samples = [Float]()
        for frequency in notes {
            for frame in 0..<frames {
                let t = Double(frame) / 48_000
                let phase = 2 * Double.pi * frequency * t
                let envelope = min(1, Double(min(frame, frames - frame - 1)) / 240) * exp(-6 * t)
                let value = 0.28 * envelope * sin(phase + 1.1 * envelope * sin(phase * 2))
                samples.append(Float(value))
            }
        }
        return try AudioClip(samples: [samples], sampleRate: 48_000)
    }

    @Test func automatedMixMatchesTransportAndReopenedPCM() async throws {
        let melody = try phrase([330, 392, 494, 587, 523, 494, 392, 330, 294, 392, 330, 262])
        let bass = try phrase([82, 82, 98, 98, 131, 131, 98, 98, 73, 73, 65, 65])
        let a = UUID(), b = UUID()
        let range = 0..<melody.frameCount
        let pan = MixEnvelope(points: [.init(frame: 0, value: -0.7, ramp: .smooth),
                                      .init(frame: 72_045, value: 0.7), .init(frame: 143_999, value: 0)])
        let lead = TimelineTrack(name: "Melody", regions: [.init(asset: a, name: "FM", start: 0, source: range)],
                                 format: .mono, automation: .init(pan: pan))
        let low = TimelineTrack(name: "Bass", regions: [.init(asset: b, name: "Bass", start: 0, source: range)],
                                gainDB: -6, format: .mono)
        let project = TimelineProject(tracks: [lead, low], assets: [a: melody, b: bass], masterGainDB: -1)
        let source = try await TimelinePlaybackSource.prepare(project)
        let mix = try await TimelineMixer.render(project)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try AudioFiles.write(mix, to: file, settings: .init(encoding: .wave, sampleType: .int16))
        let output = try AudioFiles.read(file)
        try #require(output.frameCount == range.count && output.channelCount == 2 && output.sampleRate == 48_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2027))
        var peakError: Float = 0
        var peak: Float = 0
        for start in stride(from: 0, to: range.count, by: 2027) {
            let block = start..<min(start + 2027, range.count)
            buffer.frameLength = UInt32(block.count)
            try #require(try source.fill(buffer, within: block))
            let playback = try #require(buffer.floatChannelData)
            for side in 0..<2 {
                let reopened = output.samples(channel: side, in: block)
                for i in reopened.indices {
                    let sample = playback[side][i]
                    guard sample.isFinite else {
                        Issue.record("Non-finite sample at frame \(start + i)")
                        return
                    }
                    peak = max(peak, abs(sample))
                    peakError = max(peakError, abs(reopened[i] - sample))
                }
            }
        }
        #expect(peak > 0.2 && peak < 0.5)
        #expect(peakError <= 1.0 / 32768)
        // Save the generated example only when a listening run requests it.
        if let folder = ProcessInfo.processInfo.environment["AUDIT_LISTENING"] {
            try Data(contentsOf: file).write(to: URL(filePath: folder).appending(path: "audit-demo.wav"), options: .atomic)
        }
    }
}

extension SignalPathTests {
    @Test(arguments: ["playhead", "end"])
    func plugInPreviewIncludesAnEchoFromBeforeTheListeningWindow(_ position: String) async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(position, forKey: "effectPreviewPosition")
        defaults.set(0.02, forKey: "effectPreviewSeconds")
        let options = EffectPreviewOptions(defaults: defaults)
        let count = 14_011, playhead = 9_100
        let range = options.range(count: count, rate: 48_000, playhead: playhead)
        var samples = [Float](repeating: 0, count: count)
        // The fixture's echo arrives 317 samples later. Resetting its delay
        // line at the preview start would erase the return at local frame 7.
        samples[range.lowerBound - 310] = 0.5
        samples[count - 1] = 0.25
        let clip = try AudioClip(samples: [samples, samples], sampleRate: 48_000)
        let audition = PluginAudition(audio: clip, channels: [0, 1], playhead: playhead, options: options)
        let echo = try await TestVST.echo.insert()
        let preview = try await audition.render(original: false, context: false, chain: [echo], tail: .include)
        let full = try await PluginRenderer.render(clip, inserts: [echo], includeTails: true)
        let end = position == "end" ? full.frameCount : range.upperBound
        let expected = full.interleaved(range.lowerBound..<end)
        try #require(expected[14] != 0)
        try #require(preview.frameCount == end - range.lowerBound)
        #expect(preview.interleaved(0..<preview.frameCount).elementsEqual(expected))
    }

    @Test func bypassedChainMatchesTheUnprocessedSelectionExactly() async throws {
        let clip = try phrase([220, 330, 440])
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("playhead", forKey: "effectPreviewPosition")
        defaults.set(0.1, forKey: "effectPreviewSeconds")
        let audition = PluginAudition(audio: clip, channels: [0], playhead: 12_301, options: .init(defaults: defaults))
        var echo = try await TestVST.echo.insert()
        echo.bypassed = true
        let original = try await audition.render(original: true, context: false, chain: [echo])
        let bypass = try await audition.render(original: false, context: false, chain: [echo])
        let expected = clip.interleaved(12_301..<17_101)
        #expect(original.frameCount == 4_800 && bypass.frameCount == 4_800)
        #expect(original.interleaved(0..<original.frameCount).elementsEqual(expected))
        #expect(bypass.interleaved(0..<bypass.frameCount).elementsEqual(expected))
    }

    @Test func scopedInsertPreservesDrySamplesAndOffsetsExcerptMarkers() async throws {
        let frames = 22_557
        let values = (0..<frames).flatMap { frame in [Double(frame) / 70_001, sin(Double(frame) * 0.09) / 4] }
        var clip = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: frames, rate: 48_000, channels: 2)
        clip.cuePoints = [.init(frame: 100, name: "Lead"), .init(frame: 11_023, name: "Verse")]
        clip.namedRanges = [try #require(TimelineNamedRange(name: "Chorus", frames: 8_100..<10_005))]
        var insert = try await TestVST.gain(percent: 50).insert()
        insert.channelTarget = .right
        let full = try await PluginRenderer.render(clip, inserts: [insert])
        #expect(full.cuePoints == clip.cuePoints)
        #expect(full.namedRanges == clip.namedRanges)
        let range = 8_211..<17_911
        let part = try await PluginRenderer.render(clip, inserts: [insert], within: range)
        let original = clip.sliced(range)
        #expect(part.cuePoints == original.cuePoints)
        #expect(part.namedRanges == original.namedRanges)
        try #require(part.frameCount == range.count)
        let samples = part.interleaved(0..<part.frameCount)
        #expect(samples.elementsEqual(full.interleaved(range)))
        // The untouched side carries precision beyond a Float32 round trip.
        #expect(stride(from: 0, to: samples.count, by: 2).allSatisfy { samples[$0] == values[range.lowerBound * 2 + $0] })
    }

    @Test func repeatedRateConversionKeepsDurationAndChannelPhase() throws {
        let frames = 48_000
        let tone = (0..<frames).map { Float(0.25 * sin(2 * .pi * 1_237 * Double($0) / Double(frames))) }
        var signal = try AudioClip(samples: [tone, tone.map { -$0 }], sampleRate: Double(frames))
        for _ in 0..<5 {
            signal = try signal.converted(toSampleRate: 44_100, channels: 2)
            try #require(signal.frameCount == 44_100)
            signal = try signal.converted(toSampleRate: 48_000, channels: 2)
            try #require(signal.frameCount == frames)
        }
        let interior = 1_024..<(frames - 1_024)
        let left = signal.samples(channel: 0, in: interior)
        let right = signal.samples(channel: 1, in: interior)
        let error = zip(left, tone[interior]).map { abs($0 - $1) }
        #expect(zip(left, right).allSatisfy { $0 == -$1 })
        #expect(error.allSatisfy { $0 < 0.001 })
    }

    @Test func inContextDelayPreviewMatchesApplyAndKeepsTheOtherChannel() async throws {
        let melody = try phrase([262, 330, 392, 494, 440])
        let bass = try phrase([65, 82, 98, 98, 110])
        let range = 0..<melody.frameCount
        let source = try AudioClip(samples: [melody.samples(channel: 0, in: range), bass.samples(channel: 0, in: range)],
                                   sampleRate: 48_000)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 2))
        let sequence = try PlaybackSequence.repeating([12_000..<source.frameCount], count: 4, pauseFrames: 0, intro: 0..<12_000)
        let loop = try AudioClip.make(frames: sequence.streamLength, sampleRate: source.sampleRate, channels: 2) { block in
            let pcm = try #require(AudioTransport.buffer(clip: source, sequence: sequence, offset: block.lowerBound,
                                                         length: block.count, format: format, selectedChannels: nil))
            let planes = try #require(pcm.floatChannelData)
            return (0..<2).map { Array(UnsafeBufferPointer(start: planes[$0], count: block.count)) }
        }
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("playhead", forKey: "effectPreviewPosition")
        defaults.set(2.0, forKey: "effectPreviewSeconds")
        let excerpt = 24_000..<120_000
        let audition = PluginAudition(audio: loop, channels: [0], playhead: excerpt.lowerBound, options: .init(defaults: defaults))
        // One beat of delay brings the preceding note into the first beat of
        // the preview. Only the melody is processed. The bass stays in place.
        let descriptor = PluginDescriptor(name: "Delay", manufacturer: "Apple", type: kAudioUnitType_Effect,
                                          subtype: kAudioUnitSubType_Delay, vendor: kAudioUnitManufacturer_Apple)
        let delay = PluginInsert(descriptor: descriptor, parameters: [
            String(kDelayParam_DelayTime): 0.25, String(kDelayParam_Feedback): 0, String(kDelayParam_WetDryMix): 45
        ])
        let dry = try await audition.render(original: true, context: true, chain: [delay])
        let wet = try await audition.render(original: false, context: true, chain: [delay])
        let applied = try await PluginRenderer.render(loop.selectingChannels([0]), inserts: [delay])
        try #require(dry.frameCount == excerpt.count && wet.frameCount == excerpt.count)
        let span = 0..<excerpt.count
        #expect(dry.interleaved(span).elementsEqual(loop.interleaved(excerpt)))
        #expect(wet.samples(channel: 1, in: span).elementsEqual(loop.samples(channel: 1, in: excerpt)))
        let rendered = wet.samples(channel: 0, in: span)
        let reference = applied.samples(channel: 0, in: excerpt)
        #expect(zip(rendered, reference).allSatisfy { abs($0 - $1) < 0.000001 })
        #expect(zip(rendered, dry.samples(channel: 0, in: span)).contains { abs($0 - $1) > 0.05 })
        if let folder = ProcessInfo.processInfo.environment["AUDIT_LISTENING"] {
            for (name, clip) in [("audit-loop", loop), ("audit-before", dry), ("audit-delay", wet)] {
                let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
                defer { try? FileManager.default.removeItem(at: file) }
                try AudioFiles.write(clip, to: file, settings: .init(encoding: .wave, sampleType: .int16))
                try Data(contentsOf: file).write(to: URL(filePath: folder).appending(path: name + ".wav"), options: .atomic)
            }
        }
    }
}
