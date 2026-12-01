import Foundation
import Testing
@testable import AUdit

struct HistoryPreviewTests {
    @Test func partialSelectionDefinesABoundedPassageAtBothSampleRates() throws {
        let selected = try AudioClip.silence(frames: 480_000, sampleRate: 48_000, channels: 1)
        let current = try AudioClip.silence(frames: 441_000, sampleRate: 44_100, channels: 1)
        let historical = DocumentUndoHistory.AudioSnapshot.waveform(selected, position: 240_000, selection: 48_000..<456_000)
        let live = DocumentUndoHistory.AudioSnapshot.waveform(current, position: 0, selection: 0..<441_000)
        // Choose the passage in wall-clock seconds from the historical selection. Each version then converts
        // that common passage using its own sample rate.
        let passage = HistoryPreview.defaultPassage(for: historical)
        #expect(passage == 1..<9)
        #expect(HistoryPreview.frameRange(for: historical, passage: passage) == 48_000..<432_000)
        #expect(HistoryPreview.frameRange(for: live, passage: passage) == 44_100..<396_900)
    }

    @Test func shorterVersionDoesNotJumpToADifferentTime() throws {
        let short = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        let snapshot = DocumentUndoHistory.AudioSnapshot.waveform(short, position: 0, selection: 0..<48_000)
        #expect(HistoryPreview.frameRange(for: snapshot, passage: 2..<10).isEmpty)
    }

    @Test func endPlayheadUsesTheLastEightSeconds() throws {
        let clip = try AudioClip.silence(frames: 480_000, sampleRate: 48_000, channels: 1)
        let snapshot = DocumentUndoHistory.AudioSnapshot.waveform(clip, position: 480_000, selection: 0..<480_000)
        #expect(HistoryPreview.defaultPassage(for: snapshot) == 2..<10)
    }

    @Test func waveformPreviewReadsOnlyTheRequestedHistoricalFrames() async throws {
        let clip = try AudioClip(samples: [[0.125, 0.25, -0.5, 0.75], [0.5, 0, 0.5, -0.25]], sampleRate: 48_000)
        let snapshot = DocumentUndoHistory.AudioSnapshot.waveform(clip, position: 1, selection: 1..<3)
        let preview = try await HistoryPreview.render(snapshot, range: 1..<3)
        #expect(preview.frameCount == 2)
        #expect(preview.interleaved(0..<2) == [0.25, 0, -0.5, 0.5])
        #expect(clip.frameCount == 4)
    }

    @Test func projectPreviewUsesTheHistoricalMixAndTimelinePosition() async throws {
        let id = UUID()
        let clip = try AudioClip(samples: [[0.125, 0.25, -0.5]], sampleRate: 48_000)
        let vocal = TimelineTrack(name: "Vocal", regions: [.init(asset: id, name: "Vocal", start: 3, source: 0..<3)])
        let double = TimelineTrack(name: "Double", regions: [.init(asset: id, name: "Double", start: 3, source: 0..<3)], muted: true)
        let project = TimelineProject(tracks: [vocal, double], assets: [id: clip])
        let snapshot = DocumentUndoHistory.AudioSnapshot.timeline(project, position: 0, selection: 0..<6)
        let preview = try await HistoryPreview.render(snapshot, range: 2..<5)
        #expect(preview.frameCount == 3)
        #expect(preview.interleaved(0..<3) == [0, 0, 0.125, 0.125, 0.25, 0.25])
    }

    @Test func projectOverviewShowsTheJoinBetweenAdjacentClips() async throws {
        let id = UUID()
        let clip = try AudioClip.silence(frames: 8, sampleRate: 48_000, channels: 1)
        let left = TimelineRegion(asset: id, name: "First", start: 0, source: 0..<4)
        let right = TimelineRegion(asset: id, name: "Second", start: 4, source: 4..<8)
        let track = TimelineTrack(name: "Voice", regions: [left, right])
        let project = TimelineProject(tracks: [track], assets: [id: clip])
        let overview = try await HistoryPreviewOverview.build(.timeline(project, position: 4, selection: 0..<8))
        guard case let .timeline(lanes) = overview else { Issue.record("Expected a track overview"); return }
        let lane = try #require(lanes.first)
        #expect(lane.map(\.columns) == [0..<192, 192..<384])
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func switchingVersionsKeepsElapsedTimeAcrossSampleRates() async throws {
        let player = SilentPlayback()
        let preview = HistoryPreview(player: player)
        defer { preview.stop() }
        let (starts, completion) = AsyncStream.makeStream(of: Int.self)
        var results = starts.makeAsyncIterator()
        player.didStart = { [weak player] in
            if let player { completion.yield(player.start) }
        }

        let first = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        let second = try AudioClip.silence(frames: 44_100, sampleRate: 44_100, channels: 1)
        let selected = DocumentUndoHistory.AudioSnapshot.waveform(first, position: 0, selection: 0..<48_000)
        let current = DocumentUndoHistory.AudioSnapshot.waveform(second, position: 0, selection: 0..<44_100)
        let passage = 0.0..<1.0

        preview.play(.selected, snapshot: selected, passage: passage, stopDocumentPlayback: {})
        let start = await results.next()
        #expect(start == 0)
        player.elapsedFrames = 4_800

        preview.play(.current, snapshot: current, passage: passage, stopDocumentPlayback: {})
        let resumed = await results.next()
        #expect(resumed == 4_410)
        #expect(preview.side == .current)
        #expect(player.clip.sampleRate == 44_100)
    }
}
