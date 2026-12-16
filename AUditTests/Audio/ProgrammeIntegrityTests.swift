import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct ProgrammeIntegrityTests {
    private func programme() throws -> AudioClip {
        // Different frequencies identify every speaker even through a lossy encoder.
        // LFE is last in this source and fourth in the editor's canonical layout.
        let channels = [300, 500, 700, 900, 1100, 80].map { frequency in
            (0..<48_000).map { Float(0.05 * sin(Double($0 * frequency) * .pi / 24_000)) }
        }
        var clip = try AudioClip(samples: channels, sampleRate: 48_000)
        clip.sourceFormat = .init(fileExtension: "aiff", formatID: kAudioFormatLinearPCM,
                                  bits: 24, floatingPoint: false, metadata: [:],
                                  channelLayout: StereoDownmix.layout([kAudioChannelLabel_Left, kAudioChannelLabel_Right,
                                      kAudioChannelLabel_Center, kAudioChannelLabel_LeftSurround,
                                      kAudioChannelLabel_RightSurround, kAudioChannelLabel_LFEScreen]))
        return clip
    }

    @Test(arguments: [AudioEncoding.flac, .opus, .vorbis])
    func eachSpeakerRetainsItsSignal(_ format: AudioEncoding) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + format.fileExtension)
        defer { try? FileManager.default.removeItem(at: url) }
        try AudioFiles.write(programme(), to: url, encoding: format)
        let decoded = try AudioFiles.read(url)
        #expect(decoded.channelCount == 6)
        for (channel, frequency) in [300, 500, 700, 80, 900, 1100].enumerated() {
            // Correlate the middle half second against the intended speaker's tone.
            let samples = decoded.samples(channel: channel, in: 12_000..<36_000)
            var correlation = 0.0
            for (frame, sample) in samples.enumerated() {
                correlation += Double(sample) * sin(Double(frame * frequency) * .pi / 24_000)
            }
            #expect(correlation > 400)
        }
    }

    @Test func aMissingCentreCannotBeReplacedWithLFE() throws {
        let subset = try programme().selectingChannels([0, 1, 5, 3, 4])
        #expect(throws: AudioEditError.self) { try EncoderSettings(encoding: .flac).prepare(subset) }
    }

    @Test func programmeAndSubsetMeasureBySpeakerRole() throws {
        let clip = try programme()
        let canonical = try clip.selectingChannels([0, 1, 2, 5, 3, 4])
        let reordered = try #require(LevelAnalysis.measure(clip, loudness: true).level)
        let reference = try #require(LevelAnalysis.measure(canonical, loudness: true).level)
        #expect(abs(reordered - reference) < 1e-8)
        let subset = try LevelAnalysis.readings(clip, channels: [5, 2], loudness: true, includeRange: false)
        let centre = try #require(subset.channels.last?.level)
        #expect(abs(try #require(subset.combined.level) - centre) < 1e-8)
        #expect(subset.channels.first?.level != nil)
    }

    @Test func finalSampleCarriesOneFramesWeight() throws {
        let signal = Array(repeating: Float(0.125), count: 2400) + [1]
        let clip = try AudioClip(samples: [signal, signal], sampleRate: 48_000)
        let expected = 10 * log10((2400.0 / 64 + 1) / 2401)
        for gated in [false, true] {
            let readings = try LevelAnalysis.readings(clip, channels: [0, 1], loudness: false, includeRange: false, gatedRMS: gated)
            for reading in readings.channels + [readings.combined] {
                #expect(abs(try #require(reading.level) - expected) < 1e-8)
            }
        }
    }

    @Test func silenceCountsUnlessTheGateIsRequested() throws {
        let signal = Array(repeating: Float(0.125), count: 24_000) + Array(repeating: Float(0), count: 24_000)
        let clip = try AudioClip(samples: [signal], sampleRate: 48_000)
        for gate in [0.0, 1.0] {
            let matched = try CatalogEffect.matchVolume.render(clip, values: ["target": -18, "rmsGate": gate])
            let level = try #require(LevelAnalysis.measure(matched, loudness: false).level)
            #expect(abs(level + 18 + gate * 10 * log10(2.0)) < 1e-5)
        }
    }
}

extension ProgrammeIntegrityTests {
    @Test(arguments: [48_000, 44_100])
    func exportingAnExcerptMovesBothClocksBeforeChangingRate(_ rate: Int) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "source.wav")
        let clip = try AudioClip.silence(frames: 96_000, sampleRate: 48_000, channels: 1)
        try AudioFiles.write(clip, to: file)
        var bext = Data(repeating: 0, count: 602)
        bext[346] = 2
        withUnsafeBytes(of: UInt64(48_000).littleEndian) { bext.replaceSubrange(338..<346, with: $0) }
        let xml = """
            <BWFXML><SPEED><TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_HI>0</TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_HI>
            <TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_LO>48000</TIMESTAMP_SAMPLES_SINCE_MIDNIGHT_LO>
            <TIMESTAMP_SAMPLE_RATE>48000</TIMESTAMP_SAMPLE_RATE></SPEED></BWFXML>
            """
        try ContainerMarkers.append(to: file, wave: true, frameCount: 96_000, cues: [], tags: ["bext": bext, "iXML": Data(xml.utf8)])
        let recorded = try AudioFiles.read(file)
        let plan = try ExportPlan(source: .waveform(recorded, 48_000..<96_000, [0]), scope: .marked,
                                  documentName: "Test", pattern: "{project_name}", settings: [.init(encoding: .wave, sampleRate: rate)])
        let url = folder.appending(path: "clip.wav")
        let output = try await ExportWriter.writeSingle(plan, to: url)
        let format = try #require(AudioFiles.read(url).sourceFormat)
        let bytes = try #require(format.containerTags["bext"])
        #expect(Array(bytes[412..<422]) == Array(repeating: [UInt8(255), 127], count: 5).flatMap { $0 })
        #expect(format.broadcastReference == UInt64(rate * 2))
        #expect(format.xmlReference == UInt64(rate * 2))
        let expected = try #require(output.verification)
        let report = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expected, specification: .init())
        #expect(report.findings.isEmpty)
    }

    @Test func aNewOriginCanBeSetOrRemovedWithoutWrapping() throws {
        let clip = try AudioClip.silence(frames: 10, sampleRate: 48_000, channels: 1)
        let custom = EncoderSettings(encoding: .wave, broadcastMode: .custom, broadcastStart: UInt64.max - 5)
        let timed = try custom.prepare(clip)
        let keep = EncoderSettings(encoding: .wave)
        #expect(try keep.prepare(timed.sliced(5..<10)).sourceFormat?.broadcastReference == UInt64.max)
        let invalid = timed.sliced(6..<10)
        #expect(throws: AudioEditError.self) { try keep.prepare(invalid) }
        let omit = EncoderSettings(encoding: .wave, broadcastMode: .omit)
        #expect(try omit.prepare(invalid).sourceFormat?.broadcastReference == nil)
    }
}

extension ProgrammeIntegrityTests {
    @Test func explicitFLACMaskIsRebuiltForASelectionEvenWithoutTextTags() throws {
        var input = try programme()
        input.sourceFormat?.fileExtension = "flac"
        input.sourceFormat?.containerTags["FLAC channel mask"] = Data("0x3f".utf8)
        let selected = try input.selectingChannels([0, 1, 5, 3, 4])
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".flac")
        defer { try? FileManager.default.removeItem(at: url) }
        try AudioFiles.write(selected, to: url, settings: .init(encoding: .flac, includeTags: false))
        let read = try AudioFiles.read(url)
        #expect(read.sourceFormat?.containerTags["FLAC channel mask"] == Data("0x3b".utf8))
        #expect(StereoDownmix.labels(read) == StereoDownmix.labels(selected))
    }
}

extension ProgrammeIntegrityTests {
    @Test(arguments: [AudioEncoding.mp3, .aac, .alac])
    func chapterTitlesAndPositionsSurviveExportAndCanBeOmitted(_ format: AudioEncoding) throws {
        let samples = (0..<48000).map { Float(0.12 * sin(Double($0) * .pi / 64)) }
        var audio = try AudioClip(samples: [samples], sampleRate: 48000)
        audio.cuePoints = [.init(frame: 0, name: "Introduction"), .init(frame: 12345, name: "Café – 水"),
                           .init(frame: 36000, name: "Finale")]
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "album." + format.fileExtension)
        let written = try AudioFiles.write(audio, to: url, encoding: format)
        let imported = try AudioFiles.read(url)
        let expected = [0, format == .mp3 ? 12336 : 12345, 36000]
        #expect(imported.frameCount == audio.frameCount)
        #expect(imported.cueFrames == expected)
        #expect(written.cues.map(\.frame) == expected)
        #expect(imported.cuePoints.map(\.name) == audio.cuePoints.map(\.name))
        if let directory = ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] {
            let name = "chapter-" + format.rawValue + "." + format.fileExtension
            let path = URL(filePath: directory).appending(path: name)
            try Data(contentsOf: url).write(to: path, options: .atomic)
        }
        var options = EncoderSettings(encoding: format)
        options.includeCues = false
        try AudioFiles.write(imported, to: url, settings: options)
        #expect(try AudioFiles.read(url).cuePoints.isEmpty)
    }

    @Test func chapterCollisionRefusesPublicationAndPreservesPreviousFile() throws {
        var audio = try AudioClip.silence(frames: 48000, sampleRate: 48000, channels: 1)
        audio.cuePoints = [.init(frame: 0, name: "A"), .init(frame: 1, name: "B")]
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: file) }
        let known = Data("previous contents".utf8)
        try known.write(to: file)
        #expect(throws: AudioEditError.self) { try AudioFiles.write(audio, to: file, encoding: .mp3) }
        #expect(try Data(contentsOf: file) == known)
    }

    @Test func malformedChapterLengthsAreBounded() throws {
        let encoded = try ID3Chapters(nil).replacing(with: [.init(time: 0, title: "One")], frames: 8000, rate: 8000)
        for count in 11..<20 { #expect(throws: AudioEditError.self) { try ID3Chapters(Data(encoded.prefix(count))) } }
        var corrupt = try MPEG4UserData.replacingChapters(nil, with: [.init(time: 0, title: "A")])
        corrupt[corrupt.count - 2] = 250
        #expect(throws: AudioEditError.self) { try MPEG4UserData.chapters(in: corrupt) }
    }
}

extension ProgrammeIntegrityTests {
    enum PublicationFault: CaseIterable, Sendable { case diskFull, missingDrive, cancelled }

    /// Inject faults after the staged file is complete. At this point the save
    /// may have spent a long time validating audio and attaching marker data.
    /// Reopen the last good file with an uncancelled task after every failure.
    @Test(arguments: PublicationFault.allCases, [true, false])
    func failedPublicationPreservesSamplesMarkersAndOrigin(_ fault: PublicationFault, originalCopy: Bool) async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let saved = folder.appending(path: "Last good.wav")
        let input = folder.appending(path: "Replacement.wav")
        let frames = 8192
        let samples = (0..<frames).map { Float(($0 % 31) - 15) / 32 }
        var recording = try AudioClip(samples: [samples, samples.reversed().map { $0 }], sampleRate: 48_000)
        recording.cuePoints = [.init(frame: 48, name: "Sync")]
        try AudioFiles.write(recording, to: saved, settings: .init(encoding: .wave, broadcastMode: .custom, broadcastStart: 96_000))
        let before = try Data(contentsOf: saved)
        let replacement = try AudioClip.silence(frames: 80, sampleRate: 48_000, channels: 1)
        try AudioFiles.write(replacement, to: input)
        let original = try #require(OriginalAudioFile(input))
        let task = Task {
            let fail: (URL) throws -> Void = { _ in
                switch fault {
                case .diskFull: throw POSIXError(.ENOSPC)
                case .missingDrive: throw POSIXError(.ENXIO)
                case .cancelled: withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            if originalCopy {
                try original.copy(to: saved, encoding: .wave, patch: nil, beforePublishing: fail)
            } else {
                try AudioFiles.write(replacement, to: saved, beforePublishing: fail)
            }
        }
        do { try await task.value; Issue.record("Published an interrupted save") }
        catch is CancellationError { #expect(fault == .cancelled) }
        catch let error as POSIXError { #expect(error.code == (fault == .diskFull ? .ENOSPC : .ENXIO)) }
        #expect(try Data(contentsOf: saved) == before)
        #expect(try fm.contentsOfDirectory(atPath: folder.path).count == 2)
        let reopened = try AudioFiles.read(saved)
        #expect(reopened.sourceFormat?.broadcastReference == 96_000)
        #expect(reopened.cueFrames == [48])
        #expect(reopened.interleaved(0..<frames) == recording.interleaved(0..<frames))
    }
}
