import Foundation
import Testing
@testable import AUdit

struct DeliveryVerificationTests {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    @Test func aFlaggedExportAuditionsItsWrittenSamplesAndMapsBackThroughTheRangeAndRate() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Use a nonzero source start, one selected channel, and a halved export rate. A flagged output frame
        // then tests both coordinate transforms when mapped back to the editor.
        let range = 12_000..<60_000
        let signal = (0..<72_000).map { frame in frame == 36_000 ? 0.95 : Float(sin(Double(frame) * 0.13) * 0.05) }
        var clip = try AudioClip(samples: [[Float](repeating: 0, count: signal.count), signal], sampleRate: 48_000)
        clip.cuePoints = [.init(frame: 24_000, name: "Voice")]
        let plan = try ExportPlan(source: .waveform(clip, range, [1]), scope: .marked,
                                  documentName: "Voice", pattern: "{project_name}", settings: [.init(encoding: .wave, sampleRate: 24_000)])
        let outputs = try await ExportWriter.writeReviewed(plan, to: folder, collision: .number)
        let output = try #require(outputs.first)
        let expected = try #require(output.verification)
        let report = try await DeliveryVerification.inspect(output.url, accessURL: folder, expectation: expected,
                                                             specification: .init(maximumTruePeak: -20))
        let measured = try #require(report.reading)
        #expect(measured.rate == 24_000 && measured.channels == 1)
        #expect(measured.frames == expected.frames)
        #expect(measured.markerCount == 1 && expected.format.cues.first?.frame == 6_000)
        #expect(measured.loudness != nil && report.status == "Needs review")
        #expect(report.findings.count == 1 && report.findings[0].message.contains("dBTP"))
        let frame = try #require(report.flaggedFrame)
        #expect(abs(frame - 12_000) < 4)
        #expect(report.sourceFrame == range.lowerBound + frame * 2)
        let audition = try await report.flaggedAudio()
        let decoded = try AudioFiles.read(output.url)
        #expect(audition.frameCount == decoded.frameCount)
        #expect(audition.interleaved(0..<audition.frameCount) == decoded.interleaved(0..<decoded.frameCount))
    }

    @Test func replacedOutputReportsAReadFailureAndIsNotAuditioned() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip(samples: [[0.8, -0.8]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<2, [0]), scope: .sound, documentName: "Sound",
                                  pattern: "{project_name}", settings: [.init(encoding: .wave)])
        let url = folder.appending(path: "Sound.wav")
        let output = try await ExportWriter.writeSingle(plan, to: url)
        let expected = try #require(output.verification)
        let report = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expected,
                                                             specification: .init(maximumTruePeak: -20))
        try #require(report.flaggedFrame != nil)
        try Data("replacement".utf8).write(to: url, options: .atomic)
        let replaced = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expected, specification: .init())
        #expect(replaced.reading == nil)
        #expect(replaced.findings.first?.message.contains("file changed") == true)
        await #expect(throws: ToolFailure.self) { try await report.flaggedAudio() }
    }

    @Test func knownUnmeasurableLoudnessIsHeldForReviewAndDoesNotBlockExport() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip.silence(frames: 4096, sampleRate: 48_000, channels: 1)
        let plan = try ExportPlan(source: .waveform(clip, 0..<0, [0]), scope: .sound, documentName: "Silence",
                                  pattern: "{project_name}", settings: [.init(encoding: .flac)])
        let url = folder.appending(path: "Silence.flac")
        let output = try await ExportWriter.writeSingle(plan, to: url)
        let expected = try #require(output.verification)
        let report = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expected,
                                                             specification: .init(loudnessTarget: -16, maximumTruePeak: -1))
        #expect(report.reading?.loudness == nil)
        #expect(report.reading?.truePeak?.amplitude == 0)
        #expect(report.findings.count == 1 && report.findings[0].message.contains("could not be measured"))
        #expect(report.status == "Needs review" && report.flaggedFrame == nil)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func rawMarkersOutsideTheFileAreReportedEvenIfTheEditorWouldDiscardThem() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip(samples: [[0.25, 0, 0]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<0, [0]), scope: .sound, documentName: "Sound",
                                  pattern: "{project_name}", settings: [.init(encoding: .wave)])
        let url = folder.appending(path: "Sound.wav")
        let written = try AudioFiles.write(clip, to: url, encoding: .wave, beforePublishing: { staged in
            try ContainerMarkers.append(to: staged, wave: true, frameCount: 3, cues: [.init(frame: 25, name: "Invalid")], tags: [:])
        })
        #expect(try AudioFiles.read(url).cuePoints.isEmpty)
        let item = try #require(plan.items.first)
        let expectation = DeliveryVerification.Expectation(format: written, encoding: .wave,
                                                            source: .init(plan: plan, item: item, renderedFrames: clip.frameCount),
                                                            includesMarkers: true)
        let report = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expectation, specification: .init())
        #expect(report.reading?.markerCount == 1)
        #expect(report.findings.first?.message.contains("frame 25") == true)
        #expect(report.flaggedFrame == nil)
    }

    @Test(arguments: AudioEncoding.allCases)
    func normalCodecExportsReportTheirDecodedFrameCountAndRate(encoding: AudioEncoding) async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let signal = (0..<22_283).map { frame in Float(sin(Double(frame) * 0.13) * 0.06) }
        var clip = try AudioClip(samples: [signal], sampleRate: 44_100)
        clip.cuePoints = [.init(frame: 12_000, name: "Part")]
        let plan = try ExportPlan(source: .waveform(clip, 0..<0, [0]), scope: .sound, documentName: "Voice",
                                  pattern: "{project_name}", settings: [.init(encoding: encoding)])
        let url = folder.appending(path: "Voice").appendingPathExtension(encoding.fileExtension)
        let output = try await ExportWriter.writeSingle(plan, to: url)
        let expected = try #require(output.verification)
        let report = try await DeliveryVerification.inspect(url, accessURL: folder, expectation: expected, specification: .init())
        let reading = try #require(report.reading)
        #expect(reading.rate == (encoding == .opus ? 48_000 : 44_100))
        #expect(reading.frames > 0 && reading.channels == 1)
        #expect(report.findings.isEmpty, "\(encoding.rawValue): \(reading.frames) decoded, \(expected.frames) expected")
    }

    @Test func savedDeliverySpecificationsAreOnlyUsedForTheirOwnEncoder() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let required = DeliverySpecification(sampleRate: 48_000, channels: 2, loudnessTarget: -16,
                                             loudnessTolerance: 0.5, maximumTruePeak: -1)
        required.save(for: .aac, in: defaults)
        #expect(DeliverySpecification.saved(for: .aac, in: defaults) == required)
        #expect(DeliverySpecification.saved(for: .alac, in: defaults) == DeliverySpecification())
    }
}
