import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct AlbumSequenceTests {
    private func recording() throws -> AudioClip {
        let track = (0..<16000).map { Float(0.1 * sin(Double($0) * 0.16 + sin(Double($0) / 120))) }
        var audio = try AudioClip(samples: [track + [Float](repeating: 0, count: 8000) + track], sampleRate: 8000)
        audio.cuePoints = [.init(frame: 0, name: "Introduction"), .init(frame: 20000, name: "Second movement")]
        return audio
    }

    @Test func detectionPreservesEverySampleAndTheActualGapIsAuditionedOnce() async throws {
        let audio = try recording()
        var draft = AlbumSequence(source: audio, ranges: [])
        draft.tracks = try await draft.detect(threshold: -44, seconds: 0.8)
        try #require(draft.tracks.count == 2)
        let side = try await draft.assemble()
        #expect(side.audio.interleaved(0..<40000) == audio.interleaved(0..<40000))
        draft.tracks.swapAt(0, 1)
        draft.tracks[0].gap = 2400
        let changed = try await draft.assemble()
        let preview = try await changed.transitions(seconds: 0.1)
        #expect(preview.frameCount == 4000)
        #expect(preview.interleaved(800..<3200).allSatisfy { $0 == 0 })
        #expect(changed.audio.cueFrames == [0, draft.tracks[0].range.count + 2400])
        let labels = AlbumExchange.labels(changed)
        let regions = try AlbumExchange.parse(labels, cue: false, frames: changed.audio.frameCount, rate: 8000)
        #expect(regions.map(\.range) == changed.titles.map(\.frames))
        #expect(regions[0].gap == 2400)
    }

    @Test func cueImportRetainsTitlesAndPregapsAndRejectsMultipleMediaFiles() async throws {
        var draft = AlbumSequence(source: try recording(), ranges: [])
        draft.tracks[0].title = "Été"
        draft.tracks[0].gap = 8000
        let side = try await draft.assemble()
        let cue = try #require(AlbumExchange.cue(side))
        let tracks = try AlbumExchange.parse(cue, cue: true, frames: side.audio.frameCount, rate: 8000)
        #expect(tracks[0].title == "Été")
        #expect(abs(tracks[0].gap - 8000) <= 1)
        #expect(throws: ToolFailure.self) {
            _ = try AlbumExchange.parse(cue + cue, cue: true, frames: side.audio.frameCount, rate: 8000)
        }
    }

    @Test func verificationReportAndOriginalTransferTravelWithTheMaster() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = try recording()
        var draft = AlbumSequence(source: audio, ranges: [])
        draft.tracks[0].gain = -6
        draft.tracks[0].gap = 1600
        let delivery = AlbumSequence.Delivery(title: "Album", archive: audio, listening: .aac, separateTracks: true,
                                              specifications: [.wave: .init(maximumTruePeak: -45)])
        let result = try await delivery.write(draft, to: folder)
        #expect(result.warnings > 0)
        let reread = try AudioFiles.read(result.url.appending(path: "Original Transfer.wav"))
        #expect(reread.interleaved(0..<40000) == audio.interleaved(0..<40000))
        let report = try String(contentsOf: result.url.appending(path: "Delivery.txt"), encoding: .utf8)
        #expect(report.contains("dBTP") && report.contains("LUFS") && report.contains("Second movement"))
        let listening = try AudioFiles.read(result.url.appending(path: "Listening Copy.m4a"))
        #expect(listening.frameCount == 41600)
        #expect(listening.cueFrames == [0, 21600])
        await #expect(throws: ToolFailure.self) { _ = try await delivery.write(draft, to: folder) }
    }
}

extension AlbumSequenceTests {
    @Test func speedCompensationRestoresTheNominalPitchAndPreservesTheArchive() async throws {
        let signal = (0..<48000).map { Float(0.33 * sin(Double($0) * 2 * .pi * 1010 / 16000)) }
        let audio = try AudioClip(samples: [signal], sampleRate: 16000)
        var sequence = AlbumSequence(source: audio, ranges: [])
        let measurement = try await sequence.measure(0..<audio.frameCount, reference: 1000, channel: 0)
        #expect(abs(measurement.0 - 1.01) < 0.001)
        sequence.speedRatio = measurement.0
        let side = try await sequence.assemble()
        let output = AlbumSequence(source: side.audio, ranges: [])
        let check = try await output.measure(0..<side.audio.frameCount, reference: 1000, channel: 0)
        #expect(abs(check.0 - 1) < 0.001)
        #expect(sequence.source.frameCount == 48000)
        #expect(abs(side.audio.frameCount - 48480) <= 2)
    }

    @Test func referenceComparisonUsesASharedListeningClockAndKeepsTheDraftGain() async throws {
        let audio = try recording()
        let sequence = AlbumSequence(source: audio, ranges: [])
        let side = try await sequence.assemble()
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let reference = try AudioEffects.gain(audio, decibels: -8)
        try AudioFiles.write(reference, to: url, settings: .init(encoding: .wave, sampleType: .float32))
        let pair = try await side.referencePair(url, index: 1, start: 20000)
        #expect(pair.map(\.frameCount) == [20000, 20000])
        let error = zip(pair[0].interleaved(0..<20000), pair[1].interleaved(0..<20000)).map { abs($0 - $1) }.max() ?? 1
        #expect(error < 0.0001)
        #expect(sequence.tracks[1].gain == 0)
    }

    @MainActor @Test func assemblyControlsFollowTrackOrderAndDisableDuringRendering() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let document = SoundDocument()
        let editor = EditorSession(clip: try recording(), displayName: "audit-demo.wav",
                                   speech: .init(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        document.waveform = editor
        defer { document.close() }
        editor.select(0..<10000)
        let job = ToolWork(), player = SilentPlayback()
        let model = AlbumWorkspace(document: document, job: job, player: .init(player))
        defer { model.close() }
        model.refresh()
        await job.operation?.value
        try #require(model.tracks.count == 2)
        model.title = "Two movements"
        for page in AlbumView.Page.allCases {
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(AlbumView(model: model, page: page)))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(.init(width: 570, height: 552))
            await Task.yield()
            let router = InterfaceShortcuts()
            func control(_ id: String) throws -> InterfaceShortcuts.Action {
                window.contentView?.layoutSubtreeIfNeeded()
                let target = ShortcutTarget(kind: "control", context: AlbumView.scope, name: "album." + id, action: "Activate")
                return try #require(router.controls(in: window).first { $0.target == target })
            }
            let name = "album-" + page.rawValue.lowercased()
            try captureQualityWindow(window, name: name, appearance: .aqua)
            window.setContentSize(.init(width: 640, height: 630))
            try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
            if page == .tracks {
                #expect(try !control("up").enabled)
                try #require(try control("down").perform())
                #expect(model.tracks[0].title == "Second movement")
                try #require(try control("transitions").perform())
                await job.operation?.value
                #expect(player.clip.frameCount == 32000)
                try #require(try control("stop").perform())
            }
            if page == .delivery {
                #expect(try control("save").enabled)
                job.running = true
                await Task.yield()
                #expect(try !control("save").enabled)
                job.running = false
            }
        }
    }
}

extension AlbumSequenceTests {
    @Test func sequenceChecksPredictTheWrittenTrackNamesMetadataAndExactJoins() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        var draft = AlbumSequence(source: try recording(), ranges: [])
        draft.tracks.swapAt(0, 1)
        draft.tracks[0].gap = 800
        draft.tracks[0].filename = "Movement"
        draft.tracks[1].filename = "movement"
        draft.tracks[0].isrc = "GB-ABC-26-00001"
        draft.tracks[1].isrc = "GBABC2600001"
        let destination = SequenceReview.Destination.album(separate: true, listening: .aac)
        let issues = SequenceReview(tracks: draft.tracks, rate: 8_000, destination: destination)
        #expect(!issues.valid && issues.errors.contains("Duplicate ISRC.") && issues.errors.contains("Output name already in use."))
        draft.tracks[1].filename = "Opening"
        draft.tracks[1].isrc = "GBABC2600002"
        let review = SequenceReview(tracks: draft.tracks, rate: 8_000, destination: destination)
        #expect(review.valid && review.entries[1].frames == 20_800..<40_800)
        let excerpt = try review.transition(after: 0, seconds: 0.1)
        #expect(excerpt == 19_200..<21_600)
        let delivery = AlbumSequence.Delivery(title: "Study", archive: nil, listening: .aac, separateTracks: true,
                                              specifications: [:], artist: "Quartet")
        let result = try await delivery.write(draft, to: folder)
        let master = try AudioFiles.read(result.url.appending(path: "Master.wav"))
        #expect(master.frameCount == review.frames)
        #expect(master.interleaved(20_000..<20_800).allSatisfy { $0 == 0 })
        let track = try AudioFiles.read(result.url.appending(path: "Movement.wav"))
        #expect(track.sourceFormat?.fileInformation?.values.text["TITLE"] == ["Second movement"])
        #expect(track.sourceFormat?.fileInformation?.values.text["ARTIST"] == ["Quartet"])
        let chapters = try AudioFiles.read(result.url.appending(path: "Listening Copy.m4a"))
        #expect(chapters.cueFrames == [0, 20_800])
        let cue = try await AlbumExchange.load(result.url.appending(path: "Master.cue"), source: master)
        #expect(cue.map(\.isrc) == ["GBABC2600001", "GBABC2600002"])
    }
}
