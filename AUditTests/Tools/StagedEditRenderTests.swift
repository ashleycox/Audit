import Foundation
import Testing
@testable import AUdit

struct StagedEditRenderTests {
    @Test func earlierCutDoesNotChangeCoordinatesOfLaterCut() async throws {
        let audio = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5, 0.625, 0.75]], sampleRate: 8_000)
        // Both cuts use source coordinates. If the first cut shifts the second cut's input frame, the
        // distinct sample values reveal which wrong frame was removed.
        let result = try await StagedEditRender.build(.waveform(audio), applying: [cut(1..<2), cut(4..<5)])
        guard case .waveform(let output) = result else { throw AudioEditError.invalidRange }
        #expect(output.interleaved(0..<4) == [0.125, 0.375, 0.5, 0.75])
        #expect(audio.frameCount == 6)
    }

    @Test func overlappingEditsOnSameTrackAreRejected() {
        let track = UUID()
        let first = cut(0..<20, track: track), second = cut(19..<25, track: track)
        #expect(StagedEdit.conflict(in: [first, second])?.1.id == second.id)
        #expect(StagedEdit.conflict(in: [first, cut(19..<25, track: UUID())]) == nil)
    }

    @Test func roomToneReplacementKeepsDurationMarkersAndOtherChannels() async throws {
        var audio = try AudioClip(samples: [[0.125, 0.25, 0.375, 0.5], [0.625, 0.75, 0.875, 0.9375]], sampleRate: 8_000)
        audio.cuePoints = [.init(frame: 2, name: "Marker")]
        let tone = try AudioClip(samples: [[0.03125, 0.0625]], sampleRate: 8_000)
        let edit = StagedEdit(findingID: UUID(), title: "Cough", revision: UUID(), range: 1..<3, track: nil,
                              target: "Channel 1", channels: [0], clip: nil, action: .roomTone(tone))
        let result = try await StagedEditRender.build(.waveform(audio), applying: [edit])
        guard case .waveform(let output) = result else { throw AudioEditError.invalidRange }

        #expect(output.frameCount == 4)
        #expect(output.interleaved(0..<4) == [0.125, 0.625, 0.03125, 0.75, 0.0625, 0.875, 0.5, 0.9375])
        #expect(output.cuePoints == audio.cuePoints)
    }

    @Test func reducingTheProjectDurationLimitsNamedRangesLikeAnOrdinaryCut() async throws {
        let id = UUID()
        let audio = try AudioClip.silence(frames: 100, sampleRate: 8_000, channels: 1)
        let voice = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "Voice", start: 0, source: 0..<100)])
        let bed = TimelineTrack(name: "Bed", regions: [.init(asset: id, name: "Bed", start: 0, source: 0..<50)])
        var project = TimelineProject(sampleRate: 8_000, tracks: [voice, bed], assets: [id: audio])
        project.namedRanges = [try #require(TimelineNamedRange(name: "Ending", frames: 70..<90))]
        let result = try await StagedEditRender.build(.project(project), applying: [cut(60..<80, track: voice.id)])
        guard case .project(let output) = result else { throw AudioEditError.invalidRange }

        #expect(output.duration == 80)
        #expect(output.namedRanges.map(\.frames) == [70..<80])
    }

    private func cut(_ range: Range<Int>, track: UUID? = nil) -> StagedEdit {
        .init(findingID: UUID(), title: "Repeated take", revision: UUID(), range: range, track: track,
              target: "Voice", channels: [0], clip: nil, action: .cut)
    }
}

extension StagedEditRenderTests {
    @Test func joinSequenceSkipsUnchangedTimeAndUsesOriginalFrameCoordinates() async throws {
        let input = try AudioClip(samples: [(0..<32).map { Float($0) / 32 }], sampleRate: 8_000)
        let entries = [cut(21..<24), cut(4..<7)]
        let source = EditComparison.Candidate.waveform(input)
        let candidate = try await StagedEditRender.build(source, applying: entries)
        let joins = try await StagedEditRender.sequence(original: source, proposed: candidate, edits: entries,
                                                        removed: false, padding: 2, unavailable: [])
        #expect(joins.samples(channel: 0, in: 0..<8) == [2, 3, 7, 8, 19, 20, 24, 25].map { Float($0) / 32 })
        let removed = try await StagedEditRender.sequence(original: source, proposed: candidate, edits: entries,
                                                          removed: true, padding: 2, unavailable: [])
        #expect(removed.samples(channel: 0, in: 0..<6) == [4, 5, 6, 21, 22, 23].map { Float($0) / 32 })
    }

    @Test func linkedCutsPreserveTheMusicBedAndDetectCollisionsOnEitherMic() async throws {
        let id = UUID()
        let audio = try AudioClip.silence(frames: 100, sampleRate: 8_000, channels: 1)
        let tracks = ["Host", "Guest", "Music"].map { TimelineTrack(name: $0, regions: [.init(asset: id, name: $0, start: 0, source: 0..<100)]) }
        var project = TimelineProject(sampleRate: 8_000, tracks: tracks, assets: [id: audio])
        project.projectCues = [.init(frame: 70, name: "Act two")]
        var edit = cut(20..<40, track: tracks[0].id)
        edit.linkedTracks = [tracks[1].id]
        #expect(StagedEdit.conflict(in: [edit, cut(30..<50, track: tracks[1].id)]) != nil)
        let result = try await StagedEditRender.build(.project(project), applying: [edit])
        guard case .project(let output) = result else { throw AudioEditError.invalidRange }
        #expect(output.tracks.map(\.duration) == [80, 80, 100])
        #expect(output.projectCues.first?.frame == 70)
        project.tracks[1].locked = true
        let lockedProject = project
        let linked = edit
        await #expect(throws: TimelineFailure.self) {
            try await StagedEditRender.build(.project(lockedProject), applying: [linked])
        }
    }

    @Test func gainSplitsKeepMediaHandlesAndLeaveBypassedAudioAlone() async throws {
        let asset = UUID()
        let clip = try AudioClip(samples: [Array(repeating: 0.25, count: 100)], sampleRate: 8_000)
        let voice = TimelineTrack(name: "Voice", regions: [.init(asset: asset, name: "Voice", start: 0, source: 0..<100)])
        let project = TimelineProject(sampleRate: 8_000, tracks: [voice], assets: [asset: clip])
        var gain = cut(10..<20, track: voice.id)
        gain.action = .gain(-5)
        let result = try await StagedEditRender.build(.project(project), applying: [gain])
        guard case .project(let output) = result else { throw AudioEditError.invalidRange }
        #expect(output.tracks.first?.regions.map(\.gainDB) == [0, -5, 0])
        #expect(output.tracks.first?.regions.map(\.source) == [0..<10, 10..<20, 20..<100])
        #expect(output.assets.count == 1)
        #expect(output.assets[asset]?.sampleIdentity == clip.sampleIdentity)
    }

    @Test func nudgingRefusesToInvertOrLeaveTheSource() {
        var entry = cut(1..<2)
        let inverted = entry.nudge(start: true, by: 1, limit: 10)
        #expect(!inverted)
        let moved = entry.nudge(start: true, by: -1, limit: 10)
        #expect(moved)
        let pastStart = entry.nudge(start: true, by: -1, limit: 10)
        #expect(!pastStart)
        let pastEnd = entry.nudge(start: false, by: Int.max, limit: 10)
        #expect(!pastEnd)
        #expect(entry.originalRange == 1..<2 && entry.range == 0..<2)
    }
}

extension StagedEditRenderTests {
    @Test func trackMacroPreservesSourceHandlesAcrossGainAndLinkedCut() async throws {
        let asset = UUID()
        let clip = try AudioClip.silence(frames: 100, sampleRate: 8000, channels: 1)
        let tracks = ["Host", "Guest", "Bed"].map { TimelineTrack(name: $0, regions: [.init(asset: asset, name: $0, start: 0, source: 0..<100)]) }
        let project = TimelineProject(sampleRate: 8000, tracks: tracks, assets: [asset: clip])
        let scope = EditMacro.Scope(source: .project(project), selection: 0..<0, tracks: Set(tracks.prefix(2).map(\.id)),
                                    channels: [], revision: UUID(), chains: [:])
        let macro = EditMacro(name: "Dialogue", script: "Range 40 50\nGain -5\nRange 10 20\nCut")
        let result = try await macro.execute(scope)
        guard case .project(let updated) = result.audio else { throw AudioEditError.invalidRange }
        try updated.validate()
        #expect(updated.tracks.map(\.duration) == [90, 90, 100])
        #expect(updated.assets.count == 1)
        for track in updated.tracks.prefix(2) {
            #expect(track.regions.first(where: { $0.gainDB == -5 })?.start == 30)
        }
    }
}
