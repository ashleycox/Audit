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
