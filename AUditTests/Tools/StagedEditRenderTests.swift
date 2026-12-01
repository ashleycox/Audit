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
