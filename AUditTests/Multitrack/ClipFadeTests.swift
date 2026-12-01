import Foundation
import Testing
@testable import AUdit

struct ClipFadeTests {
    @Test func splitRetainsBothRampsAcrossSaveAndTrim() throws {
        let id = UUID()
        let clip = try AudioClip(samples: [Array(repeating: 1, count: 30)], sampleRate: 48_000)
        let region = TimelineRegion(asset: id, name: "Fades", start: 3, source: 4..<20, fadeIn: 12, fadeOut: 12)
        var track = TimelineTrack(name: "Music", regions: [region])
        var project = TimelineProject(tracks: [track], assets: [id: clip])
        let original = try TimelineMixer.renderTrack(track, in: project, within: 0..<19)
        // Split within the original fade region and keep both clips at their original timeline frames. Re-
        // rendering should preserve the original gain at each frame across the join.
        var right = try #require(region.intersecting(10..<19))
        right.id = UUID()
        let left = try #require(region.intersecting(3..<10))
        track.regions = [left, right]
        project.tracks = [track]
        #expect(try TimelineMixer.renderTrack(track, in: project, within: 0..<19) == original)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(project, to: url)
        let reopened = try TimelineArchive.read(from: url)
        #expect(try TimelineMixer.renderTrack(reopened.tracks[0], in: reopened, within: 0..<19) == original)
        var trimmed = try #require(right.intersecting(11..<15))
        let expected = trimmed
        trimmed.setSource(trimmed.source, fadeIn: trimmed.fadeIn, fadeOut: trimmed.fadeOut)
        #expect(trimmed == expected)
        track.regions = [trimmed]
        #expect(try TimelineMixer.renderTrack(track, in: project, within: 11..<15)[0] == Array(original[0][11..<15]))
        trimmed.setSource(trimmed.source, fadeIn: 2, fadeOut: 0)
        track.regions = [trimmed]
        #expect(try TimelineMixer.renderTrack(track, in: project, within: 11..<15)[0] == [0, 1, 1, 1])
    }

    @Test func earlierProjectClipWithOnlyLengthsRetainsItsOriginalRamp() throws {
        let id = UUID()
        let json = """
        {"id":"\(UUID())","asset":"\(id)","name":"Legacy","start":0,"source":[3,7],"fadeIn":2,"fadeOut":1}
        """
        let region = try JSONDecoder().decode(TimelineRegion.self, from: Data(json.utf8))
        #expect(region.fadeInRange == 3..<5)
        #expect(region.fadeOutRange == 6..<7)
        #expect(region.gainDB == 0)
    }
}
