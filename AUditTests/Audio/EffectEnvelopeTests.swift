import Foundation
import Testing
@testable import AUdit

struct EffectEnvelopeTests {
    @Test func arbitraryEnvelopePointsSurviveChainsAndOldScalarPresets() async throws {
        var values: [String: Double] = [:]
        let points = [EnvelopePoint(0, 0), EnvelopePoint(25, -6), EnvelopePoint(75, 6), EnvelopePoint(100, 0)]
        EffectEnvelope.volume.write(points, to: &values)
        let input = try AudioClip(samples: [[1, 1, 1, 1, 1]], sampleRate: 48000)
        let chain = [BuiltInStep(title: CatalogEffect.shapeVolume.rawValue, values: values)]
        let copy = try JSONDecoder().decode([BuiltInStep].self, from: JSONEncoder().encode(chain))
        let result = try await EffectChainWindow.render(input, chain: copy, clipboard: nil)
        // A unit-amplitude input makes each output sample the applied gain. Frame two falls halfway between
        // the -6 dB and +6 dB points, so interpolation should return unity gain.
        let actual = result.interleaved(0..<5)
        for (sample, db) in zip(actual, [0.0, -6, 0, 6, 0]) { #expect(abs(sample - pow(10, db / 20)) < 1e-10) }
        #expect(try EffectEnvelope.volume.read(["middle": -14, "position": 40]).value(at: 40) == -14)
        #expect(try EffectEnvelope.spectrum.read(["band_125": -8]).value(at: 125) == -8)
        let stereo = try AudioClip(samples: [[1, 1], [1, 1]], sampleRate: 48_000)
        let old = try await WaveEffect.pan.render(stereo, values: ["value": -50], clipboard: nil)
        #expect(old.interleaved(0..<2) == [1, 0.5, 1, 0.5])
    }

    @Test func renamingCollidingEffectPresetsKeepsBothValuesAndTheSelectedStartingPreset() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // The first version's portable identifier contains the original factory label.
        let legacyMenuID = "menu/Q2hhbmdlIFZvbHVtZQ==/R29sZFdhdmU=/Q2hvb3Nl"
        let legacyLabel = try #require(ShortcutTarget(id: legacyMenuID)?.title.components(separatedBy: " › ").last?.components(separatedBy: " — ").first)
        let old = legacyLabel + " Podcast"
        defaults.set([old: ["value": -9.0], "Default Podcast": ["value": 3.0],
                      legacyLabel + " Default": ["value": -5.0]], forKey: "effect.presets.Change Volume")
        defaults.set("preset." + old, forKey: "effect.start.Change Volume")
        for _ in 0..<2 {
            var migration = PresetNameMigration(defaults: defaults)
            EffectPresetStore.migratePresetNames(in: defaults, migration: &migration)
            migration.save(in: defaults)
            let presets = EffectPresetStore.userPresets(for: .basic(.gain), defaults: defaults)
            #expect(presets == ["Default Podcast (Custom)": ["value": -9], "Default Podcast": ["value": 3], "Default (Custom)": ["value": -5]])
            #expect(EffectPreferences.initial(.basic(.gain), channels: 1, defaults: defaults)["value"] == -9)
            #expect(EffectPreferences.initial(.basic(.gain), channels: 1, named: "Default", defaults: defaults)["value"] == 0)
            let target = ShortcutTarget(kind: "control", context: "Change Volume", name: "MenuButton › " + old, action: "Choose")
            let current = ShortcutTarget(kind: "control", context: "Change Volume", name: "MenuButton › Default Podcast (Custom)", action: "Choose")
            #expect(ShortcutTarget.migratingPresetItems(target.id, migration: migration) == [current.id])
        }
    }

    @Test func factorySettingsIncludeReferenceCurvesAndEveryEntryIsUsable() async throws {
        let clip = try AudioClip(samples: [[-1, -0.25, 0, 0.25, 1]], sampleRate: 48_000)
        #expect(EffectPresetStore.reference.values.reduce(0) { $0 + $1.count } == 347)
        #expect(EffectPresetStore.reference.values.filter { $0["Default"] != nil }.count == 38)
        let presets = EffectPresetStore.factory(for: .catalog(.dynamics))
        let distortion = try #require(presets["Clip"])
        #expect(try CatalogEffect.dynamics.render(clip, values: distortion).interleaved(0..<5) == [-0.5, -0.25, 0, 0.25, 0.5])
        for effect in EffectDefinition.all {
            for (name, settings) in EffectPresetStore.factory(for: effect) {
                #expect(effect.accepts(settings, channels: 2), "Invalid preset \(effect.title) / \(name)")
            }
        }
        let parametric = try #require(EffectPresetStore.factory(for: .catalog(.parametric))["10 band"])
        #expect(EffectDefinition.catalog(.parametric).visibleParameters(for: 2, values: parametric).filter { $0.id == "gain" || $0.id.hasSuffix(".gain") }.count == 10)
        #expect(try CatalogEffect.parametric.render(clip, values: parametric).interleaved(0..<5) == clip.interleaved(0..<5))
        let fade = try await WaveEffect.fadeIn.render(clip, values: ["fromGain": -12, "toGain": 0, "fadeLaw": 1], clipboard: nil)
        #expect(abs(fade.interleaved(1..<2)[0] - (-0.25 * pow(10, -9.0 / 20))) < 1e-12)
    }

    @Test func everyReferencePresetProcessesACompatibleSelection() async throws {
        let rate = 48000.0
        let tone = (0..<24000).map { Float(0.15 * sin(Double($0) * 2 * .pi / 96)) }
        let full = try AudioClip(samples: [tone, tone.map { -0.5 * $0 }], sampleRate: rate)
        let excerpt = full.sliced(0..<769)
        for effect in EffectDefinition.all {
            for (name, values) in EffectPresetStore.reference[effect.title] ?? [:] {
                var source = effect.title == CatalogEffect.loudness.rawValue ? full : excerpt
                if effect.title == CatalogEffect.time.rawValue && values["timeInput"] == 1 {
                    // The documented 30-second preset needs at least 7.5 seconds of input.
                    source = try AudioClip.silence(frames: 8192 * 8 + 1, sampleRate: 8192, channels: 2)
                }
                do {
                    let result = try await effect.render(source, values: values, clipboard: excerpt)
                    #expect(result.channelCount == 2)
                    let count = min(1024, result.frameCount)
                    let finite = result.interleaved(0..<count).allSatisfy(\.isFinite)
                    #expect(finite, "Nonfinite samples in \(effect.title) / \(name)")
                } catch {
                    Issue.record("Rendering \(effect.title) / \(name) failed: \(error)")
                }
            }
        }
    }

    @Test func referenceEchoesGateAndSpectralLimiterRespectTheirSettings() async throws {
        var impulse = [Float](repeating: 0, count: 15)
        impulse[0] = 1
        let source = try AudioClip(samples: [impulse], sampleRate: 1000)
        let echoes = try await WaveEffect.echo.render(source, values: ["echoSeries": 1, "echoCount": 2, "value": 10, "wet": 50, "feedback": 0, "tail": 1], clipboard: nil)
        #expect(echoes.frameCount == 35)
        #expect(echoes.interleaved(10..<11) == [0.5] && echoes.interleaved(20..<21) == [0.25])
        let regeneration = try await WaveEffect.echo.render(source, values: ["echoSeries": 1, "echoCount": 2, "value": 10, "wet": 50, "feedback": 50, "tail": 1], clipboard: nil)
        #expect(regeneration.interleaved(20..<21) == [0.5] && regeneration.interleaved(30..<31) == [0.25])
        let clicks = try AudioClip(samples: [[0, 1, 0, 0, 1, 1, 1, 1, 0]], sampleRate: 1000)
        let gated = try await WaveEffect.gate.render(clicks, values: ["attack": 1, "release": 1, "value": -20, "ignoreMS": 3], clipboard: nil)
        #expect(gated.interleaved(0..<9) == [0, 0, 0, 0, 1, 1, 1, 1, 0])
        let tone = try AudioClip(samples: [(0..<4096).map { Float(sin(2 * .pi * Double($0) / 16)) }], sampleRate: 8192)
        let shape = try #require(EffectPresetStore.factory(for: .basic(.noise))["Frequency peak limiter, -60dB"])
        let limited = try await WaveEffect.noise.render(tone, values: shape, clipboard: nil)
        #expect(limited.interleaved(512..<3500).map(abs).max()! < 0.1)
    }

    @Test func timeAlgorithmsPreserveTonePitchStereoPhaseAndCueTimes() async throws {
        let rate = 8192.0, hz = 512.0
        let source = (0..<8193).map { Float(0.5 * sin(2 * .pi * hz * Double($0) / rate)) }
        var clip = try AudioClip(samples: [source, source.map { -$0 }], sampleRate: rate)
        clip.cueFrames = [0, 4096, 8193]
        for settings in [["timeAlgorithm": 1.0], ["timeAlgorithm": 2], ["timeAlgorithm": 2, "synthPhase": 1],
                         ["timeAlgorithm": 2, "stn": 1], ["timeAlgorithm": 2, "synthPhase": 1, "stn": 1]] {
            for speed in [50.0, 200] {
                let render = try CatalogEffect.time.render(clip, values: settings.merging(["speed": speed, "fftSize": 512, "overlap": 8, "searchMS": 20]) { _, new in new })
                #expect(render.frameCount == Int((8193 / (speed / 100)).rounded()))
                #expect(render.cueFrames == [0, Int(4096 / (speed / 100)), render.frameCount])
                let region = render.interleaved(1300..<3348)
                let left = stride(from: 0, to: region.count, by: 2).map { region[$0] }
                let crossings = zip(left, left.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
                #expect(abs(Double(crossings) * rate / 2048 - hz) <= 8)
                #expect(left.map(abs).max()! > 0.15)
                #expect(stride(from: 0, to: region.count, by: 2).allSatisfy { abs(region[$0] + region[$0 + 1]) < 0.001 }, "Settings \(settings), tempo \(speed)")
            }
        }
        let settings = try #require(EffectPresetStore.factory(for: .catalog(.pitch))["75%, tempo unchanged"])
        let lowered = try CatalogEffect.pitch.render(clip, values: settings)
        #expect(lowered.frameCount == clip.frameCount && lowered.cueFrames == clip.cueFrames)
        let analysis = try await SpectralProcessor.analyze(lowered, channel: 0, size: 1024, percent: 50)
        #expect(analysis.measurement(at: 384)!.db > analysis.measurement(at: 512)!.db + 16)
    }

    @Test func editsSynchronizeBandsAndPreserveStoredGraphRange() throws {
        let effect = EffectDefinition.catalog(.multiband)
        let param = try #require(effect.parameters(for: 2).first { $0.id == "midRatio" })
        var settings = ["linkBandSettings": 1.0]
        effect.assignParameter(param, value: 9, to: &settings)
        #expect(["low", "mid", "high", "upper"].allSatisfy { settings[$0 + "Ratio"] == 9 })
        settings["linkBandSettings"] = 0
        effect.assignParameter(param, value: 1, to: &settings)
        #expect(settings["midRatio"] == 1 && settings["highRatio"] == 9)
        let narrow = try #require(EffectPresetStore.factory(for: .catalog(.spectrum))["5dB gain range"])
        #expect(narrow["graphMin"] == -5 && narrow["graphMax"] == 5)
    }

    @Test func invalidAndEmptyInputsAreBounded() async throws {
        let one = try AudioClip(samples: [[1]], sampleRate: 48_000)
        for values in [["curve.count": Double.infinity], ["curve.count": -1.0],
                       ["curve.count": 2.0, "curve.0.x": 0, "curve.0.y": 1, "curve.1.x": 0, "curve.1.y": 10]] {
            #expect(throws: AudioEditError.self) { try CatalogEffect.shapeVolume.render(one, values: values) }
        }
        await #expect(throws: AudioEditError.self) { try await WaveEffect.echo.render(one, values: ["value": .infinity], clipboard: nil) }
        await #expect(throws: AudioEditError.self) { try await WaveEffect.noise.render(one, values: ["fftSize": 513], clipboard: nil) }
        #expect(try await WaveEffect.noise.render(.empty, values: [:], clipboard: nil).frameCount == 0)
        let octave = try CatalogEffect.pitch.render(one, values: ["semitones": 24, "spectralPitch": 1, "preserveTempo": 1])
        #expect(octave.frameCount == 1 && octave.interleaved(0..<1) == [1])
        let nope = EffectDefinition.basic(.noise)
        #expect(nope.requiresClipboard([:]))
        #expect(!nope.requiresClipboard(["profile": 3]))
        #expect(!EffectDefinition.basic(.pan).accepts([:], channels: 1))
    }

    @Test func eachNoiseProfileRemovesEnergyAndReconstructsTheInput() async throws {
        let samples = (0..<5003).map { Float(0.05 * sin(2 * .pi * Double($0) / 16)) }
        var input = try AudioClip(samples: [samples], sampleRate: 8_000)
        input.cueFrames = [2, 4000]
        // Run the same signal through every profile mode and capture both clean and removed output. Summing
        // their samples gives a common check across profile-specific setup.
        for mode in [0.0, 1, 2, 3] {
            var values = ["value": 160.0, "profile": mode, "fftSize": 512, "overlap": 4, "time": 100]
            if mode == 3 { EffectEnvelope.noise.write([EnvelopePoint(20, -28), EnvelopePoint(4000, -28)], to: &values) }
            let reference = mode == 0 ? input.sliced(0..<1000) : nil
            let clean = try await WaveEffect.noise.render(input, values: values, clipboard: reference)
            values["noiseOnly"] = 1
            let removed = try await WaveEffect.noise.render(input, values: values, clipboard: reference)
            #expect(clean.cueFrames == input.cueFrames)
            #expect(removed.frameCount == samples.count)
            let a = clean.interleaved(0..<samples.count), b = removed.interleaved(0..<samples.count)
            #expect(b.contains(where: { abs($0) > 0.00001 }))
            #expect(zip(zip(a, b), samples).allSatisfy { abs(($0.0 + $0.1) - Double($1)) < 1e-7 })
        }
    }

    @Test func spectrumMeasurementsFollowTheChosenChannelAndTime() async throws {
        let samples = (0..<1024).map { Float(0.5 * cos(2 * .pi * Double($0) / 16)) }
        let zero = [Float](repeating: 0, count: 1024)
        let source = try AudioClip(samples: [samples + zero, zero + samples], sampleRate: 8192)
        let beginning = try await SpectralProcessor.analyze(source, channel: 0, size: 1024, percent: 0)
        let end = try await SpectralProcessor.analyze(source, channel: 1, size: 1024, percent: 100)
        for result in [beginning, end] {
            let reading = try #require(result.measurement(at: 511))
            #expect(reading.hz == 512 && abs(reading.db + 6.0206) < 0.01)
            #expect(result.measurement(at: 8192) == nil)
        }
        let quiet = try await SpectralProcessor.analyze(source, channel: 0, size: 1024, percent: 100)
        #expect(quiet.measurement(at: 512)?.db == -160)
    }

    @Test func modulationAndCensorUseTheClipboardAcrossRenderBlocks() throws {
        let count = 16_401
        let dry = try AudioClip(samples: [[Float](repeating: 0.5, count: count)], sampleRate: 48_000)
        let reference = try AudioClip(samples: [[1, -1, 0.5]], sampleRate: 48_000)
        let censored = try CatalogEffect.censor.render(dry, values: ["censorSource": 5, "level": 0], clipboard: reference)
        let modulated = try CatalogEffect.mechanize.render(dry, values: ["modulator": 3, "mix": 100], clipboard: reference)
        let pattern = [1.0, -1, 0.5]
        for frame in [0, 1, 8191, 8192, count - 1] {
            #expect(censored.interleaved(frame..<(frame + 1)) == [pattern[frame % 3]])
            #expect(modulated.interleaved(frame..<(frame + 1)) == [0.5 * pattern[frame % 3]])
        }
        let gibberish = try CatalogEffect.censor.render(dry, values: ["censorSource": 4, "level": 0])
        #expect(gibberish.frameCount == count && gibberish.interleaved(8191..<8193) == [0.5, 0.5])
        #expect(throws: AudioEditError.self) { try CatalogEffect.mechanize.render(dry, values: ["modulator": 3]) }
    }

    @Test func dynamicSpectralKeyframesAndClippingPoliciesChangeTheRenderedSignal() throws {
        let rate = 8000.0
        let audio = (0..<32_000).map { Float(0.3 * cos(2 * .pi * Double($0) / 16)) }
        let clip = try AudioClip(samples: [audio], sampleRate: rate)
        let flat = EffectCurve(points: [EnvelopePoint(20, 0), EnvelopePoint(4000, 0)], logarithmic: true)
        let dip = EffectCurve(points: [EnvelopePoint(20, -20), EnvelopePoint(4000, -20)], logarithmic: true)
        var settings = ["dynamicSpectrum": 1.0, "fftSize": 256]
        SpectrumKeyframe.write([.init(position: 0, curve: flat), .init(position: 50, curve: dip), .init(position: 100, curve: flat)], to: &settings)
        let result = try CatalogEffect.spectrum.render(clip, values: settings)
        #expect(abs(result.interleaved(160..<161)[0]) > 0.27)
        #expect(abs(result.interleaved(16000..<16001)[0]) < 0.034)
        let measurement = try LevelAnalysis.measure(clip, loudness: true, includeRange: true)
        #expect(try #require(measurement.range) < 0.01)
        #expect(throws: AudioEditError.self) { try CatalogEffect.matchVolume.render(clip, values: ["target": 0, "clipping": 2]) }
        let boosted = try CatalogEffect.matchVolume.render(clip, values: ["target": 0, "clipping": 1])
        #expect(boosted.interleaved(0..<16).contains { $0 > 1 })
    }

    @Test func fourBandControlsAndEdgeTrimsPreserveUnaffectedAudio() throws {
        let sound = try AudioClip(samples: [[0, 0, 1, 1, 1, 0, 0]], sampleRate: 48000)
        #expect(try CatalogEffect.trimSilence.render(sound, values: ["edges": 1, "keep": 0]).interleaved(0..<5) == [1, 1, 1, 0, 0])
        #expect(try CatalogEffect.trimSilence.render(sound, values: ["edges": 2, "keep": 0]).interleaved(0..<5) == [0, 0, 1, 1, 1])
        let reference = try AudioClip(samples: [(0..<8192).map { Float(sin(2 * .pi * Double($0) / 4)) }], sampleRate: 48_000)
        var settings = ["activeBands": 4.0, "lowRatio": 1, "midRatio": 1, "highRatio": 1, "upperRatio": 1]
        #expect(try CatalogEffect.multiband.render(reference, values: settings).interleaved(0..<128) == reference.interleaved(0..<128))
        settings["upperGain"] = -18
        let reduced = try CatalogEffect.multiband.render(reference, values: settings)
        #expect(reduced.interleaved(2048..<4096).map(abs).max()! < 0.4)
        let band = try CatalogEffect.bandpass.render(reference, values: ["rangeMode": 1, "fromHz": 80, "toHz": 160, "sections": 4])
        #expect(band.interleaved(4096..<8192).map(abs).max()! < 0.001)
    }

    @Test func anticipatoryCompressionUsesSelectedChannelPolicyAndTempoAcceptsBPM() throws {
        let hot = [Float](repeating: 0.05, count: 10) + [Float](repeating: 1, count: 10)
        let quiet = [Float](repeating: 0.05, count: 20)
        let clip = try AudioClip(samples: [hot, quiet], sampleRate: 1000)
        let settings = ["compressMode": 1.0, "threshold": -6, "multiplier": -20, "attack": 5, "release": 10,
                        "smooth": 0, "anticipate": 1, "independent": 1]
        let result = try CatalogEffect.compression.render(clip, values: settings)
        let sample = result.interleaved(9..<10)
        #expect(sample[0] < 0.01 && sample[1] == Double(quiet[9]))
        let linked = try CatalogEffect.compression.render(clip, values: settings.merging(["independent": 0]) { _, new in new })
        #expect(linked.interleaved(9..<10)[1] < 0.01)
        let fast = try CatalogEffect.time.render(clip, values: ["timeInput": 2, "fromBPM": 90, "toBPM": 180, "preservePitch": 0])
        #expect(fast.frameCount == 10)
    }

    @Test func echoCountTailAndCrossedFeedbackHaveExactEndpoints() async throws {
        var input = try AudioClip(samples: [[1], [0]], sampleRate: 1000)
        input.cueFrames = [0]
        let settings = ["value": 10.0, "wet": 100, "feedback": 50, "echoCount": 2, "pingPong": 1, "tail": 1]
        let tail = try await WaveEffect.echo.render(input, values: settings, clipboard: nil)
        #expect(tail.frameCount == 21 && tail.cueFrames == [0])
        #expect(tail.interleaved(10..<11) == [0, 1])
        #expect(tail.interleaved(20..<21) == [0.5, 0])
        let padded = try AudioClip(samples: [[1] + [Float](repeating: 0, count: 200), [Float](repeating: 0, count: 201)], sampleRate: 1000)
        let cut = try await WaveEffect.echo.render(padded, values: settings.merging(["tail": 0]) { _, new in new }, clipboard: nil)
        #expect(cut.interleaved(21..<201).allSatisfy { $0 == 0 })
    }

    @Test func arbitraryDynamicsAndSpeedCurvesPreserveTransferAndCueMapping() throws {
        var values: [String: Double] = [:]
        EffectEnvelope.dynamics.write([EnvelopePoint(-100, -100), EnvelopePoint(-25, 0), EnvelopePoint(25, 0), EnvelopePoint(100, 100)], to: &values)
        let input = try AudioClip(samples: [[-1, -0.25, 0, 0.25, 1]], sampleRate: 8_000)
        #expect(try CatalogEffect.dynamics.render(input, values: values).interleaved(0..<5) == [-1, 0, 0, 0, 1])
        var sound = try AudioClip.silence(frames: 8000, sampleRate: 8_000, channels: 1)
        sound.cueFrames = [0, 2000, 6000, 8000]
        EffectEnvelope.speed.write([EnvelopePoint(0, 100), EnvelopePoint(25, 100), EnvelopePoint(75, 200), EnvelopePoint(100, 200)], to: &values)
        let result = try CatalogEffect.doppler.render(sound, values: values)
        let endOfRamp = 2000 + Int((4000 * log(2.0)).rounded())
        #expect(result.frameCount == endOfRamp + 1000)
        #expect(result.cueFrames == [0, 2000, endOfRamp, endOfRamp + 1000])
    }
}

extension EffectEnvelopeTests {
    @Test func explicitFadeDurationUsesOnlyTheChosenEndAndRespectsNamedPresets() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(0.003, forKey: "fade.in")
        defaults.set(0.004, forKey: "fade.out")
        let input = try AudioClip(samples: [Array(repeating: 1, count: 6)], sampleRate: 1_000)
        let attack = EffectPreferences.initial(.basic(.fadeIn), channels: 1, defaults: defaults)
        let release = EffectPreferences.initial(.basic(.fadeOut), channels: 1, defaults: defaults)
        let start = try await WaveEffect.fadeIn.render(input, values: attack, clipboard: nil)
        let end = try await WaveEffect.fadeOut.render(input, values: release, clipboard: nil)
        #expect(start.interleaved(0..<6) == [0, 0.5, 1, 1, 1, 1])
        #expect(end.interleaved(0..<3) == [1, 1, 1])
        #expect(end.interleaved(5..<6) == [0])
        let preset = EffectPreferences.initial(.basic(.fadeIn), channels: 1, named: "Silence to full volume, linear", defaults: defaults)
        #expect(preset["fadeDuration"] == 0)
    }
}
