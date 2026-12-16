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
        try inspectEditSheet(InterchangeView(model: model), "export-timeline", 640, 458)
        let importer = InterchangeWindow()
        importer.file = URL(fileURLWithPath: "/audit-demo.otio")
        let item = ExchangeTimeline.Clip(title: "Music", url: URL(fileURLWithPath: "/audit-demo.wav"),
                                         start: 0, source: 0, duration: 48000, available: 48000, channels: 2)
        importer.timeline = ExchangeTimeline(rate: 48000, lanes: [.init(name: "Stereo", clips: [item])],
                                            markers: [.init(frame: 12000, name: "Verse")])
        try inspectEditSheet(InterchangeView(model: importer), "import-timeline", 640, 458)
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
