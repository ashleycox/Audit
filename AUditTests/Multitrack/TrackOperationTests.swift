import AVFAudio
import Testing
@testable import AUdit

struct TrackOperationTests {
    private func project() throws -> TimelineProject {
        var audio = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5], [0.5, 0.375, 0.25, 0.125]], sampleRate: 48_000)
        audio.cuePoints = [.init(frame: 1, name: "Entry"), .init(frame: 4, name: "End")]
        let media = UUID()
        let tracks = ["Voice", "Music", "Room"].map {
            let clip = TimelineRegion(asset: media, name: $0, start: 2, source: 0..<4)
            return TimelineTrack(name: $0, regions: [clip], format: .stereo)
        }
        return TimelineProject(tracks: tracks, assets: [media: audio])
    }

    @Test func conversionUsesMeanAndDuplicatesMonoWithoutChangingSharedMedia() async throws {
        var project = try project()
        // Use a bypassed stereo-side insert so conversion can test parameter scope without loading a plug-in.
        // The mono copy should clear the channel target and keep the original project and shared media
        // unchanged.
        let insert = PluginInsert(descriptor: PluginDescriptor(name: "Archived insert", manufacturer: "Fixture"), channelTarget: .right, bypassed: true)
        project.tracks[0].inserts = [insert]
        let id = project.tracks[0].id
        let original = try #require(project.assets.values.first)
        let mono = try await project.convertTrack(id, to: .mono)
        let monoKey = mono.tracks[0].regions[0].asset
        let monoAudio = try #require(mono.assets[monoKey])
        #expect(monoAudio.channelCount == 1)
        #expect(mono.tracks[0].inserts.first?.channelTarget == nil)
        #expect(project.tracks[0].inserts.first?.channelTarget == .right)
        #expect(monoAudio.cuePoints == original.cuePoints)
        #expect(monoAudio.samples(channel: 0, in: 0..<4) == Array(repeating: 0.3125, count: 4))
        let restored = try await mono.convertTrack(id, to: .stereo)
        let stereo = try #require(restored.assets[restored.tracks[0].regions[0].asset])
        #expect(stereo.channelCount == 2)
        #expect(stereo.samples(channel: 0, in: 0..<4) == stereo.samples(channel: 1, in: 0..<4))
        #expect(restored.assets[restored.tracks[1].regions[0].asset]?.interleaved(0..<4) == original.interleaved(0..<4))
    }

    @Test(arguments: [TrackFormat.mono, .stereo])
    func splitRetainsEachSideAndTimelinePosition(_ format: TrackFormat) async throws {
        var project = try project()
        project.tracks = [project.tracks[0]]
        let source = try await TimelineMixer.render(project)
        let (result, ids) = try await project.splitting(project.tracks[0].id, into: format, unavailable: [])
        #expect(ids.count == 2)
        #expect(result.tracks.map(\.format) == [format, format])
        #expect(source.cueFrames == [3, 6])
        for (side, track) in result.tracks.enumerated() {
            let samples = try await TimelineMixer.render(result.trackMix([track.id], honourAudibility: false))
            #expect(samples.cuePoints == source.cuePoints)
            #expect(samples.samples(channel: side, in: 0..<6) == source.samples(channel: side, in: 0..<6))
            #expect(samples.samples(channel: 1 - side, in: 0..<6) == Array(repeating: 0, count: 6))
        }
    }

    @Test(arguments: [false, true])
    func movedPassageRetainsItsTimelineStartAndOtherTracks(_ ripple: Bool) throws {
        let project = try project()
        let (next, id) = try project.movingPassage(3..<5, from: project.tracks[0].id, closeGap: ripple)
        let new = try #require(next.tracks.first { $0.id == id })
        #expect(new.regions.first?.start == 3)
        #expect(new.regions.first?.source == 1..<3)
        #expect(next.tracks[0].regions.last?.start == (ripple ? 3 : 5))
        #expect(next.tracks[2].regions == project.tracks[1].regions)
        try next.validate()
    }

    @Test func combinedMixAndRestoredSourcesSurviveReopening() async throws {
        var project = try project()
        project.masterGainDB = -8
        project.tracks[2].gainDB = -6
        project.tracks[0].pan = -0.2
        project.tracks[0].depth = 0.3
        project.folders = [TrackFolder(name: "Speech")]
        project.tracks[0].folderID = project.folders[0].id
        project.tracks[0].armed = true
        project.tracks[1].muted = true
        let ids = Set([project.tracks[0].id, project.tracks[2].id])
        let before = try await TimelineMixer.render(project)
        let (combined, id) = try await project.combining(ids, unavailable: [])
        #expect(combined.tracks.count == 2)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(combined, to: url)
        let saved = try TimelineArchive.read(from: url)
        let after = try await TimelineMixer.render(saved)
        #expect(after.cuePoints == before.cuePoints)
        #expect(after.cueFrames == [3, 6])
        #expect(after.interleaved(0..<before.frameCount) == before.interleaved(0..<before.frameCount))
        let (restored, selection) = try saved.restoringSources(of: id)
        #expect(selection == ids)
        #expect(restored.tracks.map(\.id) == project.tracks.map(\.id))
        #expect(restored.tracks[0].armed && restored.tracks[0].folderID == project.folders[0].id)
        #expect(restored.tracks[0].depth == 0.3 && restored.tracks[2].gainDB == -6)
        #expect(restored.tracks[0].regions == project.tracks[0].regions)
    }

    @Test func individualExportsIgnoreAuditionStateAndPreserveExistingFiles() async throws {
        var project = try project()
        project.tracks[0].name = "Same"
        project.tracks[1].name = "Same"
        project.tracks[0].solo = true
        project.tracks[1].muted = true
        project.masterGainDB = -20
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let existing = directory.appending(path: "Same.wav")
        try Data([128]).write(to: existing)
        let files = try await TimelineMixer.exportTracks(Set(project.tracks.prefix(2).map(\.id)), in: project,
                                                         destination: directory, directory: true, codec: .wave, unavailable: [])
        #expect(files.map(\.lastPathComponent) == ["Same 2.wav", "Same 3.wav"])
        #expect(try Data(contentsOf: existing) == Data([128]))
        for name in ["Same 2.wav", "Same 3.wav"] {
            let stem = try AudioFiles.read(directory.appending(path: name))
            #expect(stem.frameCount == 6)
            #expect(stem.samples(channel: 0, in: 0..<6) == [0, 0, 0.125, 0.25, 0.375, 0.5])
        }
    }

    @Test func failedStemPublicationRemovesThePartialBatchAndPreservesExistingFiles() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let existing = directory.appending(path: "Music.wav"), staged = directory.appending(path: "first")
        try Data([1, 2]).write(to: existing)
        try Data([3, 4]).write(to: staged)
        // Stage a valid first stem beside a name collision, then supply a missing second stem. The publisher
        // must remove its partial output and leave the earlier colliding file intact.
        let files = [(staged, "Music"), (directory.appending(path: "missing"), "Voice")]
        #expect(throws: POSIXError.self) { try TimelineMixer.publishStems(files, in: directory, extension: "wav") }
        #expect(try manager.contentsOfDirectory(atPath: directory.path) == ["Music.wav"])
        #expect(try Data(contentsOf: existing) == Data([1, 2]))
    }

    @Test func monoStemKeepsMonoFormatAndPannedStemKeepsStereoPlacement() async throws {
        let source = try project()
        let id = source.tracks[0].id
        var converted = try await source.convertTrack(id, to: .mono)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await TimelineMixer.exportTracks([id], in: converted, destination: url, directory: false, codec: .wave, unavailable: [])
        let mono = try AudioFiles.read(url)
        #expect(mono.channelCount == 1 && mono.cueFrames == [3, 6])
        converted.tracks[0].pan = 1
        try await TimelineMixer.exportTracks([id], in: converted, destination: url, directory: false, codec: .wave, unavailable: [])
        let stereo = try AudioFiles.read(url)
        #expect(stereo.channelCount == 2)
        #expect(stereo.samples(channel: 0, in: 0..<6) == Array(repeating: 0, count: 6))
        #expect(stereo.samples(channel: 1, in: 0..<6) == mono.samples(channel: 0, in: 0..<6))
    }

    @Test func combinedSourcesRestoreNestedFoldersAfterDeletion() async throws {
        var project = try project()
        let root = TrackFolder(name: "Music")
        let child = TrackFolder(name: "Room", parentID: root.id)
        project.folders = [root, child]
        project.tracks[0].folderID = child.id
        let (snapshot, id) = try await project.combining(Set(project.tracks.prefix(2).map(\.id)), unavailable: [])
        var combined = snapshot
        combined.folders = []
        let (restored, _) = try combined.restoringSources(of: id)
        try restored.validate()
        #expect(restored.folders.first { $0.id == child.id }?.parentID == root.id)
        #expect(restored.tracks[0].folderID == child.id)
        var invalid = restored
        invalid.folders[0].parentID = child.id
        #expect(throws: TimelineFailure.self) { try invalid.validate() }
    }

    @Test func plainStereoSplitRetainsDoublePrecisionSamplesAndClipFades() async throws {
        let left = Double(1) / 3, right = -Double(1) / 7
        let samples = [left, right, left * 0.25, right * 0.25, left * 0.5, right * 0.5]
        let audio = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: 3, rate: 48_000, channels: 2)
        let media = UUID()
        let clip = TimelineRegion(asset: media, name: "Original", start: 7, source: 0..<3, fadeIn: 2)
        let source = TimelineTrack(name: "Stereo", regions: [clip], gainDB: -3, format: .stereo)
        let project = TimelineProject(tracks: [source], assets: [media: audio])
        let (separate, _) = try await project.splitting(source.id, into: .mono, unavailable: [])
        for (side, track) in separate.tracks.enumerated() {
            let clip = try #require(track.regions.first)
            #expect(clip.start == 7 && clip.fadeIn == 2 && track.gainDB == -3)
            #expect(separate.assets[clip.asset]?.interleaved(0..<3) == stride(from: side, to: 6, by: 2).map { samples[$0] })
        }
    }

    @Test(arguments: [TrackFormat.mono, .stereo])
    func savingPlainSplitBackToFloat64WavePreservesItsSamples(_ layout: TrackFormat) async throws {
        let samples = [Double(1) / 3, -Double(1) / 7, Double(1) / 9, -Double(1) / 11]
        var audio = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: 2, rate: 48_000, channels: 2)
        audio.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 64, floatingPoint: true,
                                   metadata: [:], channelLayout: nil)
        let project = LayeredSound.project(from: audio, name: "Original")
        let (split, _) = try await project.splitting(project.tracks[0].id, into: layout, unavailable: [])
        let mix = try await LayeredSound.mix(split, source: audio)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try AudioFiles.write(mix, to: url, encoding: .wave)
        #expect(try AudioFiles.read(url).interleaved(0..<2) == samples)
    }

    @Test func oldProjectDecodesItsExistingStereoBalance() async throws {
        var project = try project()
        project.tracks = [project.tracks[0]]
        project.tracks[0].pan = -1
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(project, to: url)
        let manifest = url.appending(path: "Project.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        var tracks = try #require(json["tracks"] as? [[String: Any]])
        tracks[0].removeValue(forKey: "format")
        json["tracks"] = tracks
        json.removeValue(forKey: "folders")
        json["version"] = 1
        try JSONSerialization.data(withJSONObject: json).write(to: manifest)
        let reopened = try TimelineArchive.read(from: url)
        #expect(!reopened.tracks[0].usesStereoPan && reopened.tracks[0].depth == 0 && reopened.folders.isEmpty)
        let output = try await TimelineMixer.render(reopened)
        #expect(output.samples(channel: 0, in: 2..<6) == [0.125, 0.25, 0.375, 0.5])
        #expect(output.samples(channel: 1, in: 2..<6) == [0, 0, 0, 0])
    }
}
