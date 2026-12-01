import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct TimelinePluginTests {
    @Test func missingInsertsPreserveSavedStateAndAreIdentifiedAtExport() async throws {
        let effect = PluginDescriptor(name: "Absent effect", manufacturer: "Fixture", type: kAudioUnitType_Effect,
                                      subtype: 0x41443031, vendor: 0x41443032)
        let insert = PluginInsert(descriptor: effect, state: Data([1, 2, 3]), parameters: ["4": 0.25])
        // Include a bypassed copy on the master alongside the active track insert. Missing-plug-in reporting
        // should identify each location and distinguish the insert that blocks export.
        var bypassed = insert
        bypassed.id = UUID()
        bypassed.bypassed = true
        let clip = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let asset = UUID()
        var track = TimelineTrack(name: "Guitar", regions: [.init(asset: asset, name: "Take", start: 0, source: 0..<2)])
        track.inserts = [insert]
        let project = TimelineProject(tracks: [track], assets: [asset: clip], masterInserts: [bypassed])
        let missing = try await PluginCatalog.unavailable(in: project.pluginDescriptors)
        #expect(missing == [effect])
        #expect(project.unavailableInsertNames(missing) == ["Guitar, insert 1, Absent effect", "Master, insert 1, Absent effect (bypassed)"])
        #expect(throws: TimelineFailure.self) { try project.requireExportPlugins(missing) }
        let sound = try await TimelineMixer.render(project.playbackSnapshot(omitting: missing))
        #expect(sound.frameCount == 2)
        #expect(sound.samples(channel: 0, in: 0..<2) == [0.25, 0.5])
        #expect(project.tracks[0].inserts == [insert])
        #expect(project.masterInserts == [bypassed])
        var intentional = project
        intentional.tracks[0].inserts[0].bypassed = true
        try intentional.requireExportPlugins(missing)
        intentional.tracks[0].inserts[0].bypassed = false
        intentional.tracks[0].muted = true
        try intentional.requireExportPlugins(missing)
        intentional.masterInserts[0].bypassed = false
        #expect(intentional.unavailableInsertNames(missing, forExport: true) == ["Master, insert 1, Absent effect"])
    }
}
