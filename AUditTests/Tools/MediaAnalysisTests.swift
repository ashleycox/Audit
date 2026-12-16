import AppKit
import AVFoundation
import Cinematic
import SwiftUI
import Testing
@testable import AUdit

@MainActor private func writeMediaPreview(of window: NSWindow, to url: URL) throws {
    let view = try #require(window.contentView)
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let image = NSImage(size: view.bounds.size, flipped: false) { bounds in
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            bitmap.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        return true
    }
    let data = try #require(image.tiffRepresentation)
    let png = try #require(NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]))
    try png.write(to: url)
}

struct MediaAnalysisTests {
    @MainActor private struct EditorFixture {
        let document = SoundDocument()
        let preview = SilentPlayback()
        let transport = SilentPlayback()
        let editor: EditorSession
        let model: AnalysisWorkspace
        let domain = UUID().uuidString
        let defaults: UserDefaults

        init(_ clip: AudioClip) throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            editor = EditorSession(clip: clip, displayName: "Studio recording",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: transport)
            document.waveform = editor
            model = AnalysisWorkspace(document: document, defaults: defaults, transport: preview)
        }

        func close() {
            model.cancel(); model.stopPreview(); document.close()
            defaults.removePersistentDomain(forName: domain)
        }
    }

    @Test func frameRangesClampToDocumentAndRejectInvalidTimes() throws {
        let clip = try AudioClip.silence(frames: 100, sampleRate: 10, channels: 1)
        #expect(MediaAnalysis.frames(from: -0.2, to: 3.45, in: clip) == 0..<35)
        #expect(MediaAnalysis.frames(from: 9.9, to: 11, in: clip) == 99..<100)
        #expect(MediaAnalysis.frames(from: .nan, to: 1, in: clip) == nil)
        #expect(MediaAnalysis.frames(from: 10, to: 11, in: clip) == nil)
    }

    @Test func topicSearchKeepsTranscriptRangeWithoutLanguageAssets() async throws {
        let transcript = [AnalysisFinding(kind: .transcript, range: 132..<840, title: "We discuss café music."),
                          AnalysisFinding(kind: .word, range: 152..<260, title: "café")]
        // Use a language without installed assets to exercise the text fallback. The unaccented query should
        // match the transcript phrase and keep its whole range.
        let rows = try await MediaAnalysis.topics("CAFE", transcript: transcript, language: "zz")
        #expect(rows.count == 1)
        #expect(rows.first?.kind == .topic)
        #expect(rows.first?.range == 132..<840)
    }

    @Test func similarSoundExcludesTheExampleAndLocatesItsRepeat() async throws {
        let sample = try Self.musicFixture(seconds: 4)
        let silence = try AudioClip.silence(frames: 32_000, sampleRate: 16_000, channels: 1)
        let lead = try sample.replacing(sample.frameCount..<sample.frameCount, with: silence)
        let full = try lead.replacing(lead.frameCount..<lead.frameCount, with: sample)
        let rows = try await MediaAnalysis.similar(full, example: 0..<sample.frameCount)
        #expect(rows.contains { $0.range.overlaps(lead.frameCount..<full.frameCount) })
        #expect(rows.allSatisfy { $0.kind == .similar && $0.range.lowerBound >= sample.frameCount })
    }

    @Test func knownRecordingMatchesAnIndependentExcerpt() async throws {
        let reference = try Self.musicFixture(seconds: 20)
        let excerpt = reference.sliced(96_000..<256_000)
        let rows = try await MediaAnalysis.matches(excerpt, reference: reference)
        #expect(rows.first?.range == 0..<excerpt.frameCount)
    }

    @MainActor @Test func markedReferenceSearchOpensTheChosenFileAndExcludesUnmatchedPadding() async throws {
        let reference = try Self.musicFixture(seconds: 6)
        let rate = Int(reference.sampleRate)
        let padding = try AudioClip.silence(frames: 3 * rate, sampleRate: reference.sampleRate, channels: 1)
        let lead = try padding.replacing(padding.frameCount..<padding.frameCount, with: reference)
        let clip = try lead.replacing(lead.frameCount..<lead.frameCount, with: padding)
        let f = try EditorFixture(clip); defer { f.close() }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Studio rehearsal reference.caf")
        try TimelinePCM.write(reference, to: url)
        f.editor.select(rate..<(11 * rate))
        f.model.method = .recording
        f.model.markedOnly = true
        f.model.run(.recording, reference: url)
        await f.model.waitForOperation()
        let found = try #require(f.model.selected, Comment(rawValue: f.model.status))
        #expect(found.kind == .recording && found.title == url.lastPathComponent)
        // Acoustic fingerprints localise to a short time interval, independent of the PCM frame grid.
        #expect(abs(found.range.lowerBound - 3 * rate) < rate / 5)
        #expect(abs(found.range.upperBound - 9 * rate) < rate / 5)
        #expect(f.editor.selection == rate..<(11 * rate))
        #expect(f.editor.position == 0)
        f.model.place(.both)
        #expect(f.editor.selection == found.range)
        try Self.captureBrowser(f.model, as: "reference", size: .init(width: 740, height: 620), appearance: .aqua)
    }

    @available(macOS 27, *)
    @MainActor @Test func nativeMusicCommandsSelectFourBarsLoopAPhraseAndCueANamedSection() async throws {
        let f = try EditorFixture(Self.rhythmFixture()); defer { f.close() }
        let rate = Int(f.editor.clip.sampleRate)
        f.model.run(.music)
        await f.model.waitForOperation()
        let rows = f.model.results.rows
        let bars = rows.filter { $0.kind == .bar }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        try #require(bars.count >= 8, Comment(rawValue: f.model.status))
        #expect(bars[1].range.lowerBound - bars[0].range.lowerBound == 2 * rate)
        f.editor.seek(to: bars[1].range.lowerBound + rate / 4)
        f.model.apply(.bars(4))
        let fourBars = f.editor.selection
        #expect(fourBars == bars[1].range.lowerBound..<bars[5].range.lowerBound)
        #expect(fourBars.count == 8 * rate)
        f.defaults.set(PlaybackRegion.selection.rawValue, forKey: EditorCommand.playTwo.rawValue + "Region")
        f.defaults.set(0, forKey: EditorCommand.playTwo.rawValue + "Repeats")
        f.editor.perform(.playTwo)
        let loop = try #require(f.transport.sequence)
        #expect(loop.segment(at: fourBars.count) == fourBars)
        f.editor.perform(.playTwo)
        f.model.apply(.loopPhrase)
        await f.model.waitForOperation()
        let phrase = try #require(f.model.passage(.phrase, at: f.editor.position))
        #expect(f.preview.sequence?.segment(at: phrase.range.count) == phrase.range)
        #expect(f.editor.selection == fourBars)
        f.model.stopPreview()

        f.editor.seek(to: bars[bars.count - 4].range.lowerBound)
        #expect(bars.last?.isCompleteBar == false)
        f.model.apply(.bars(4))
        #expect(f.editor.selection == fourBars)
        #expect(f.model.bars(4) == nil)
        let section = try #require(rows.first { $0.kind == .section && $0.range.lowerBound > 0 })
        f.editor.seek(to: 0)
        f.model.jump(to: .section)
        #expect(f.editor.position == section.range.lowerBound)
        f.model.rename(section, as: "Bridge")
        f.model.addCues(f.model.results.rows.filter { $0.kind == .section })
        #expect(f.editor.clip.cuePoints.contains(.init(frame: section.range.lowerBound, name: "Bridge")))
        f.model.method = .music; f.model.kind = .bar; f.model.query = "end unconfirmed"
        try Self.captureBrowser(f.model, as: "partial-bar", size: .init(width: 580, height: 460), appearance: .darkAqua)
    }

    @MainActor private static func captureBrowser(_ model: AnalysisWorkspace, as name: String, size: NSSize, appearance: NSAppearance.Name) throws {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_MEDIA_VISUALS"] else { return }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(AnalysisBrowser(model: model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        try writeMediaPreview(of: window, to: URL(filePath: folder).appending(path: name + ".png"))
    }

    @Test func completeTerminalBarCanEndAtTheRecordingBoundaryWithoutAnotherDownbeat() {
        let grid = [0.0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5]
        #expect(MediaAnalysis.terminalBarEnd(bars: [0, 2], beats: grid, duration: 4, sampleRate: 16000) == 4)
        #expect(MediaAnalysis.terminalBarEnd(bars: [0, 2], beats: grid, duration: 3.9, sampleRate: 16000) == nil)
        #expect(MediaAnalysis.terminalBarEnd(bars: [0, 2], beats: Array(grid.prefix(5)), duration: 10, sampleRate: 16000) == nil)
    }

    @MainActor @Test func anAllChannelFindingAuditionsSelectsAndMutesOnlyTheMeasuredChannel() async throws {
        let left = Array(repeating: Float(0.125), count: 12_000)
        var right = Array(repeating: Float(0.25), count: left.count)
        right.replaceSubrange(4_000..<4_030, with: repeatElement(Float(1), count: 30))
        let f = try EditorFixture(AudioClip(samples: [left, right], sampleRate: 8000)); defer { f.close() }
        f.model.run(.quality); await f.model.waitForOperation()
        let peak = try #require(f.model.results.rows.first { $0.kind == .overload })
        #expect(peak.channel == 1)
        f.model.kind = .overload; f.model.selectedID = peak.id
        #expect(f.editor.selectedChannels == [0, 1])
        f.model.audition(peak)
        await f.model.waitForOperation()
        #expect(f.preview.clip.channelCount == 1)
        #expect(f.preview.clip.interleaved(peak.range).allSatisfy { $0 == 1 })
        #expect(f.editor.selectedChannels == [0, 1])
        f.model.stopPreview()
        f.model.place(.both)
        #expect(f.editor.selectedChannels == [1])
        #expect(f.editor.selection == peak.range)
        f.editor.setChannelScope(nil)
        f.model.editAudio(.mute)
        for await busy in Observations({ f.editor.isBusy }) where !busy { break }
        #expect(f.editor.clip.interleaved(3999..<4001) == [0.125, 0.25, 0.125, 0])
        #expect(f.editor.clip.interleaved(4029..<4031) == [0.125, 0, 0.125, 0.25])
    }

    @MainActor @Test func loudestPassageMovesToItsTrackAndChannelWithoutMovingTheSelection() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let document = TimelineDocument()
        defer { document.close() }
        let session = TimelineSession(speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        var right = [Float](repeating: 0, count: 8000)
        right.replaceSubrange(4000..<7200, with: repeatElement(Float(0.75), count: 3200))
        let clip = try AudioClip(samples: [Array(repeating: Float(0.125), count: right.count), right], sampleRate: 8000)
        let id = UUID(), other = TimelineTrack(name: "Other")
        var music = TimelineTrack(name: "Music")
        music.regions = [.init(asset: id, name: "Recording", start: 0, source: 0..<8000)]
        session.load(.init(sampleRate: 8000, tracks: [other, music], assets: [id: clip]))
        document.attach(session)
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: SilentPlayback())
        model.track = music.id; model.synchronize()
        session.selectTrack(other.id); session.selection = 100..<300
        model.apply(.loudest(1)); await model.waitForOperation()
        let found = try #require(model.selected, Comment(rawValue: model.status))
        #expect(found.trackID == music.id && found.channel == 1)
        #expect(found.range == 4000..<7200)
        #expect(session.selectedTracks == [music.id] && session.passageChannel == .right)
        #expect(session.position == 4000 && session.selection == 100..<300)
    }

    @available(macOS 27, *)
    @Test func musicAnalysisReturnsNavigableFrameRanges() async throws {
        let clip = try Self.musicFixture(seconds: 18)
        let rows = try await MediaAnalysis.music(clip)
        #expect(rows.contains { $0.kind == .loudness })
        #expect(rows.allSatisfy { !$0.range.isEmpty && $0.range.lowerBound >= 0 && $0.range.upperBound <= clip.frameCount })
    }

    /// Vary pitch, harmonic content and percussion deterministically to give acoustic fingerprinting temporal structure.
    private static func musicFixture(seconds: Int) throws -> AudioClip {
        let rate = 16_000
        let notes = [57, 62, 60, 67, 64, 69, 65, 58, 66, 60, 63, 70, 62, 65, 57, 68, 63, 71, 64]
        var signal = [Float](repeating: 0, count: rate * seconds)
        var noise: UInt32 = 41
        for frame in signal.indices {
            let time = Double(frame) / Double(rate)
            let step = Int(time * 4)
            let part = time - Double(step) / 4
            let note = Double(notes[(step * 7 + step / 11) % notes.count])
            let pitch = 440 * pow(2.0, (note - 69) / 12)
            let phase = 2 * Double.pi * pitch * part
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let percussion = (Double(noise) / Double(UInt32.max) - 0.5) * exp(-part * 95)
            signal[frame] = Float((0.22 * sin(phase) + 0.12 * sin(2 * phase) + 0.07 * cos(3 * phase)) * exp(-4 * part) + 0.18 * percussion)
        }
        return try AudioClip(samples: [signal], sampleRate: Double(rate))
    }

    /// A 120 BPM drum-and-chord arrangement in 4/4, cut off after the second beat of its final bar.
    private static func rhythmFixture() throws -> AudioClip {
        let rate = 16000
        var signal = [Float](repeating: 0, count: 42 * rate + 7 * rate / 10)
        let chords = [[48, 55, 64], [45, 52, 60], [41, 48, 57], [43, 50, 59]]
        var noise: UInt32 = 41
        for frame in signal.indices {
            let time = Double(frame) / Double(rate), beat = Int(time * 2)
            let phase = time.truncatingRemainder(dividingBy: 0.5), eighth = time.truncatingRemainder(dividingBy: 0.25)
            var sample = 0.0
            for note in chords[(beat / 8) % chords.count] {
                let frequency = 440 * pow(2.0, (Double(note) - 69) / 12)
                sample += 0.1 * sin(2 * .pi * frequency * phase) * exp(-5 * phase)
            }
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let random = Double(noise) / Double(UInt32.max) - 0.5
            if beat.isMultiple(of: 2) { sample += 0.5 * sin(2 * .pi * (55 * phase + 0.2 * (1 - exp(-45 * phase)))) * exp(-18 * phase) }
            else { sample += 0.65 * random * exp(-36 * phase) }
            signal[frame] = Float(sample + 0.23 * random * exp(-120 * eighth))
        }
        return try AudioClip(samples: [signal], sampleRate: Double(rate))
    }
}

struct SpatialAudioMixTests {
    @Test func removedAudioIsTheSampleAlignedDifference() throws {
        let first = try AudioClip(samples: [[1, 0.5], [-1, 0.25]], sampleRate: 48_000)
        let second = try AudioClip(samples: [[0.25, 0.5], [-0.5, 0]], sampleRate: 48_000)
        let removed = try SpatialAudioMix.difference(original: first, mixed: second)
        #expect(removed.interleaved(0..<2) == [0.75, -0.5, 0, 0.25])
        #expect(throws: AudioEditError.self) { try SpatialAudioMix.difference(original: first, mixed: second.sliced(0..<1)) }
    }

    @Test func importedStemsStartTogetherAndOriginalIsMuted() throws {
        let clip = try AudioClip.silence(frames: 17, sampleRate: 48_000, channels: 2)
        let project = try SpatialAudioMix.alignedProject(original: clip, speech: clip, ambience: clip)
        #expect(project.tracks.map(\.muted) == [true, false, false])
        #expect(project.tracks.map { $0.regions.first?.source } == [0..<17, 0..<17, 0..<17])
        #expect(project.tracks.allSatisfy { $0.regions.first?.start == 0 })
        #expect(project.duration == 17)
    }

    @Test func spatialExportRejectsTheSourceAndItsAliases() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Source.mov")
        try Data([1]).write(to: source)
        let alias = folder.appending(path: "Alias.mov")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        #expect(throws: ToolFailure.self) { try SpatialAudioMix.validateExport(source: source, destination: alias) }
        try SpatialAudioMix.validateExport(source: source, destination: folder.appending(path: "Export.wav"))
    }

    @Test func plainStereoFileProducesNoSpatialOutput() async throws {
        let source = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: source) }
        try TimelinePCM.write(AudioClip.silence(frames: 8_192, sampleRate: 44_100, channels: 2), to: source)
        await #expect(throws: ToolFailure.self) {
            try await SpatialAudioMix.render(source, style: .cinematic, intensity: 1, part: .enhanced)
        }
    }

    @Test(arguments: SpatialMixStyle.allCases)
    func generatedStemsRenderEveryStereoOutput(style: SpatialMixStyle) async throws {
        // Apple Audio Mix capture metadata is not writable by the editor.
        // Stand in for its mix instructions with two independent PCM tracks,
        // then exercise the actual asset reader, channel conversion and spool.
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frames = 16_720
        let span = CMTimeRange(start: .zero, duration: CMTime(value: Int64(frames), timescale: 48_000))
        let composition = AVMutableComposition()
        func addStem(_ name: String, _ samples: [[Float]]) async throws -> AVCompositionTrack {
            let url = folder.appending(path: name + ".caf")
            try TimelinePCM.write(AudioClip(samples: samples, sampleRate: 48_000), to: url)
            let asset = AVURLAsset(url: url)
            let sources = try await asset.loadTracks(withMediaType: .audio)
            let source = try #require(sources.first)
            let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(span, of: source, at: .zero)
            return track
        }
        let foreground = (0..<frames).map { Float(0.25 * sin(Double($0) * 0.13)) }
        let background = (0..<frames).map { Float(0.125 * cos(Double($0) * 0.07)) }
        let speech = try await addStem("speech", [foreground, foreground.map { -$0 }])
        let ambience = try await addStem("ambience", [background, background.map { $0 * 0.5 }])
        let modes: (mix: CNSpatialAudioRenderingStyle, speech: CNSpatialAudioRenderingStyle, ambience: CNSpatialAudioRenderingStyle)
        switch style {
        case .cinematic: modes = (.cinematic, .cinematicForegroundStem, .cinematicBackgroundStem)
        case .studio: modes = (.studio, .studioForegroundStem, .studioBackgroundStem)
        case .inFrame: modes = (.inFrame, .inFrameForegroundStem, .inFrameBackgroundStem)
        }

        for part in SpatialMixPart.allCases {
            var passes: [CNSpatialAudioRenderingStyle] = []
            let result = try await SpatialAudioMix.render(style: style, intensity: 0.75, part: part) { mode, amount in
                passes.append(mode)
                let voice = AVMutableAudioMixInputParameters(track: speech)
                let room = AVMutableAudioMixInputParameters(track: ambience)
                // At zero intensity both stems remain untouched. The adjusted
                // mix reduces the ambience. Each solo must fully mute its peer.
                voice.setVolume(mode == modes.ambience ? 1 - amount : 1, at: .zero)
                room.setVolume(mode == modes.ambience ? 1 : 1 - amount, at: .zero)
                let mix = AVMutableAudioMix()
                mix.inputParameters = [voice, room]
                return try await SpatialAudioMix.decode(composition, tracks: [speech, ambience],
                                                        settings: [AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2], mix: mix)
            }
            let expected: (passes: [CNSpatialAudioRenderingStyle], speech: Float, ambience: Float)
            switch part {
            case .original: expected = ([.standard], 1, 1)
            case .enhanced: expected = ([modes.mix], 1, 0.25)
            case .removed: expected = ([.standard, modes.mix], 0, 0.75)
            case .speech: expected = ([modes.speech], 1, 0)
            case .ambience: expected = ([modes.ambience], 0, 1)
            }
            #expect(passes == expected.passes)
            try #require(result.channelCount == 2 && result.sampleRate == 48_000)
            try #require(result.frameCount == frames)
            for channel in 0..<2 {
                let samples = result.samples(channel: channel, in: 0..<frames)
                try #require(samples.allSatisfy { $0.isFinite })
                let voice = expected.speech * (channel == 0 ? 1 : -1)
                let room = expected.ambience * (channel == 0 ? 1 : 0.5)
                var error: Float = 0
                for i in 0..<frames {
                    let reference = foreground[i] * voice + background[i] * room
                    error = max(error, abs(samples[i] - reference))
                }
                #expect(error < 0.00001, "\(part.rawValue) channel \(channel + 1)")
            }
        }
    }

    @MainActor @Test func unfinishedStrengthCannotBeAuditionedOrExported() throws {
        let model = SpatialMixControls()
        model.source = URL(filePath: "/example/audit-demo.mov")
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpatialMixView(model: model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 460, height: 335))
        func control(_ id: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts.shared.visibleControls(in: window)
            return try #require(actions.first {
                $0.target.controlName == id && ($0.target.controlAction == "Focus" || $0.target.controlAction == "Activate")
            }, "\(actions.map(\.target.title))")
        }
        try #require(control("processing.spatial.strength").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("22.5", replacementRange: field.selectedRange())
        #expect(model.intensity == 0.225)
        field.selectAll(nil)
        field.insertText("101", replacementRange: field.selectedRange())
        #expect(try !control("Audition").enabled)
        #expect(try !control("Export Output…").enabled)
        try captureQualityWindow(window, name: "spatial-strength-invalid", appearance: .darkAqua)
        try #require(control("processing.reset.spatial.strength").perform())
        #expect(model.intensity == 1)
        #expect(try control("Audition").enabled)
    }

    @MainActor @Test func spatialControlsAndMinimumLayout() throws {
        let controls = SpatialMixControls()
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SpatialMixView(model: controls)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let folder = ProcessInfo.processInfo.environment["AUDIT_MEDIA_VISUALS"]
        for (name, size, appearance) in [("minimum", NSSize(width: 460, height: 335), NSAppearance.Name.aqua),
                                         ("larger", NSSize(width: 590, height: 430), NSAppearance.Name.darkAqua),
                                         ("full", NSSize(width: 1280, height: 800), NSAppearance.Name.aqua)] {
            controls.source = name == "minimum" ? nil : URL(filePath: name == "larger"
                ? "/example/audit-demo.mov" : "/example/Community theatre rehearsal – spatial recording.mov")
            controls.job.running = name == "full"
            controls.job.activity = "Extracting foreground speech"
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            let view = try #require(window.contentView)
            view.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: window)
            #expect(actions.contains { $0.target.title.hasSuffix("Choose Recording… — Activate") })
            if let folder {
                try writeMediaPreview(of: window, to: URL(fileURLWithPath: folder).appending(path: "spatial-" + name + ".png"))
            }
        }
    }
}

struct TimelineAnalysisSpanMapTests {
    private func project() throws -> TimelineProject {
        let clip = try AudioClip(samples: [(0..<64).map { Float($0) / 64 }], sampleRate: 48_000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Voice", start: 10, source: 4..<50)
        return TimelineProject(sampleRate: clip.sampleRate, tracks: [.init(name: "Voice", regions: [region])], assets: [asset: clip])
    }

    @Test func trimmedMovedRegionPreservesRenderedFrames() async throws {
        let old = try project()
        var current = old
        current.tracks[0].regions[0].setSource(12..<38, fadeIn: 0, fadeOut: 0)
        current.tracks[0].regions[0].start = 53
        let map = TimelineAnalysisSpanMap(from: old, to: current, track: nil)
        let source = 22..<33
        let moved = try #require(map.relocated(source))
        #expect(moved == 57..<68)
        #expect(map.relocated(12..<20) == nil)
        let before = try await TimelineMixer.render(old, within: source)
        let after = try await TimelineMixer.render(current, within: moved)
        #expect(before.interleaved(0..<source.count) == after.interleaved(0..<moved.count))
    }

    @Test func splitAudioCanCarryAFindingAcrossTheSeam() throws {
        let old = try project()
        var current = old
        let region = old.tracks[0].regions[0]
        let left = try #require(region.intersecting(10..<30, offset: 5))
        var right = try #require(region.intersecting(30..<56, offset: 5))
        right.id = UUID()
        current.tracks[0].regions = [left, right]
        let map = TimelineAnalysisSpanMap(from: old, to: current, track: nil)
        #expect(map.relocated(25..<35) == 30..<40)
    }

    @Test func onlyTheOverlappedPartBecomesUnusable() throws {
        let old = try project()
        var current = old
        let asset = old.tracks[0].regions[0].asset
        current.tracks.append(.init(name: "Overlay", regions: [.init(asset: asset, name: "Hit", start: 25, source: 0..<5)]))
        let map = TimelineAnalysisSpanMap(from: old, to: current, track: nil)
        #expect(map.relocated(12..<20) == 12..<20)
        #expect(map.relocated(23..<27) == nil)
        #expect(map.relocated(30..<36) == 30..<36)
        let stem = TimelineAnalysisSpanMap(from: old, to: current, track: old.tracks[0].id)
        #expect(stem.relocated(23..<27) == 23..<27)
    }

    @Test func movingAUniqueRegionBetweenEquivalentlyRoutedTracksPreservesTheMixOnly() throws {
        let old = try project()
        var current = old
        var region = current.tracks[0].regions.removeFirst()
        region.start += 20
        current.tracks.append(.init(name: "New location", regions: [region]))
        #expect(TimelineAnalysisSpanMap(from: old, to: current, track: nil).relocated(17..<22) == 37..<42)
        #expect(TimelineAnalysisSpanMap(from: old, to: current, track: old.tracks[0].id).relocated(17..<22) == nil)
    }

    @Test func newlyDuplicatedAudioHasNoUniqueDestination() throws {
        let old = try project()
        var current = old
        var repeatRegion = old.tracks[0].regions[0]
        repeatRegion.id = UUID()
        repeatRegion.start = 75
        repeatRegion.setSource(14..<24, fadeIn: 0, fadeOut: 0)
        current.tracks[0].regions.append(repeatRegion)
        let map = TimelineAnalysisSpanMap(from: old, to: current, track: nil)
        #expect(map.relocated(20..<24) == nil)
        #expect(map.relocated(32..<36) == 32..<36)
    }

    @Test func changedFadeRejectsOnlyItsAffectedSamples() throws {
        let old = try project()
        var current = old
        current.tracks[0].regions[0].fadeIn = 8
        let map = TimelineAnalysisSpanMap(from: old, to: current, track: nil)
        #expect(map.relocated(10..<15) == nil)
        #expect(map.relocated(18..<25) == 18..<25)
    }

    @Test func changedClipGainDropsTheAffectedOccurrenceButKeepsAnUnchangedCopy() throws {
        var old = try project()
        var repeated = old.tracks[0].regions[0]
        repeated.id = UUID()
        repeated.start = 75
        old.tracks[0].regions.append(repeated)
        var current = old
        current.tracks[0].regions[0].gainDB = -12
        for track in [nil, old.tracks[0].id] {
            let map = TimelineAnalysisSpanMap(from: old, to: current, track: track)
            #expect(map.relocated(18..<25) == nil)
            #expect(map.relocated(83..<90) == 83..<90)
        }
    }

    @Test func gainAndEffectContextInvalidateTheMix() throws {
        let old = try project()
        var changed = old
        changed.tracks[0].gainDB = -3
        #expect(TimelineAnalysisSpanMap(from: old, to: changed, track: nil).relocated(18..<25) == nil)
        changed = old
        changed.masterInserts = [PluginInsert(descriptor: PluginCatalog.builtInEffects[0])]
        #expect(TimelineAnalysisSpanMap(from: old, to: changed, track: nil).relocated(18..<25) == nil)
        #expect(TimelineAnalysisSpanMap(from: old, to: changed, track: old.tracks[0].id).relocated(18..<25) == 18..<25)
    }

    @Test func stemFindingsAreDroppedWhenTheInferredChannelCountChanges() throws {
        let old = try project()
        var changed = old
        let stereo = try AudioClip(samples: [[1, 0], [0, 1]], sampleRate: old.sampleRate)
        let asset = UUID()
        changed.assets[asset] = stereo
        // Place the new stereo region after the finding's frames. Even though its samples are unchanged, the
        // track's inferred channel count invalidates the earlier stem analysis.
        changed.tracks[0].regions.append(.init(asset: asset, name: "Stereo", start: 60, source: 0..<2))
        let scope = old.tracks[0].id
        #expect(TimelineAnalysisSpanMap(from: old, to: changed, track: scope).relocated(18..<25) == nil)
    }

    @Test func samePositionSilenceSurvivesEditsAwayFromTheGap() throws {
        let old = try project()
        var changed = old
        changed.tracks[0].regions[0].start = 20
        let map = TimelineAnalysisSpanMap(from: old, to: changed, track: nil)
        #expect(map.relocated(0..<8) == 0..<8)
        #expect(map.relocated(8..<12) == nil)
    }
}
