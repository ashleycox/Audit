import Foundation
import Testing
@testable import AUdit

struct TimelineTests {
    private func fixture() throws -> TimelineProject {
        let voice = try AudioClip(samples: [[1, 2, 3, 4, 5, 6]], sampleRate: 48_000)
        let music = try AudioClip(samples: [[0.5, 0.5, 0.5, 0.5]], sampleRate: 48_000)
        let id = UUID(), backing = UUID()
        return TimelineProject(tracks: [
            TimelineTrack(name: "Voice", regions: [TimelineRegion(asset: id, name: "Speech", start: 0, source: 0..<6)]),
            TimelineTrack(name: "Music", regions: [TimelineRegion(asset: backing, name: "Bed", start: 2, source: 0..<4)])
        ], assets: [id: voice, backing: music])
    }

    @MainActor @Test func playbackClockUsesCurrentBoundsAfterEditsUndoAndReload() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        defer { session.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        var project = try fixture()
        session.load(project)
        let levels = TimelineMeterLevels(tracks: [project.tracks[0].id: 0.5], master: [0.25, 0.5])
        func tick(_ expected: Int) {
            session.refreshPlayback(at: 10, levels: levels, profiles: .init(), time: 0)
            #expect(session.position == expected)
            #expect(session.duration == expected)
            #expect(session.playbackPeakHold.live.tracks == levels.tracks)
        }
        tick(6)
        try project.delete(1..<4, in: Set(project.tracks.map(\.id)), closeGap: true)
        undo.beginUndoGrouping()
        let accepted = session.commit(project, action: "Delete")
        undo.endUndoGrouping()
        #expect(accepted)
        tick(3)
        undo.undo()
        tick(6)
        session.load(.init())
        #expect(session.duration == 0)
        #expect(session.playbackPeakHold.live.tracks.isEmpty)
    }

    @Test func selectedTrackRippleAndFixedTimeDelete() throws {
        var project = try fixture()
        let original = project
        let voice = project.tracks[0].id
        try project.delete(2..<4, in: [voice], closeGap: true)
        #expect(project.tracks[0].regions.map(\.start) == [0, 2])
        #expect(project.tracks[0].regions.map(\.source) == [0..<2, 4..<6])
        #expect(project.tracks[1].regions == original.tracks[1].regions)
        #expect(try TimelineMixer.renderTrack(project.tracks[0], in: project, within: 0..<6)[0] == [1, 2, 5, 6, 0, 0])
        // Reset to the same project before checking fixed-time deletion. The two policies should retain
        // identical source samples while placing the second portion at different timeline frames.
        project = original
        try project.delete(2..<4, in: [voice], closeGap: false)
        #expect(try TimelineMixer.renderTrack(project.tracks[0], in: project, within: 0..<6)[0] == [1, 2, 0, 0, 5, 6])
    }

    @Test func gapAtEndPreservesDurationAndCanBeClosed() async throws {
        var project = try fixture()
        let ids = Set(project.tracks.map(\.id))
        try project.delete(0..<6, in: ids, closeGap: false)
        #expect(project.duration == 6)
        let silence = try await TimelineMixer.render(project)
        #expect(silence.samples(channel: 0, in: 0..<6) == Array(repeating: 0, count: 6))
        try project.delete(1..<4, in: ids, closeGap: true)
        #expect(project.duration == 3)
    }

    @Test func lockedAllTrackEditIsAtomic() throws {
        var project = try fixture()
        project.tracks[1].locked = true
        let tracks = project.tracks.map(\.regions)
        #expect(throws: TimelineFailure.self) {
            try project.delete(1..<3, in: Set(project.tracks.map(\.id)), closeGap: true)
        }
        #expect(project.tracks.map(\.regions) == tracks)
    }

    @Test func projectPackageRetainsEditsAndAudio() async throws {
        var project = try fixture()
        project.tracks[0].pan = -1
        project.tracks[0].regions[0].fadeIn = 2
        project.tracks[1].input = RecordingRoute(source: .system, firstChannel: 1, channels: 1)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(project, to: folder)
        let reopened = try TimelineArchive.read(from: folder)
        #expect(reopened.tracks[0].regions == project.tracks[0].regions)
        #expect(reopened.tracks[1].input == project.tracks[1].input)
        let mix = try await TimelineMixer.render(reopened)
        #expect(mix.samples(channel: 0, in: 0..<6) == [0, 2, 3.5, 4.5, 5.5, 6.5])
        #expect(mix.samples(channel: 1, in: 0..<6) == [0, 0, 0.5, 0.5, 0.5, 0.5])
    }

    @Test func replacementPreservesPreviousPackageOnFailure() throws {
        let original = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(original, to: folder)
        var replacement = original
        replacement.tracks[0].name = "Edited"
        try TimelineArchive.write(replacement, to: folder)
        #expect(try TimelineArchive.read(from: folder).tracks[0].name == "Edited")
        // Invalidate the staged package by dropping its referenced media. The last successfully written track
        // name should remain readable after the failed replacement.
        replacement.assets.removeAll()
        #expect(throws: (any Error).self) { try TimelineArchive.write(replacement, to: folder) }
        #expect(try TimelineArchive.read(from: folder).tracks[0].name == "Edited")
    }

    @Test func missingSourceCanBeRelinkedWithoutLosingRegionsOrOverwritingThePackage() async throws {
        let project = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(project, to: folder)
        let missing = project.tracks[0].regions[0].asset
        let healthy = project.tracks[1].regions[0].asset
        let media = folder.appending(path: "Media")
        let backup = folder.appending(path: "Recovered.caf")
        try FileManager.default.moveItem(at: media.appending(path: missing.uuidString + ".caf"), to: backup)
        let incomplete = try TimelineArchive.read(from: folder)
        #expect(Set(incomplete.missingMedia.keys) == [missing])
        #expect(throws: TimelineFailure.self) { try TimelineArchive.write(incomplete, to: folder) }
        await #expect(throws: TimelineFailure.self) { try await TimelineMixer.render(incomplete) }
        await #expect(throws: TimelineFailure.self) {
            try await TimelineArchive.relink(missing, in: incomplete, to: media.appending(path: healthy.uuidString + ".caf"))
        }
        let repaired = try await TimelineArchive.relink(missing, in: incomplete, to: backup)
        try TimelineArchive.write(repaired, to: folder)
        let reopened = try TimelineArchive.read(from: folder)
        #expect(reopened.missingMedia.isEmpty)
        #expect(reopened.tracks.map(\.regions) == project.tracks.map(\.regions))
        #expect(reopened.assets[missing]?.samples(channel: 0, in: 0..<6) == [1, 2, 3, 4, 5, 6])
    }

    @MainActor @Test func documentBlocksSavingDamagedMediaUntilRelinkAndThenExportsTheRestoredSamples() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appending(path: "Session.auditproject")
        let backup = folder.appending(path: "Source.caf")
        let mix = folder.appending(path: "Mix.wav")
        let project = try fixture(), id = project.tracks[0].regions[0].asset
        try TimelineArchive.write(project, to: package)
        let damaged = package.appending(path: "Media/" + id.uuidString + ".caf")
        try FileManager.default.copyItem(at: damaged, to: backup)
        try Data([1, 2, 3]).write(to: damaged)
        let document = TimelineDocument()
        defer { document.close() }
        try document.read(from: package, ofType: "com.tbmw.audit.project")
        document.makeWindowControllers()
        let session = try #require(document.session)
        #expect(!document.canSaveProject)
        #expect(session.canPerform(.exportSound))
        #expect(session.canPerform(.setSelection))
        #expect(throws: ToolFailure.self) {
            try ExportPlan(source: .timeline(session.project, session.selectedTracks), scope: .project, documentName: "Session",
                           pattern: "{track_name}", settings: [.init(encoding: .wave)])
        }
        #expect(!session.perform(.play))
        #expect(throws: TimelineFailure.self) { try document.write(to: package, ofType: "com.tbmw.audit.project") }
        #expect(try Data(contentsOf: damaged) == Data([1, 2, 3]))
        session.relink(id, to: backup)
        await session.operation?.value
        #expect(document.canSaveProject)
        #expect(session.canPerform(.exportSound))
        try document.write(to: package, ofType: "com.tbmw.audit.project")
        let reopened = try TimelineArchive.read(from: package)
        #expect(reopened.assets[id]?.samples(channel: 0, in: 0..<6) == [1, 2, 3, 4, 5, 6])
        session.exportMix(to: mix, codec: .wave)
        await session.operation?.value
        #expect(session.errorMessage == nil)
        #expect(try AudioFiles.read(mix).frameCount == 6)
    }

    @Test func muteAndSoloShareTheSameTrackSelectionForMonitoringAndExport() throws {
        var project = try fixture()
        for index in project.tracks.indices {
            project.tracks[index].armed = true
            project.tracks[index].monitorsInput = true
        }
        project.tracks[0].solo = true
        #expect(project.monitoredTracks.map(\.id) == [project.tracks[0].id])
        project.tracks[0].muted = true
        #expect(project.monitoredTracks.isEmpty)
        #expect(project.audibleTracks.isEmpty)
        #expect(project.tracks.filter(\.armed).count == 2)
    }

    @Test func captureChoosesACommonSupportedRate() {
        #expect(CaptureClockLease.commonRate(current: [44_100, 48_000], supported: [[44_100...96_000], [48_000...48_000]], preferred: 96_000) == 48_000)
        #expect(CaptureClockLease.commonRate(current: [44_100, 48_000], supported: [[44_100...44_100], [48_000...48_000]], preferred: 48_000) == nil)
    }

    @MainActor @Test func undoRestoresBothTracksTogether() throws {
        let project = try fixture()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let session = TimelineSession()
        session.load(project)
        session.undoManager = undo
        var changes = 0
        session.onChange = { changes += 1 }
        session.selection = 1..<3
        undo.beginUndoGrouping()
        session.perform(.deleteAllTracks)
        undo.endUndoGrouping()
        #expect(changes == 1)
        #expect(session.project.tracks[1].regions[0].start == 1)
        undo.undo()
        #expect(session.project.tracks.map(\.regions) == project.tracks.map(\.regions))
        #expect(session.selection == 1..<3)
        #expect(changes == 2)
    }
}

extension TimelineTests {
    @Test func projectStoresPictureClockWithoutLinkingAPrivateMoviePath() throws {
        var project = try fixture()
        project.programmeClock = .init(rate: .ntscDrop, origin: 107892, videoOrigin: 108012)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try TimelineArchive.write(project, to: folder)
        let reopened = try TimelineArchive.read(from: folder)
        #expect(reopened.programmeClock == project.programmeClock)
    }
}
