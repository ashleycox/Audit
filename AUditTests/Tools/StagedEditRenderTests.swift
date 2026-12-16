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

extension StagedEditRenderTests {
    @Test func impulseScanSpansBlocksAndRepairsBothChannelsWithoutLosingTheFirstChange() async throws {
        var left = [Float](repeating: 0.05, count: 33000)
        left[16386] = 0.9
        var right = [Float](repeating: -0.1, count: left.count)
        right[16386] = -0.6
        let original = try AudioClip(samples: [left, right], sampleRate: 48000)
        let scan = RepairCentre()
        let input = RepairCentre.Source(clip: original, track: nil, target: nil, offset: 0, extent: 0..<33000,
                                        channels: [0, 1], exclusions: [])
        var proposals = try await scan.scan([input], range: input.extent, revision: UUID())
        try #require(proposals.count == 2)
        #expect(proposals.allSatisfy { !$0.included && $0.range == 16386..<16387 })
        for i in proposals.indices { proposals[i].included = true }
        guard case .waveform(let repaired) = try await StagedEditRender.build(.waveform(original), applying: proposals) else {
            throw AudioEditError.invalidRange
        }
        #expect(repaired.samples(channel: 0, in: 16386..<16387) == [0.05])
        #expect(repaired.samples(channel: 1, in: 16386..<16387) == [-0.1])
        #expect(original.samples(channel: 0, in: 16386..<16387) == [0.9])
    }

    @Test func clippedPeakSurvivesAProjectRepairRoundTripWithTheCorrectOffset() async throws {
        let clip = try AudioClip(samples: [[0, 0, 0.3, 0.85, 1, 1, 0.85, 0.3, 0, 0]], sampleRate: 48000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Voice", start: 10, source: 1..<10)
        let track = TimelineTrack(name: "Speaker", regions: [region], format: .mono)
        let project = TimelineProject(sampleRate: 48000, tracks: [track], assets: [asset: clip])
        let input = RepairCentre.Source(clip: clip, track: track.name,
                                        target: .init(track: track.id, region: region.id, asset: asset),
                                        offset: 9, extent: region.source, channels: [0], exclusions: [])
        let options = RepairCentre(clicks: false)
        let rows = try await options.scan([input], range: 10..<19, revision: UUID())
        let saved = try ProjectEditReview(rows, selected: rows.first?.id)
        let restored = try saved.resolved(in: project, revision: UUID())
        #expect(restored.map(\.range) == [13..<15])
        #expect(restored.first?.operation == "Repair clipping")
    }
}

extension StagedEditRenderTests {
    @Test func removedAudioKeepsTheBusWithoutItsClipsOrTheIndependentBed() async throws {
        let mic = UUID(), background = UUID()
        let voice = try AudioClip(samples: [Array(repeating: 0.25, count: 100)], sampleRate: 8000)
        let bed = try AudioClip(samples: [(0..<100).map { Float($0) / 256 }], sampleRate: 8000)
        var speaker = TimelineTrack(name: "Voice", regions: [.init(asset: mic, name: "Voice", start: 0, source: 0..<100)])
        let bus = TimelineTrack(name: "Dialogue", regions: [.init(asset: background, name: "Intro", start: 0, source: 0..<100)], gainDB: -6)
        speaker.automation = .init(output: bus.id)
        let music = TimelineTrack(name: "Music", regions: [.init(asset: background, name: "Music", start: 0, source: 0..<100)])
        let source = EditComparison.Candidate.project(.init(sampleRate: 8000, tracks: [speaker, music, bus],
                                                           assets: [mic: voice, background: bed]))
        var gain = cut(55..<70, track: speaker.id)
        gain.action = .gain(-12)
        let edits = [cut(4..<14, track: speaker.id), gain]
        let proposed = try await StagedEditRender.build(source, applying: edits)
        let removed = try await StagedEditRender.sequence(original: source, proposed: proposed, edits: edits,
                                                          removed: true, padding: 5, unavailable: [])
        try #require(removed.frameCount == 25)
        let routed = Float(0.25 * pow(10.0, -6.0 / 20.0))
        let difference = routed * (1 - Float(pow(10.0, -12.0 / 20.0)))
        for channel in 0..<2 {
            let cutAudio = removed.samples(channel: channel, in: 0..<10)
            let differenceAudio = removed.samples(channel: channel, in: 10..<25)
            #expect(cutAudio.allSatisfy { abs($0 - routed) < 0.000001 })
            #expect(differenceAudio.allSatisfy { abs($0 - difference) < 0.000001 })
        }
    }
}

extension StagedEditRenderTests {
    @Test func independentRipplesYieldSeparateJoinTimesButDoNotShortenTheOtherChannel() async throws {
        let audio = try AudioClip.silence(frames: 200, sampleRate: 8_000, channels: 2)
        let first = cut(10..<30)
        let later = StagedEdit(findingID: UUID(), title: "Pause", revision: UUID(), range: 80..<100, track: nil,
                               target: "Both channels", channels: [0, 1], clip: nil, action: .cut)
        let proposal = StagedEditProjection([first, later], channelCount: 2)
        #expect(proposal.positions(for: later) == [60: [.channel(0)], 80: [.channel(1)]])
        let source = EditComparison.Candidate.waveform(audio)
        let result = try await StagedEditRender.build(source, applying: [first, later])
        #expect(proposal.waveformLength(200) == result.duration && result.duration == 180)
        let joins = try await StagedEditRender.sequence(original: source, proposed: result, edits: [first, later],
                                                        removed: false, padding: 5, unavailable: [])
        #expect(joins.frameCount == 30)
    }

    @Test func removingAnIsolatedLastRegionCanAlsoRemoveTheGapBeforeIt() async throws {
        let id = UUID()
        let audio = try AudioClip.silence(frames: 100, sampleRate: 8_000, channels: 1)
        let voice = TimelineTrack(name: "Voice", regions: [.init(asset: id, name: "First", start: 0, source: 0..<40),
                                                          .init(asset: id, name: "Last", start: 80, source: 80..<100)])
        let project = TimelineProject(sampleRate: 8_000, tracks: [voice], assets: [id: audio])
        let edits = [cut(70..<100, track: voice.id)]
        let result = try await StagedEditRender.build(.project(project), applying: edits)
        #expect(StagedEditProjection(edits).timelineLength(project) == result.duration && result.duration == 40)
    }
}
