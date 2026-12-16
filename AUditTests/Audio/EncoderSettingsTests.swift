import AppKit
import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct EncoderSettingsTests {
    @MainActor @Test(arguments: AudioEncoding.allCases)
    func tagOnlySavePreservesPacketsAndUndoRestoresTheOpenedBytes(_ codec: AudioEncoding) async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Source." + codec.fileExtension)
        // Open using the real document content type so the test reaches the same retained-encoding save path
        // as an opened file.
        let type: String
        switch codec {
        case .wave: type = "com.microsoft.waveform-audio"
        case .aiff: type = "public.aiff-audio"
        case .flac: type = "org.xiph.flac"
        case .mp3: type = "public.mp3"
        case .alac, .aac: type = "com.apple.m4a-audio"
        case .opus: type = "org.xiph.opus"
        case .vorbis: type = "org.xiph.ogg-vorbis"
        }
        let tone = (0..<16_000).map { Float(sin(Double($0) / 13)) / 2 }
        let clip = try AudioClip(samples: [tone], sampleRate: 48_000)
        try AudioFiles.write(clip, to: url, encoding: codec)
        let fingerprint = try EncodedAudioFingerprint.read(url, encoding: codec)
        let original = try Data(contentsOf: url)
        let doc = try SoundDocument(contentsOf: url, ofType: type)
        defer { doc.close() }
        doc.makeWindowControllers()
        let editor = try #require(doc.session)
        let undo = try #require(doc.undoManager)
        undo.groupsByEvent = false
        func save() async throws {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                doc.save(to: url, ofType: type, for: .saveOperation) { error in
                    if let error { c.resume(throwing: error) } else { c.resume() }
                }
            }
        }
        var tagged = editor.clip
        var info = tagged.sourceFormat?.fileInformation ?? .init()
        var values = info.values
        values.text["TITLE"] = ["Corrected title"]
        let picture = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg=="))
        values.artwork = picture
        values.mime = "image/png"
        info.update(values)
        tagged.sourceFormat?.fileInformation = info
        undo.beginUndoGrouping()
        editor.change(to: tagged, playhead: 0, selected: 0..<10, name: "Edit File Information")
        undo.endUndoGrouping()
        try await save()
        #expect(try EncodedAudioFingerprint.read(url, encoding: codec) == fingerprint)
        let written = try #require(EmbeddedSoundInfo.read(url)?.values)
        #expect(written.text["TITLE"] == ["Corrected title"])
        #expect(written.artwork == picture)
        undo.beginUndoGrouping()
        editor.change(to: try AudioEffects.gain(editor.clip, decibels: -6), playhead: 0, selected: 0..<10, name: "Change Volume")
        undo.endUndoGrouping()
        undo.undo()
        undo.undo()
        try await save()
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func labelledCentreAndDiscreteMicrophonesUseTheSelectedStereoRouting() async throws {
        var source = try AudioClip(samples: [[0], [0], [1], [1], [0], [0]], sampleRate: 48_000)
        source.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24, floatingPoint: false,
                                    metadata: [:], channelLayout: StereoDownmix.standardFileLayout(channels: 6))
        var options = EncoderSettings(encoding: .wave)
        options.channels = 2
        let stereo = try options.prepare(source).interleaved(0..<1)
        #expect(stereo[0] > 0 && stereo[0] == stereo[1])
        options.stereoRouting = [.off, .off, .off, .right, .off, .off]
        let preview = try await DownmixInput(clip: source, range: 0..<1, channels: Array(0..<6)).audition(options)
        #expect(preview.interleaved(0..<1) == [0, 1])
        #expect(try options.prepare(source).interleaved(0..<1) == preview.interleaved(0..<1))
    }

    @Test func taggedAndBitmapSurroundLayoutsSurviveAProjectRoundTrip() throws {
        try withDirectory { directory in
            let expected: [AudioChannelLabel] = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center,
                                                 kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
            for (tag, bitmap) in [(kAudioChannelLayoutTag_MPEG_5_1_A, UInt32(0)), (kAudioChannelLayoutTag_UseChannelBitmap, UInt32(63))] {
                var clip = try AudioClip(samples: [[0], [0], [0.75], [0], [0], [0]], sampleRate: 48_000)
                let layout = [tag, bitmap, 0].withUnsafeBytes { Data($0) }
                clip.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24, floatingPoint: false,
                                          metadata: [:], channelLayout: layout)
                #expect(StereoDownmix.labels(clip) == expected)
                let id = UUID(), region = TimelineRegion(asset: id, name: "Centre", start: 0, source: 0..<1)
                let track = TimelineTrack(name: "Surround", regions: [region], format: .stereo)
                let url = directory.appending(path: id.uuidString)
                try TimelineArchive.write(TimelineProject(tracks: [track], assets: [id: clip]), to: url)
                let restored = try #require(TimelineArchive.read(from: url).assets[id])
                #expect(StereoDownmix.labels(restored) == expected)
                #expect(restored.interleaved(0..<1) == clip.interleaved(0..<1))
            }
        }
    }

    @Test func packetFingerprintDistinguishesPlaybackRatesForIdenticalPCM() throws {
        try withDirectory { folder in
            let first = folder.appending(path: "48k.wav"), second = folder.appending(path: "24k.wav")
            let values: [[Float]] = [[0, 0.5, -0.25, 0]]
            try AudioFiles.write(AudioClip(samples: values, sampleRate: 48_000), to: first, encoding: .wave)
            try AudioFiles.write(AudioClip(samples: values, sampleRate: 24_000), to: second, encoding: .wave)
            #expect(try AudioFiles.read(first).interleaved(0..<4) == AudioFiles.read(second).interleaved(0..<4))
            #expect(try EncodedAudioFingerprint.read(first, encoding: .wave) != EncodedAudioFingerprint.read(second, encoding: .wave))
        }
    }

    @Test(arguments: [false, true]) func retainedSaveUsesTheStagedInodeAfterThePublishedFileIsReplaced(copy: Bool) throws {
        try withDirectory { folder in
            let source = folder.appending(path: "source.wav"), saved = folder.appending(path: "saved.wav")
            let undo = folder.appending(path: "restored.wav")
            let values = try AudioClip(samples: [[0.5, -0.25]], sampleRate: 48_000)
            // Start with an existing destination. It still contains these bytes at capture time.
            let previousContents = Data([1, 2, 3])
            try previousContents.write(to: saved)
            var retained: OriginalAudioFile?
            let capture: (URL) -> Void = { stage in
                #expect(stage != saved && (try? Data(contentsOf: saved)) == previousContents)
                retained = OriginalAudioFile(stage)
            }
            if copy {
                try AudioFiles.write(values, to: source, encoding: .wave)
                try #require(OriginalAudioFile(source)).copy(to: saved, encoding: .wave, patch: nil, beforePublishing: capture)
            } else {
                try AudioFiles.write(values, to: saved, encoding: .wave, beforePublishing: capture)
            }
            let published = try Data(contentsOf: saved)
            try Data([4, 5, 6]).write(to: saved, options: .atomic)
            try #require(retained).copy(to: undo, encoding: .wave, patch: nil)
            #expect(try Data(contentsOf: undo) == published)
            #expect(try Data(contentsOf: saved) == Data([4, 5, 6]))
        }
    }

    @Test func externalSourceModificationLeavesTheSaveDestinationIntact() throws {
        try withDirectory { directory in
            let source = directory.appending(path: "Opened.wav"), output = directory.appending(path: "Saved.wav")
            try Data([0, 1]).write(to: source)
            try Data([2, 3]).write(to: output)
            let opened = try #require(OriginalAudioFile(source))
            try Data([4, 5, 6]).write(to: source)
            #expect(throws: (any Error).self) { try opened.copy(to: output, encoding: .wave, patch: nil) }
            #expect(try Data(contentsOf: output) == Data([2, 3]))
        }
    }

    private let wavType = "com.microsoft.waveform-audio"

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func encoderDefaultsAreIndependentAndExportChangesAreLocal() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = EncoderSettings(encoding: .wave)
        options.sampleType = .float64
        options.save(in: defaults)
        var local = EncoderSettings.defaults(for: .wave, in: defaults)
        local.sampleType = .int16
        #expect(EncoderSettings.defaults(for: .wave, in: defaults) == options)
        #expect(EncoderSettings.defaults(for: .aiff, in: defaults).sampleType == .source)
    }

    @Test func exportConvertsChannelsRateAndCuesWithoutChangingDocument() throws {
        try withDirectory { directory in
            var clip = try AudioClip(samples: [[Float](repeating: 0.25, count: 8000), [Float](repeating: 0.5, count: 8000)], sampleRate: 8000)
            // The cue at 2,000 frames is one-quarter second into the 8 kHz source. A 16 kHz export should carry
            // it at frame 4,000 while leaving the clip's original cue and channel count unchanged.
            clip.cuePoints = [.init(frame: 2000, name: "Quarter")]
            var settings = EncoderSettings(encoding: .wave)
            settings.sampleType = .int16
            settings.sampleRate = 16_000
            settings.channels = 1
            let url = directory.appending(path: "mix.wav")
            try AudioFiles.write(clip, to: url, settings: settings)
            let loaded = try AudioFiles.read(url)
            #expect(loaded.channelCount == 1)
            #expect(loaded.sampleRate == 16_000)
            #expect(loaded.frameCount == 16_000)
            #expect(loaded.sourceFormat?.bits == 16)
            #expect(loaded.cueFrames == [4000])
            #expect(clip.cueFrames == [2000])
            #expect(clip.channelCount == 2)
        }
    }

    @Test func sixChannelExportsCanKeepAllChannelsOrFoldDownToStereo() throws {
        let planes = (1...6).map { [Float](repeating: Float($0) / 8, count: 4800) }
        let clip = try AudioClip(samples: planes, sampleRate: 48_000)
        var settings = EncoderSettings(encoding: .wave)
        settings.sampleRate = 44_100
        let multi = try settings.prepare(clip)
        #expect(multi.channelCount == 6)
        #expect(multi.frameCount == 4410)
        for channel in planes.indices {
            #expect(abs(multi.interleaved(200..<201)[channel] - Double(planes[channel][0])) < 0.00001)
        }
        settings.sampleRate = 0
        settings.channels = 2
        #expect(try settings.prepare(clip).interleaved(0..<1) == [0.375, 0.5])
        settings.channels = 1
        #expect(try settings.prepare(clip).interleaved(0..<1) == [0.4375])
    }

    @Test func floatOutputRetainsSamplesOverFullScale() throws {
        try withDirectory { directory in
            let clip = try AudioClip(samples: [[1.5, -2, 0.125]], sampleRate: 44_100)
            for codec in [AudioEncoding.wave, .aiff] {
                var options = EncoderSettings(encoding: codec)
                options.sampleType = .float64
                let url = directory.appending(path: "float." + codec.fileExtension)
                try AudioFiles.write(clip, to: url, settings: options)
                let loaded = try AudioFiles.read(url)
                #expect(loaded.sourceFormat?.floatingPoint == true)
                #expect(loaded.sourceFormat?.bits == 64)
                #expect(loaded.interleaved(0..<3) == clip.interleaved(0..<3))
            }
        }
    }

    @Test func tpdfDitherIsBoundedAndAnExactSameDepthCopyStaysQuiet() throws {
        var options = EncoderSettings(encoding: .wave)
        options.dither = true
        var clip = try AudioClip.silence(frames: 2048, sampleRate: 44_100, channels: 1)
        clip.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24,
                                  floatingPoint: false, metadata: [:], channelLayout: nil)
        #expect(!options.shouldDither(clip, bits: 24))
        #expect(options.shouldDither(clip, bits: 16))
        var quantizer = PCMQuantizer(bits: 16, dither: true, seed: 1)
        let values = Set((0..<2048).map { _ in quantizer.quantize(0) })
        #expect(values == [-1, 0, 1])
    }

    @Test func losslessEncodersRespectRequestedPrecision() throws {
        try withDirectory { directory in
            let clip = try AudioClip(samples: [[0.25, -0.5, 0.125, 0]], sampleRate: 48_000)
            for codec in [AudioEncoding.flac, .alac] {
                var settings = EncoderSettings(encoding: codec)
                settings.sampleType = .int16
                settings.flacCompression = 8
                let url = directory.appending(path: "lossless." + codec.fileExtension)
                try AudioFiles.write(clip, to: url, settings: settings)
                let result = try AudioFiles.read(url)
                #expect(result.interleaved(0..<4) == clip.interleaved(0..<4))
                #expect(result.sourceFormat?.bits == 16)
            }
        }
    }

    @Test func mp3SavesMatchRecordedVariableQualityAndConstantBitrate() throws {
        try withDirectory { directory in
            let clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 2)
            let url = directory.appending(path: "source.mp3")
            for mode in [EncoderSettings.MP3Mode.variable, .constant, .average] {
                var original = EncoderSettings(encoding: .mp3)
                original.mp3Mode = mode
                original.mp3Quality = 6
                original.bitrate = 192_000
                try AudioFiles.write(clip, to: url, settings: original)
                let loaded = try AudioFiles.read(url)
                let settings = try EncoderSettings.source(at: url, clip: loaded)
                #expect(settings.mp3Mode == original.mp3Mode)
                if mode == .variable { #expect(settings.mp3Quality == 6) }
                else { #expect(settings.bitrate == 192_000) }
            }
        }
    }

    @Test func lossySourceRateCanBeUsedForSubsequentSaves() throws {
        try withDirectory { directory in
            let frames = 24_000
            let samples = (0..<frames).map { Float(sin(Double($0) / 12) * 0.5) }
            let clip = try AudioClip(samples: [samples, samples], sampleRate: 48_000)
            // Read the written bitrate through the source-settings path used for later saves. Each lossy
            // container reports its own codec information after the same requested rate.
            for codec in [AudioEncoding.opus, .vorbis, .aac] {
                var original = EncoderSettings(encoding: codec)
                original.bitrate = 96_000
                let url = directory.appending(path: "source." + codec.fileExtension)
                try AudioFiles.write(clip, to: url, settings: original)
                let loaded = try AudioFiles.read(url)
                let matched = try EncoderSettings.source(at: url, clip: loaded)
                #expect(matched.encoding == codec)
                #expect(matched.bitrate > 0)
                if codec == .aac { #expect(matched.bitrate == original.bitrate) }
                try AudioFiles.write(loaded, to: url, settings: matched)
                #expect(try AudioFiles.read(url).frameCount == frames)
            }
        }
    }

    @Test(arguments: [AudioEncoding.flac, .mp3, .opus, .wave, .alac])
    func exportFiltersTagsArtworkAndCuesIndependently(_ encoding: AudioEncoding) throws {
        try withDirectory { folder in
            let source = folder.appending(path: "source." + encoding.fileExtension)
            let output = folder.appending(path: "output." + encoding.fileExtension)
            let clip = try AudioClip.silence(frames: 4800, sampleRate: 48_000, channels: 1)
            try AudioFiles.write(clip, to: source, encoding: encoding)
            var tagged = try AudioFiles.read(source)
            let picture = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg=="))
            var info = EmbeddedSoundInfo()
            info.update(.init(text: ["TITLE": ["The take"]], artwork: picture, mime: "image/png"))
            tagged.sourceFormat?.fileInformation = info
            tagged.cuePoints = [.init(frame: 20, name: "Start")]
            try AudioFiles.write(tagged, to: source, encoding: encoding)
            let original = try AudioFiles.read(source)
            var settings = EncoderSettings(encoding: encoding)
            settings.includeTags = false
            try AudioFiles.write(original, to: output, settings: settings)
            var result = try AudioFiles.read(output)
            #expect(result.sourceFormat?.fileInformation?.values.text["TITLE"] == nil)
            #expect(result.sourceFormat?.fileInformation?.values.artwork == picture)
            #expect(result.cueFrames == original.cueFrames)
            settings.includeTags = true
            settings.includeArtwork = false
            settings.includeCues = false
            try AudioFiles.write(original, to: output, settings: settings)
            result = try AudioFiles.read(output)
            #expect(result.sourceFormat?.fileInformation?.values.text["TITLE"] == ["The take"])
            #expect(result.sourceFormat?.fileInformation?.values.artwork == nil)
            #expect(result.cueFrames.isEmpty)
        }
    }

    @MainActor @Test func uneditedLossyDocumentRetainsItsExactStreamAcrossSaves() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: url) }
        let audio = try AudioClip(samples: [(0..<16_000).map { Float(sin(Double($0)/5)) }], sampleRate: 32_000)
        try AudioFiles.write(audio, to: url, encoding: .mp3)
        let bytes = try Data(contentsOf: url)
        let doc = try SoundDocument(contentsOf: url, ofType: "public.mp3")
        defer { doc.close() }
        for _ in 0..<2 {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                doc.save(to: url, ofType: "public.mp3", for: .saveOperation) { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @MainActor @Test func openedWaveSaveUsesSourceDepthDespiteConflictingNewFileDefaults() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var options = EncoderSettings(encoding: .wave)
        options.sampleType = .float64
        let clip = try AudioClip(samples: [[1.5, 0.25, -0.5]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: url, settings: options)
        options.sampleType = .int16
        options.channels = 2
        options.sampleRate = 8000
        options.save(in: defaults)
        let document = try SoundDocument(contentsOf: url, ofType: wavType)
        defer { document.close() }
        document.encoderDefaults = defaults
        document.makeWindowControllers()
        let editor = try #require(document.session)
        editor.select(1..<2)
        editor.perform(.deleteSelection)
        try await save(document, to: url, operation: .saveOperation)
        let loaded = try AudioFiles.read(url)
        #expect(loaded.sourceFormat?.bits == 64)
        #expect(loaded.channelCount == 1)
        #expect(loaded.sampleRate == 48_000)
        #expect(loaded.interleaved(0..<loaded.frameCount) == [1.5, -0.5])
    }

    @MainActor @Test func failedSaveAsReleasesTheWriteAndKeepsNewFileDefaultsForRetry() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let document = SoundDocument()
        defer { document.close() }
        document.encoderDefaults = defaults
        let blocker = folder.appending(path: "regular-file")
        let contents = Data([12, 14])
        try contents.write(to: blocker)
        var options = EncoderSettings(encoding: .wave)
        options.sampleType = .float32
        options.save(in: defaults)
        await #expect(throws: (any Error).self) {
            try await save(document, to: blocker.appending(path: "failed.wav"), operation: .saveAsOperation)
        }
        #expect(!document.savingAudio)
        #expect(try Data(contentsOf: blocker) == contents)
        options.sampleType = .int16
        options.save(in: defaults)
        let retry = folder.appending(path: "retry.wav")
        try await save(document, to: retry, operation: .saveAsOperation)
        let actual = try AudioFiles.read(retry).sourceFormat
        #expect(actual?.bits == 16 && actual?.floatingPoint == false)
    }

    @MainActor @Test func firstSaveAppliesDefaultsAndSubsequentSaveKeepsThem() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let document = SoundDocument()
        defer { document.close() }
        document.encoderDefaults = defaults
        var options = EncoderSettings(encoding: .wave)
        options.sampleType = .float32
        options.save(in: defaults)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await save(document, to: url, operation: .saveAsOperation)
        options.sampleType = .int8
        options.save(in: defaults)
        try await save(document, to: url, operation: .saveOperation)
        #expect(try AudioFiles.read(url).sourceFormat?.floatingPoint == true)
    }

    @MainActor private func save(_ document: SoundDocument, to url: URL, operation: NSDocument.SaveOperationType) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            document.save(to: url, ofType: wavType, for: operation) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

extension EncoderSettingsTests {
    private func taggedSource() throws -> AudioClip {
        let left = (0..<48_000).map { Float(sin(Double($0) * 0.04) * 0.6) }
        let right = (0..<48_000).map { Float(sin(Double($0) * 0.08) * 0.15) }
        let silence = [Float](repeating: 0, count: left.count)
        var clip = try AudioClip(samples: [right, silence, left, silence], sampleRate: 48_000)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg=="))
        var info = EmbeddedSoundInfo()
        info.update(.init(text: ["TITLE": ["Reading"]], artwork: png, mime: "image/png"))
        clip.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 24,
                                  floatingPoint: false, metadata: [:], containerTags: ["cart": Data("demo".utf8)])
        clip.sourceFormat?.fileInformation = info
        clip.cuePoints = [.init(frame: 24_000, name: "Verse")]
        return clip
    }

    @Test(arguments: [AudioEncoding.wave, .flac, .aac])
    func exportMapsAndResamplesOnceAndKeepsPortableMetadata(_ codec: AudioEncoding) throws {
        try withDirectory { folder in
            let clip = try taggedSource()
            let original = folder.appending(path: "audit-demo.wav")
            try AudioFiles.write(clip, to: original, encoding: .wave)
            let source = try AudioFiles.read(original)
            #expect(source.sourceFormat?.bits == 24 && source.channelCount == 4)
            var settings = EncoderSettings(encoding: codec, sampleRate: 44_100, conversionQuality: .high,
                                           channels: 2, stereoRouting: [.right, .off, .left, .off])
            if codec != .aac { settings.sampleType = .int16; settings.dither = true }
            var policy = ExportMetadataPolicy()
            policy[.privateTags] = .omit
            let resolved = policy.resolve(settings, source: .waveform(source, 0..<0, []))
            let output = folder.appending(path: "converted." + codec.fileExtension)
            try AudioFiles.write(source, to: output, settings: resolved.settings)
            let decoded = try AudioFiles.read(output)
            #expect(decoded.channelCount == 2 && decoded.sampleRate == 44_100)
            #expect(decoded.frameCount == 44_100)
            if codec != .aac { #expect(decoded.sourceFormat?.bits == 16) }
            let channels = decoded.interleaved(4_000..<5_000)
            let left = stride(from: 0, to: channels.count, by: 2).map { abs(channels[$0]) }.max() ?? 0
            let right = stride(from: 1, to: channels.count, by: 2).map { abs(channels[$0]) }.max() ?? 0
            #expect(abs(left - 0.6) < 0.03 && abs(right - 0.15) < 0.03)
            #expect(decoded.sourceFormat?.containerTags["cart"] == nil)
            #expect(decoded.sourceFormat?.fileInformation?.values.text["TITLE"] == ["Reading"])
            #expect(decoded.sourceFormat?.fileInformation?.values.artwork == clip.sourceFormat?.fileInformation?.values.artwork)
            #expect(decoded.cueFrames == [22_050])
        }
    }

    @Test func noDitherForChannelCopiesAtTheOriginalPrecision() throws {
        let clip = try taggedSource()
        var settings = EncoderSettings(encoding: .wave, channels: 2, stereoRouting: [.left, .off, .right, .off], dither: true)
        #expect(!settings.shouldDither(clip, bits: 24))
        settings.stereoRouting = [.left, .right, .left, .right]
        #expect(settings.shouldDither(clip, bits: 24))
        settings.sampleType = .float32
        #expect(!settings.shouldDither(clip, bits: 32))
    }

    @Test func askingAboutUnsupportedFieldsNeverSilentlyOverridesPreserve() throws {
        let source = ExportSource.waveform(try taggedSource(), 0..<0, [])
        var rules = ExportMetadataPolicy()
        rules[.markers] = .ask
        rules[.unsupported] = .ask
        rules[.privateTags] = .omit
        let settings = EncoderSettings(encoding: .opus)
        #expect(rules.resolve(settings, source: source).questions.contains(.markers))
        let blocked = rules.resolve(settings, source: source, answers: [.markers: true, .unsupported: true])
        #expect(blocked.blocked && !blocked.warnings.isEmpty)
        let omitted = rules.resolve(settings, source: source, answers: [.markers: false])
        #expect(omitted.questions.isEmpty && omitted.issue == nil && !omitted.settings.includeCues)
    }
}
