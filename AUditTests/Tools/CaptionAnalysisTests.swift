import AppKit
import AVFAudio
import CoreMedia
import Speech
import SwiftUI
import Testing
import Translation
@testable import AUdit

struct CaptionAnalysisTests {
    @Test func recognitionTimesUseDocumentFramesAndClampResamplerPadding() throws {
        let clip = try AudioClip.silence(frames: 200_000, sampleRate: 44_100, channels: 2)
        // Start the selected input 500 frames into the document. Times before or after the recognized excerpt
        // should clamp to that range, with valid offsets scaled at 44.1 kHz.
        let clock = try AnalysisFrameClock(clip: clip, range: 500..<44_600)
        #expect(clock.frames(from: -0.1, to: 0.5) == 500..<22_550)
        #expect(clock.frames(from: 0.5, to: 1.3) == 22_550..<44_600)
        #expect(clock.frames(from: .nan, to: 1) == nil)
        #expect(clock.frames(from: 2, to: 3) == nil)
    }

    @Test func quietNonSpeechRangesExcludeSilenceAndLoudMaterial() throws {
        let samples = Array<Float>(repeating: 0, count: 100) + Array(repeating: 0.005, count: 100) + Array(repeating: 0.5, count: 100)
        let clip = try AudioClip(samples: [samples], sampleRate: 100)
        let regions = try SpeechLandmarks.regions(in: clip, range: 0..<300, speech: [220..<235, 236..<250], roomToneCeilingDB: -35)
        #expect(regions.map(\.kind) == [.roomTone, .speech])
        #expect(regions.map(\.range) == [100..<200, 220..<250])
    }

    @Test func musicAndDistinctSoundEventsInterruptQuietRoomToneCandidates() {
        let rows = [AudioLandmark(kind: .roomTone, range: 0..<300, text: "Possible room tone"),
                    AudioLandmark(kind: .speech, range: 301..<380, text: "Speech")]
        let filtered = SpeechLandmarks.excludingForeground([60..<125, 110..<150, 195..<220, 260..<305], from: rows, minimumFrames: 45)
        #expect(filtered.map(\.range) == [0..<60, 150..<195, 301..<380])
    }

    @Test func legacyPhrasesSplitAtPausesAndKeepSourcePunctuationAndSpacing() {
        let first = TranscriptWord(text: "Hello", range: 0..<10, confidence: 0.9)
        let last = TranscriptWord(text: "Goodbye", range: 100..<120, confidence: 0.8)
        let rows = SpeechLandmarks.legacyPhrases(text: "Hello! Goodbye.", words: [(first, NSRange(location: 0, length: 5)),
                                                                                 (last, NSRange(location: 7, length: 7))], sampleRate: 100)
        #expect(rows.map(\.range) == [0..<10, 100..<120])
        #expect(rows.map(\.text).joined() == "Hello! Goodbye.")
    }

    @Test func correctionClearsStaleWordAndTranslatedTextButKeepsFrames() throws {
        var row = AudioLandmark(kind: .transcript, range: 40..<100, text: "Whet", confidence: 0.35,
                                words: [.init(text: "Whet", range: 40..<100, confidence: 0.35)],
                                alternatives: ["Wet"], translation: "humide", translationLanguage: "fr")
        row.correct("Wet")
        #expect(row.range == 40..<100 && row.words.isEmpty && row.confidence == nil && row.translation == nil)
        #expect(try JSONDecoder().decode(AudioLandmark.self, from: JSONEncoder().encode(row)) == row)
    }

    @Test func bilingualWebVTTKeepsAbsoluteFrameTimesAndEscapesMarkup() throws {
        let row = AudioLandmark(kind: .transcript, range: 22050..<44100, text: "Hot & cold\n\nwater", translation: "Eau <froide>")
        let vtt = try CaptionFile.contents([row], rate: 44_100, format: .vtt, language: .bilingual)
        #expect(vtt == "WEBVTT\n\n00:00:00.500 --> 00:00:01.000\nHot &amp; cold\nwater\nEau &lt;froide&gt;\n")
    }

    @Test func subRipKeepsMinimumOneMillisecondAndSupportsLongRecordings() throws {
        let row = AudioLandmark(kind: .sound, range: 360_000_000..<360_000_001, text: "applause")
        #expect(try CaptionFile.contents([row], rate: 100_000, format: .srt) == "1\n01:00:00,000 --> 01:00:00,001\n[applause]\n")
    }

    @Test func captionFeedCopiesOnlyTheChosenChannelsWithoutAffectingInput() {
        let feed = RecordingCaptionFeed(rate: 16_000, firstChannel: 1, channelCount: 2)
        // The first input channel carries conspicuously high values and is excluded. The average of the
        // selected pair gives 0.4 for the first frame and zero for the second.
        let input: [Float] = [9, 0.2, 0.6, 8, 1, -1]
        input.withUnsafeBufferPointer { feed.receive($0.baseAddress!, frames: 2, channels: 3) }
        var result = [Float](repeating: 0, count: 2)
        let frames = result.withUnsafeMutableBufferPointer { feed.ring.popMono($0.baseAddress!, frames: 2) }
        #expect(frames == 2 && abs(result[0] - 0.4) < 0.000_01 && result[1] == 0)
    }

    @Test func classifierAcceptsUnsavedMonoAndAnalysesInDocumentCoordinates() async throws {
        let clip = try AudioClip.silence(frames: 66_150, sampleRate: 22_050, channels: 1)
        let rows = try await SoundLandmarks.classify(clip, range: 22_050..<66_150, minimumConfidence: 0)
        #expect(!rows.isEmpty && rows.allSatisfy { $0.range.lowerBound >= 22_050 && $0.range.upperBound <= 66_150 && $0.confidence != nil })
    }

    @Test(.enabled("Requires an installed speech language") {
        let locale = Locale(identifier: "en_US")
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return false }
        return await AssetInventory.status(forModules: [SpeechTranscriber(locale: supported, preset: .transcription)]) == .installed
    }) @MainActor func detectorRecognizesSpeechBetweenSilentLeadAndTail() async throws {
        let voice = await TestSpeechVoices.englishID
        let spoken = try await SpeechAudio.synthesize("There is a little brown dog in the garden.", voiceID: voice, rate: AVSpeechUtteranceDefaultSpeechRate)
        let pad = try AudioClip.silence(frames: Int(spoken.sampleRate), sampleRate: spoken.sampleRate, channels: spoken.channelCount)
        let clip = try AudioClip.joining([pad, spoken, pad], sampleRate: spoken.sampleRate, channels: spoken.channelCount)
        let rows = try await SpeechLandmarks.detectSpeech(clip, range: 0..<clip.frameCount, locale: Locale(identifier: "en_US"))
        #expect(rows.contains { $0.kind == .speech && $0.range.overlaps(pad.frameCount..<(pad.frameCount + spoken.frameCount)) })
    }

    @Test(.enabled("Requires installed English and French translation assets") {
        await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "fr")) == .installed
    }) func installedTranslationPreservesCaptionIdentityAndSkipsSoundLabels() async throws {
        let session = TranslationSession(installedSource: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "fr"))
        let row = AudioLandmark(kind: .transcript, range: 1..<10, text: "Good morning.")
        let sound = AudioLandmark(kind: .sound, range: 10..<11, text: "applause")
        let translated = try await CaptionTranslation.translate([row, sound], using: session)
        #expect(translated[row.id]?.localizedStandardContains("bonjour") == true)
        #expect(translated[sound.id] == nil)
    }

    @Test(.enabled("Requires installed English and French translation assets") {
        await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "fr")) == .installed
    }) @MainActor func translateCaptionsControlPreservesAlreadyFrenchTracksInAMixedInterview() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("fr", forKey: SpeechAnalysisPreferences.Key.target)
        var rows = [AudioLandmark(kind: .transcript, range: 0..<100, text: "Good morning.", sourceLanguage: "en-GB"),
                    AudioLandmark(kind: .transcript, range: 30..<135, text: "Ça va ?", sourceLanguage: "fr-CA")]
        let view = CaptionEditorView(landmarks: Binding(get: { rows }, set: { rows = $0 }), sampleRate: 100, position: 0, audition: { _ in })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view.defaultAppStorage(defaults)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 480, height: 500))
        window.contentView?.layoutSubtreeIfNeeded()
        let translate = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.contains("Translate Captions") })
        #expect(translate.perform())
        let deadline = ContinuousClock.now + .seconds(10)
        while rows[0].translation == nil, .now < deadline {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }
        #expect(rows[0].translation?.localizedStandardContains("bonjour") == true)
        #expect(rows[1].translation == rows[1].text)
    }

    @Test(.enabled("Requires an installed English speech model") {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) else { return false }
        return await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .progressiveTranscription)]) == .installed
    }) @MainActor func livePipelineFinalizesARecordedPhraseWithoutMicrophoneInput() async throws {
        let voice = await TestSpeechVoices.englishID
        let clip = try await SpeechAudio.synthesize("Hello world.", voiceID: voice, rate: AVSpeechUtteranceDefaultSpeechRate)
        let samples = clip.interleaved(0..<clip.frameCount).map(Float.init)
        let feed = RecordingCaptionFeed(rate: clip.sampleRate, firstChannel: 0, channelCount: clip.channelCount)
        samples.withUnsafeBufferPointer {
            feed.receive($0.baseAddress!, frames: clip.frameCount, channels: clip.channelCount)
        }
        feed.ended.store(true, ordering: .releasing)
        await feed.recognize(locale: Locale(identifier: "en_US"), soundConfidence: 0.6)
        #expect(feed.text.localizedStandardContains("world"))
    }

    @Test func recordingClassifiesSoundsWhenSpeechLanguageIsUnavailable() async {
        let rate = 16_000
        let samples: [Float] = (0..<(rate * 5 / 2)).map { index in
            let seconds = Double(index) / Double(rate)
            let high = [1209.0, 1336.0, 1477.0][Int(seconds * 4) % 3]
            return seconds.truncatingRemainder(dividingBy: 0.25) < 0.17
                ? Float(0.25 * (sin(2 * .pi * 697 * seconds) + sin(2 * .pi * high * seconds))) : 0
        }
        let feed = RecordingCaptionFeed(rate: Double(rate), firstChannel: 0, channelCount: 1)
        samples.withUnsafeBufferPointer { feed.receive($0.baseAddress!, frames: $0.count, channels: 1) }
        feed.ended.store(true, ordering: .releasing)
        await feed.recognize(locale: Locale(identifier: "zxx"), soundConfidence: 0)
        let history = feed.history.snapshot(frames: samples.count)
        #expect(history.entries.contains { $0.kind == .warning && $0.text.contains("language") })
        #expect(history.entries.contains { $0.kind == .sound })
    }

    @Test func recordedHistoryRetainsEventSourceAndDropsSupersededDrafts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let time = CMTimeRange(start: CMTime(value: 1, timescale: 4), duration: CMTime(value: 1, timescale: 2))
        let log = RecordingHistoryLog(source: "Studio · Channel 2", channels: 1..<2, rate: 100)
        log.caption("te", time: time, final: false)
        log.caption("test", time: time, final: true)
        log.sound("applause", time: time)
        log.cue("User cue", at: 99)
        log.record(frame: 100, levels: [(UUID(), "Studio · Channel 2", 1..<2, 0.5)])
        log.warning(.init(kind: .warning, range: 97..<98, text: "Input reached full scale", source: "Studio · Channel 2", channelRange: 1..<2))
        try JSONEncoder().encode(log.snapshot(frames: 100)).write(to: RecordingHistory.location(in: folder))
        let take = RecoverableTake(id: folder, date: .now, seconds: 1, bytes: 0, finished: true, hasHistory: true)
        let result = try await RecordingHistory.read(take)
        #expect(Set(result.entries.map(\.kind)) == [.caption, .sound, .cue, .level, .warning])
        #expect(result.entries.first { $0.kind == .caption }?.range == 25..<75)
        #expect(result.entries.allSatisfy { $0.text != "te" && $0.channelRange == 1..<2 })
    }

    @Test func twoTracksSharingOneMicrophoneRetainBothMeterReadings() {
        let log = RecordingHistoryLog(source: "Microphone", channels: 0..<1, rate: 100)
        log.record(frame: 100, levels: [(UUID(), "Main", 0..<1, 0.5), (UUID(), "Backup", 0..<1, 0.5)])
        let levels = log.snapshot(frames: 100).entries.filter { $0.kind == .level }
        #expect(Set(levels.map(\.source)) == ["Main", "Backup"])
    }

    @Test func liveCaptionPlacementUsesClockConversionAndInputTimingCorrection() {
        let track = UUID()
        let row = RecordingHistory.Entry(kind: .caption, range: 100..<500, text: "Door closing", source: "Host mic", channelRange: 0..<1)
        let log = RecordingHistory(sampleRate: 1000, entries: [row], track: track, language: "en")
        // Map the 1 kHz recording-clock caption onto a 2 kHz timeline, apply the timing correction, and clamp
        // it to the retained input span while preserving its source metadata.
        let result = log.landmarks(at: 1000, advance: 40, in: 1200..<1500, rate: 2000, sourceTrack: track)
        #expect(result.first?.range == 1200..<1500 && result.first?.sourceTrack == track && result.first?.sourceLabel == "Host mic")
        #expect(result.first?.sourceLanguage == "en")
    }

    @MainActor @Test func stopDictationCommitsLiveCaptionsToAnUnopenedAnalysisBrowser() async throws {
        actor Input: DictationCapture {
            let result: CaptureResult
            var captionLocale: Locale?
            init(result: CaptureResult) { self.result = result }
            func prepareCaptions(locale: Locale?, minimumConfidence: Double) { captionLocale = locale }
            func beginDictation(_ route: RecordingRoute, rate: Double, at frame: Int, cue: AudioClip?, warningOptions: RecordingWarningOptions,
                                leadIn: RecordingLeadIn, cueStarted: @escaping RecordingLeadIn.CueStarted) throws {}
            func setPaused(_ paused: Bool) {}
            func dictationProgress() -> (seconds: Double, peak: Float, failed: Bool) { (0, 0, false) }
            func finish() throws -> CaptureResult { result }
            func discardActiveResources() {}
        }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: SpeechAnalysisPreferences.Key.live)
        defaults.set("en_GB", forKey: SpeechAnalysisPreferences.Key.language)
        let take = try AudioClip(samples: [[0.1, 0.2, 0.3]], sampleRate: 48_000)
        let original = try AudioClip.silence(frames: 12, sampleRate: 48_000, channels: 1)
        let row = RecordingHistory.Entry(kind: .caption, range: 1..<3, text: "Go", source: "Studio microphone", channelRange: 0..<1)
        let history = RecordingHistory(sampleRate: 48_000, entries: [row], language: "en-GB")
        let input = Input(result: CaptureResult(takes: [.init(track: UUID(), audio: take, inserts: [])], warning: nil,
                                                recoveryFolder: FileManager.default.temporaryDirectory, origin: nil, masterInserts: [], history: history))
        let dictation = WaveDictation(input: input, prepareLead: { _, _ in nil })
        dictation.route = RecordingRoute(source: .system, firstChannel: 0, channels: 1)
        let editor = EditorSession(clip: original, displayName: "Dictation", speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   dictation: dictation, defaults: defaults)
        let document = SoundDocument()
        document.waveform = editor
        defer { document.close() }
        editor.seek(to: 4)
        editor.perform(.recordDictation)
        #expect(await dictation.operation?.value == true)
        #expect(await input.captionLocale?.identifier == "en_GB")
        editor.perform(.stopRecording)
        #expect(await dictation.operation?.value == true)
        #expect(editor.clip.interleaved(4..<7) == take.interleaved(0..<3))
        let caption = try #require(AnalysisWindows.model(document).results.captions.first)
        #expect(caption.text == "Go" && caption.range == 5..<7 && caption.sourceLabel == row.source)
    }

    @Test func recordedEventAuditionExtractsOnlyItsInputAndTimeRange() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let values: [Float] = [0, 0.25, 0.5, 0.75]
        let clip = try AudioClip(samples: [[1, 1, 1, 1], values], sampleRate: 48_000)
        try TimelinePCM.write(clip, to: url)
        let row = RecordingHistory.Entry(kind: .caption, range: 1..<3, text: "test", source: "Input two", channelRange: 1..<2)
        let audio = try await RecordingHistorySheet.excerpt(from: url, row: row, rate: 48_000)
        #expect(audio.channelCount == 1 && audio.frameCount == 2 && audio.interleaved(0..<2) == [0.25, 0.5])
    }

    @MainActor @Test func captionEditorRendersAtNarrowAndWideSizes() throws {
        let rows = [AudioLandmark(kind: .transcript, range: 4_410..<30_870, text: "Please open the studio door.", translation: "Ouvrez la porte du studio."),
                    AudioLandmark(kind: .sound, range: 30_870..<88_200, text: "applause")]
        let view = CaptionEditorView(landmarks: .constant(rows), sampleRate: 44_100, captionFrameCount: { _ in 88_200 }, position: 16_000, audition: { _ in })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view.defaultAppStorage(try #require(UserDefaults(suiteName: UUID().uuidString)))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (name, size, appearance) in [("compact", NSSize(width: 384, height: 496), NSAppearance.Name.aqua),
                                          ("large", NSSize(width: 640, height: 580), NSAppearance.Name.darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: window)
            #expect(actions.contains { $0.target.title.contains("Audition Caption") })
            try render(window, as: "captions-" + name)
        }
    }

    @MainActor @Test func liveCaptionAndWarningControlsFitCompactAndWideLayouts() throws {
        let text = "Studio · Channels 1–2\nDraft · The interview starts now.\n[applause]"
        let view = VStack(alignment: .leading, spacing: 4) {
            RecordingInputWarningsView(warnings: ["Input reached full scale"])
            LiveRecordingCaptionView(text: text, mark: {})
        }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view.padding(12).defaultAppStorage(try #require(UserDefaults(suiteName: UUID().uuidString)))))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (name, width, appearance) in [("compact", 320, NSAppearance.Name.darkAqua), ("wide", 680, .aqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: width, height: 124))
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(InterfaceShortcuts().controls(in: window).contains { $0.target.title.localizedStandardContains("set recording marker") })
            try render(window, as: "capture-" + name)
        }
    }

    @MainActor @Test func recoveredRecordingHistoryShowsEventsWithAuditionAvailableOffscreen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rows = [RecordingHistory.Entry(kind: .caption, range: 5..<88, text: "The studio door is open.", source: "Studio microphone · Channel 1", channelRange: 0..<1),
                    RecordingHistory.Entry(kind: .sound, range: 106..<190, text: "Applause", source: "Studio microphone · Channel 1", channelRange: 0..<1),
                    RecordingHistory.Entry(kind: .warning, range: 330..<331, text: "Input reached full scale", source: "Studio microphone · Channel 1", channelRange: 0..<1)]
        try JSONEncoder().encode(RecordingHistory(sampleRate: 100, entries: rows)).write(to: RecordingHistory.location(in: folder))
        let take = RecoverableTake(id: folder, date: .now, seconds: 4, bytes: 0, finished: true, hasHistory: true)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(RecordingHistorySheet(take: take)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func hasEnabledAudition(_ element: AnyObject) -> Bool {
            if AUditControlString(element, "AXIdentifier") == "history.audition" { return AUditControlEnabled(element) }
            return AUditControlChildren(element).contains { hasEnabledAudition($0 as AnyObject) }
        }
        let content = try #require(window.contentView)
        let deadline = ContinuousClock.now + .seconds(3)
        while !hasEnabledAudition(content), .now < deadline {
            await Task.yield()
            content.layoutSubtreeIfNeeded()
        }
        #expect(hasEnabledAudition(content))
        for (name, size, appearance) in [("compact", NSSize(width: 360, height: 310), NSAppearance.Name.aqua),
                                          ("wide", NSSize(width: 580, height: 410), NSAppearance.Name.darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            try render(window, as: "history-" + name)
        }
    }

    @MainActor private func render(_ window: NSWindow, as name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_CAPTION_VISUALS"] else { return }
        let content = try #require(window.contentView)
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(size: content.bounds.size, flipped: false) { bounds in
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                bounds.fill()
                let layer = NSImage(size: bounds.size)
                layer.addRepresentation(bitmap)
                layer.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        let data = try #require(image.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appending(path: name + ".png"))
    }
}

extension CaptionAnalysisTests {
    @Test func unicodeRepeatedWordsMapToTheCorrectFramesAndKeepTheirTimingAfterCorrection() throws {
        let words = [TranscriptWord(text: "café", range: 8..<18), TranscriptWord(text: "café", range: 21..<37)]
        let row = AudioLandmark(kind: .transcript, range: 8..<37, text: "Café, café!", words: words,
                                sourceLabel: "🎙 Host", translation: "Coffee")
        let map = TranscriptPassage([row])
        let second = (map.text as NSString).range(of: "café", options: .backwards)
        let selected = map.selected(second)
        #expect(TranscriptPassage.bounds(selected) == 21..<37)
        #expect(map.textRange(for: 22..<36, tracks: []) == second)
        let correction = try map.corrected(#require(selected.first), with: "coffee", in: [row])
        let updated = try #require(correction.first)
        #expect(updated.text == "Café, coffee!")
        #expect(updated.words.map(\.range) == [8..<18, 21..<37])
        #expect(updated.translation == nil)
    }

    @Test func untimedTextSelectsTheWholeCaptionWithoutInventingWordTimes() {
        let map = TranscriptPassage([.init(kind: .transcript, range: 100..<800, text: "two words")])
        #expect(TranscriptPassage.bounds(map.selected(NSRange(location: 1, length: 2))) == 100..<800)
        #expect(map.selected(NSRange(location: NSNotFound, length: 0)).isEmpty)
        #expect(map.textRange(for: 0..<100, tracks: []) == nil)
    }

    @Test func levelMatchedComparisonDoesNotChangeTheSources() async throws {
        let quiet = try AudioClip(samples: [Array(repeating: 0.02, count: 800)], sampleRate: 8_000)
        let loud = try AudioClip(samples: [Array(repeating: 0.5, count: 800)], sampleRate: 8_000)
        let preview = try await TranscriptPassage.matched([quiet, loud])
        #expect(preview.frameCount == 1600)
        let values = preview.samples(channel: 0, in: 0..<1600)
        #expect(abs(values[0] - values[800]) < 1e-6)
        #expect(loud.samples(channel: 0, in: 0..<1) == [0.5])
    }
}

extension CaptionAnalysisTests {
    @Test func dropFrameOmitsLabelsWithoutDroppingAnyAudioFrames() throws {
        let rate = ProgrammeTimecode.Rate.ntscDrop
        #expect(rate.string(1799) == "00:00:59;29")
        #expect(rate.string(1800) == "00:01:00;02")
        #expect(rate.string(17982) == "00:10:00;00")
        #expect(try rate.parse("01:00:00;00") == 107892)
        #expect(throws: ToolFailure.self) { try rate.parse("00:01:00;01") }
        #expect(throws: ToolFailure.self) { try rate.parse("01:00:00:00") }
        #expect(ProgrammeTimecode.Rate.sixtyDrop.string(3600) == "00:01:00;04")
        #expect(ProgrammeTimecode.Rate.sixtyDrop.string(35964) == "00:10:00;00")
    }

    @Test func exactFractionalFrameSeeksAndMidnightRollover() throws {
        for rate in ProgrammeTimecode.Rate.allCases {
            let clock = ProgrammeTimecode(rate: rate, origin: rate.day - 1, videoOrigin: rate.day - 1)
            for sampleRate in [44_100.0, 48_000, 96_000] {
                for picture in [0, 1, 2, 999, 17_982, 107_892, rate.day - 1] {
                    let sample = try rate.firstSample(picture, rate: sampleRate)
                    let label = try clock.string(sample: sample, clock: sampleRate)
                    #expect(try clock.sample(label, clock: sampleRate) == sample)
                    #expect(try rate.index(sample: sample, rate: sampleRate) == picture)
                    if sample > 0 { #expect(try rate.index(sample: sample - 1, rate: sampleRate) == picture - 1) }
                }
            }
        }
        let offset = ProgrammeTimecode(rate: .pal, origin: 100, videoOrigin: 125)
        #expect(offset.movieTime(sample: 24000, clock: 48000) == -0.5)
        #expect(offset.movieTime(sample: 96000, clock: 48000) == 1)
    }
}

extension CaptionAnalysisTests {
    @Test func deliveryChecksMatchTheFileAndLeaveCaptionDataUntouched() async throws {
        let host = AudioLandmark(kind: .transcript, range: 0..<1_200, text: "On air", sourceLabel: "Presenter", translation: "En direct")
        let child = AudioLandmark(kind: .transcript, range: 100..<900, text: "Live", translation: "Direct")
        let next = AudioLandmark(kind: .sound, range: 1_220..<4_000, text: "applause")
        let rows = [host, child, next]
        let original = try CaptionFile.contents(rows, rate: 1_000, format: .srt, language: .bilingual)
        var rules = CaptionDelivery()
        rules.lines = 1
        rules.characters = 12
        rules.maximum = 2
        rules.clock = .pal
        let issues = try await rules.check(rows, rate: 1_000, language: .bilingual)
        #expect(Set(issues.filter { $0.row == host.id }.map(\.rule)) == [.length, .lines, .speed])
        #expect(Set(issues.filter { $0.row == child.id }.map(\.rule)) == [.brief, .lines, .overlap, .grid])
        #expect(Set(issues.filter { $0.row == next.id }.map(\.rule)) == [.long, .gap, .grid])
        #expect(Set(issues.map(\.id)).count == issues.count)
        #expect(try CaptionFile.contents(rows, rate: 1_000, format: .srt, language: .bilingual) == original)
        rules.speakers = false
        let noSpeakers = try await rules.check(rows, rate: 1_000, language: .bilingual)
        #expect(noSpeakers.filter { $0.row == host.id }.map(\.rule) == [.lines])
        let file = try CaptionFile.contents(rows, rate: 1_000, format: .vtt, language: .bilingual, speakers: false)
        #expect(file.contains("On air\nEn direct") && !file.contains("Presenter"))
    }

    @Test func deliveryFlagsMissingTranslationAndOutOfRangeTimes() async throws {
        let rows = [AudioLandmark(kind: .transcript, range: 80..<1_200, text: "Hello"),
                    AudioLandmark(kind: .transcript, range: 2_000..<8_000, text: "Goodbye")]
        let issues = try await CaptionDelivery().check(rows, rate: 1_000, language: .translated, ends: [rows[1].id: 6_000])
        #expect(issues.map(\.rule) == [.empty, .bounds])
        #expect(throws: (any Error).self) { try CaptionFile.contents(rows, rate: 1_000, format: .srt, language: .translated) }
    }

    @MainActor @Test func captionReportProvidesIndependentNavigationAndAdvisoryExport() async throws {
        let rows = [AudioLandmark(kind: .transcript, range: 300..<910, text: "Welcome to the studio.", sourceLabel: "Host"),
                    AudioLandmark(kind: .transcript, range: 860..<2_400, text: "Good morning.", sourceLabel: "Guest")]
        let delivery = CaptionDelivery()
        let issues = try await delivery.check(rows, rate: 1_000, language: .original)
        let check = CaptionCheck(rows: rows, rate: 1_000, language: .original, format: .srt, delivery: delivery, issues: issues)
        var located: UUID?
        var exported = false
        let view = CaptionCheckView(check: check, current: true, play: { _ in }, locate: { located = $0 }, export: { exported = true })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        window.title = "Caption Delivery"
        defer { window.close() }
        for (appearance, width, suffix) in [(NSAppearance.Name.aqua, 550, ""), (.darkAqua, 720, "-dark")] {
            window.setContentSize(.init(width: width, height: 480))
            try captureQualityWindow(window, name: "caption-delivery" + suffix, appearance: appearance)
        }
        func press(_ name: String) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let action = try #require(InterfaceShortcuts().controls(in: window).first {
                CaptionCheckView.targets.contains($0.target) && ShortcutTarget(id: $0.target.id)?.title.hasSuffix(" › captionCheck." + name + " — Activate") == true
            })
            #expect(action.enabled)
            #expect(action.perform())
        }
        try press("next")
        try press("next")
        try press("show")
        #expect(located == rows[1].id)
        try press("export")
        #expect(exported)
    }

    @MainActor @Test func captionDefaultsAreSearchableAndCanBeChangedIndependently() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        #expect(CaptionDelivery(defaults: defaults) == CaptionDelivery())
        defaults.set("vtt", forKey: "caption.format")
        defaults.set(false, forKey: "caption.speakers")
        let actual = CaptionDelivery(defaults: defaults)
        #expect(actual.format == .vtt && !actual.speakers)
        let entries = SettingEntry.catalogue(in: defaults)
        #expect(SettingEntry.captionEntries.allSatisfy { entry in entries.contains { $0.key == entry.key } })
        let view = Form { CaptionDeliverySettings() }.formStyle(.grouped).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 540))
        try captureQualityWindow(window, name: "caption-delivery-settings", appearance: .aqua)
        window.setContentSize(.init(width: 680, height: 540))
        try captureQualityWindow(window, name: "caption-delivery-settings-dark", appearance: .darkAqua)
    }
}

extension CaptionAnalysisTests {
    @MainActor @Test func textAndTimingCanBeUndoneWithoutChangingSamples() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let clip = try AudioClip.silence(frames: 8_000, sampleRate: 8_000, channels: 1)
        let document = SoundDocument()
        defer { document.close(); defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        document.waveform = EditorSession(clip: clip, displayName: "Interview", speech: speech, defaults: defaults, audio: SilentPlayback())
        let model = AnalysisWorkspace(document: document, defaults: defaults, transport: SilentPlayback())
        let old = AudioLandmark(kind: .transcript, range: 10..<3_500, text: "Eve")
        model.editCaptions([old])
        var corrected = old
        corrected.correct("Eva")
        model.editCaptions([corrected])
        #expect(model.undoLabel == "Undo Correct Caption Text")
        var moved = corrected
        moved.range = 55..<3_500
        model.editCaptions([moved])
        #expect(model.undoLabel == "Undo Change Caption Timing")
        model.undoAnalysis()
        #expect(model.results.captions == [corrected])
        model.undoAnalysis()
        #expect(model.results.captions == [old])
        #expect(document.waveform?.clip.sampleIdentity == clip.sampleIdentity)
    }
}
