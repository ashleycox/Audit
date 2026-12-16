import Foundation
import Testing
@testable import AUdit

struct ProjectInterchangeTests {
    private func recording() throws -> TimelineProject {
        let samples = (0..<4096).map { Float(0.5 * sin(Double($0) * 0.1)) }
        var audio = try AudioClip(samples: [samples, samples.map { -$0 }], sampleRate: 48000)
        var settings = EncoderSettings(encoding: .wave)
        settings.broadcastMode = .custom
        settings.broadcastStart = 48000
        audio = try settings.prepare(audio)
        let id = UUID()
        let first = TimelineRegion(asset: id, name: "Music & effects", start: 120, source: 500..<1500, fadeIn: 25, fadeOut: 42)
        let second = TimelineRegion(asset: id, name: "End", start: 1600, source: 1800..<2800)
        var project = TimelineProject(tracks: [.init(name: "Stereo", regions: [first, second])], assets: [id: audio])
        project.projectCues = [.init(frame: 380, name: "Verse")]
        return project
    }

    @Test(arguments: ProjectInterchange.Format.allCases)
    func editableTimelineRoundTrip(_ format: ProjectInterchange.Format) async throws {
        let project = try recording()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try await ProjectInterchange.export(project, to: directory, format: format, render: .clips, handles: 128)
        let list = try await ProjectInterchange.read(file, rate: 48000)
        let loaded = try await list.project(beside: file)
        let track = try #require(loaded.tracks.first)
        #expect(track.name == "Stereo")
        #expect(track.regions.map(\.start) == [120, 1600])
        #expect(loaded.projectCues == project.projectCues)
        let region = try #require(track.regions.first)
        #expect(region.source == 128..<1128)
        #expect(region.fadeIn == 25)
        #expect(region.fadeOut == 42)
        let media = try #require(loaded.assets[region.asset])
        #expect(media.frameCount == 1256)
        #expect(media.sourceFormat?.broadcastReference == 48372)
        let values = media.interleaved(128..<129)
        #expect(values.count == 2)
        #expect(abs(values[0] - 0.5 * sin(50.0)) < 0.000001)
        #expect(abs(values[1] + values[0]) < 0.000001)
    }

    @Test func rejectBrokenCompoundStorage() {
        #expect(throws: (any Error).self) { try CompoundDocument.decode(Data(repeating: 0, count: 512)) }
    }

    @Test func neverReplaceAnEarlierExport() async throws {
        let project = try recording()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try await ProjectInterchange.export(project, to: directory, format: .otio, render: .mix, handles: nil)
        let bytes = try Data(contentsOf: file)
        await #expect(throws: (any Error).self) {
            try await ProjectInterchange.export(project, to: directory, format: .aaf, render: .tracks, handles: nil)
        }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @MainActor @Test func interchangeWindows() throws {
        var project = try recording()
        project.tracks[0].pan = -0.5
        let model = InterchangeWindow(project)
        try inspectEditSheet(InterchangeView(model: model), "export-timeline", 760, 548)
        let importer = InterchangeWindow()
        importer.file = URL(fileURLWithPath: "/audit-demo.otio")
        let item = ExchangeTimeline.Clip(title: "Music", url: URL(fileURLWithPath: "/audit-demo.wav"),
                                         start: 0, source: 0, duration: 48000, available: 48000, channels: 2)
        importer.timeline = ExchangeTimeline(rate: 48000, lanes: [.init(name: "Stereo", clips: [item])],
                                            markers: [.init(frame: 12000, name: "Verse")])
        var review = try MediaReview(#require(importer.timeline))
        review.sources[0].candidates = ["Music", "Rehearsal"].map { folder in
            MediaReview.Candidate(url: URL(filePath: "/" + folder + "/audit-demo.wav"), frames: 48_000,
                                  detail: "48,000 frames · 2 ch · 48,000 Hz")
        }
        importer.reviewMedia = review
        try inspectEditSheet(InterchangeView(model: importer), "import-timeline", 760, 548)
    }
}

extension ProjectInterchangeTests {
    @Test func externalAAFCanUseFreeSectorForAnEmptyAllocationIndex() throws {
        // Reproduce the header spelling used by an independent AAF writer.
        // A zero count makes the marker unambiguous. Keep an actual mini
        // stream in the file so this also checks directory traversal.
        let sample = Data([1, 2, 3])
        let root = CompoundDocument(name: "Root Entry", children: [.init(name: "properties", data: sample)])
        var bytes = try root.encoded()
        bytes.put(UInt32.max, at: 68)
        let decoded = try CompoundDocument.decode(bytes)
        #expect(decoded.children?.first?.data == sample)
    }

    @Test func nonEmptyAllocationIndexMustPointToARealSector() throws {
        let root = CompoundDocument(name: "Root Entry", children: [])
        var bytes = try root.encoded()
        bytes.put(UInt32.max, at: 68)
        bytes.put(UInt32(1), at: 72)
        #expect(throws: (any Error).self) { try CompoundDocument.decode(bytes) }
    }
}

extension ProjectInterchangeTests {
    @MainActor @Test func onlyTrimmedExportsReadTheHandleField() async throws {
        let project = try recording()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = InterchangeWindow(project, defaults: defaults)
        model.editHandles("0.75")
        for bad in ["-1", "nan", "infinity", "", "1e300"] {
            model.editHandles(bad)
            #expect(!model.canExport && model.handleError != nil)
            model.fullSources = true
            #expect(model.canExport && model.handleFrames == nil)
            model.fullSources = false
            for mode in [ProjectInterchange.Render.tracks, .mix] {
                model.render = mode
                #expect(model.handleFrames == nil && model.canExport)
            }
            model.render = .clips
            #expect(model.handleText == bad && model.lastValidHandles == 0.75 && !model.canExport)
        }
        try inspectEditSheet(InterchangeView(model: model), "invalid-handles", 760, 548)
        model.editHandles(String(model.lastValidHandles))
        #expect(model.canExport && model.handleFrames == 36000)
        let prefs = ProjectPreferences(application: defaults, suite: suite)
        var data: Data?
        prefs.changed = { data = $0 }
        prefs.defaults.set(44100, forKey: "exchange.rate")
        prefs.defaults.set("otio", forKey: "exchange.format")
        prefs.defaults.set(0.0, forKey: "exchange.handles")
        prefs.load(data)
        let next = InterchangeWindow(project, defaults: prefs.defaults)
        #expect(next.outputRate == 44100 && next.handleFrames == 0 && next.format == .otio)
        #expect(!next.includeMetadata && !next.fullSources)
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(.init(width: 830, height: 610))
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == "exchange.rate" })
        controller.navigation.show(.files, setting: entry)
        await controller.navigation.revealTask?.value
        try captureQualityWindow(window, name: "settings-interchange", appearance: .aqua)
    }

    @Test func reviewAgreesWithWrittenFilesForTrimmedCompleteAndRenderedAudio() async throws {
        var project = try recording()
        var other = project.tracks[0]
        other.id = UUID()
        other.name = "Private speech"
        other.regions = [.init(asset: other.regions[0].asset, name: "Aside", start: 800, source: 0..<1000)]
        other.muted = true
        project.tracks[0].solo = true
        project.tracks.append(other)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for (render, handles) in [(ProjectInterchange.Render.clips, 100 as Int?), (.clips, nil), (.mix, -1), (.tracks, -1)] {
            let review = ProjectInterchange.review(project, render: render, handles: handles, rate: 44100)
            #expect(review.containsPrivateAudio == (render != .mix))
            #expect(review.lines.contains { $0.contains("Private speech (muted)") })
            let folder = root.appending(path: UUID().uuidString)
            let file = try await ProjectInterchange.export(project, to: folder, format: .otio, render: render, handles: handles, outputRate: 44100)
            let listing = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "Media"), includingPropertiesForKeys: nil)
            #expect(listing.count == review.files)
            for url in listing { #expect(try AudioFiles.read(url).sampleRate == 44100) }
            let timeline = try await ProjectInterchange.read(file, rate: 44100)
            let reopened = try await timeline.project(beside: file)
            #expect(reopened.duration == 2389)
            if render == .clips { #expect(reopened.tracks[0].regions[0].start == 110) }
        }
    }
}

extension ProjectInterchangeTests {
    @Test func ambiguousAndShortMediaKeepIndependentChoicesOnRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ name: String, count: Int, level: Float) throws -> URL {
            let url = root.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AudioFiles.write(AudioClip(samples: [Array(repeating: level, count: count)], sampleRate: 48_000), to: url, encoding: .wave)
            return url
        }
        let file = root.appending(path: "Test.otio")
        let voice = try write("B/Voice.wav", count: 128, level: 0.5)
        _ = try write("A/Voice.wav", count: 128, level: 0.125)
        _ = try write("A/Music.wav", count: 63, level: -0.5)
        let clips = ["Voice", "Music"].enumerated().map { index, name in
            ExchangeTimeline.Clip(title: name, url: root.appending(path: "Previous/" + name + ".wav"),
                                  start: index * 64, source: 0, duration: 64, available: 128, channels: 1)
        }
        let timeline = ExchangeTimeline(rate: 48_000, lanes: [.init(name: "Take", clips: clips, length: 128)])
        var result = try await MediaReview(timeline).checking(beside: file, folder: root)
        #expect(result.unresolved == 2)
        #expect(result.sources[0].candidates.first?.issue?.contains("Too short by 1") == true)
        #expect(result.sources[1].candidates.count == 2)
        await #expect(throws: TimelineFailure.self) { try await timeline.project(beside: file, using: result) }
        result.sources[1].choose(voice)
        let music = try write("C/Bed.wav", count: 128, level: -0.25)
        result = try await result.checking(replacement: (clips[1].url, music))
        result = try await result.checking(folder: root)
        #expect(result.ready)
        let project = try await timeline.project(beside: file, using: result)
        let regions = project.tracks[0].regions
        #expect(project.assets[regions[0].asset]?.interleaved(0..<1) == [0.5])
        #expect(project.assets[regions[1].asset]?.interleaved(0..<1) == [-0.25])
        try FileManager.default.removeItem(at: voice)
        _ = try write("B/Voice.wav", count: 128, level: 0.75)
        await #expect(throws: TimelineFailure.self) { try await timeline.project(beside: file, using: result) }
        let retry = try await result.checking()
        #expect(retry.sources[0].selected?.url == music && retry.sources[1].selected == nil)
        try FileManager.default.removeItem(at: root.appending(path: "A/Voice.wav"))
        let rechecked = try await retry.checking()
        #expect(rechecked.sources[1].selected == nil)
    }

    @Test func restoringRackRequiresDryAudioAndPreservesItsBroadcastClock() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try recording()
        let id = project.tracks[0].regions[0].asset
        let source = try #require(project.assets[id])
        let step = RackStep(processor: .effect(.init(title: WaveEffect.invert.rawValue, values: [:])),
                            ranges: [500..<1500], channels: [1])
        var wet = try await RackPlan(steps: [step]).render(source)
        wet.sourceFormat = source.sourceFormat
        project.assets[id] = wet
        let document = root.appending(path: "Project.auditproject")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try TimelineArchive.write(project, to: document)
        let backup = root.appending(path: "Backup")
        try FileManager.default.moveItem(at: document.appending(path: "Media"), to: backup)
        let incomplete = try TimelineArchive.read(from: document)
        let result = try await MediaReview(incomplete).checking(folder: backup)
        #expect(result.ready)
        let repaired = try await TimelineArchive.relink(result, in: incomplete)
        let restored = try #require(repaired.assets[id])
        #expect(restored.rack?.dry.interleaved(512..<513) == source.interleaved(512..<513))
        #expect(restored.sourceFormat?.broadcastReference == source.sourceFormat?.broadcastReference)
        let matched = try #require(result.sources.first?.selected)
        try FileManager.default.removeItem(at: matched.url.appendingPathExtension("dry.caf"))
        await #expect(throws: TimelineFailure.self) { try await TimelineArchive.relink(result, in: incomplete) }
        let missing = try await result.checking()
        #expect(missing.unresolved == 1)
    }

    @MainActor @Test func relinkSheetListsAllMissingSourcesWithoutEnablingEditing() throws {
        var project = try recording()
        let asset = project.tracks[0].regions[0].asset
        project.assets.removeValue(forKey: asset)
        project.missingMedia[asset] = TimelineMediaRequirement(frames: 4096, channels: 2)
        let session = TimelineSession(speech: EditorSpeech(post: { _, _ in }))
        session.load(project)
        defer { session.close() }
        try inspectEditSheet(RelinkMediaSheet(session: session), "locate-project-media", 760, 490)
        #expect(!session.editingAvailable)
    }
}
