import Foundation
import Testing
@testable import AUdit

struct BatchSplitPlanTests {
    @Test func aLargeRegularPlanCanBeIndexedWithoutBuildingAllThePieces() throws {
        // A sparse clip with a five-frame remainder keeps the fixture cheap while stressing random access to
        // a huge plan. The first five pieces get the spare frames.
        let count = 100_000_000
        let clip = try AudioClip.silence(frames: count * 2 + 5, sampleRate: 48_000, channels: 1)

        let plan = try BatchSplitPlan.make(.pieceCount(count), clip: clip)

        #expect(plan.count == count)
        #expect(plan[4] == 12..<15)
        #expect(plan[5] == 15..<17)
        #expect(plan[count - 1] == (clip.frameCount - 2)..<clip.frameCount)
    }

    @Test func savedCuesSplitAtInternalFramesOnly() throws {
        var clip = try AudioClip.silence(frames: 96, sampleRate: 48_000, channels: 1)
        clip.cueFrames = [96, 12, 0, 35, 12]

        let plan = try BatchSplitPlan.make(.cues, silence: .init(searchSeconds: 2), clip: clip)

        #expect(Array(plan) == [0..<12, 12..<35, 35..<96])
    }

    @Test func cuesOnlyAtTheFileEdgesLeaveNoPlan() throws {
        var clip = try AudioClip.silence(frames: 96, sampleRate: 48_000, channels: 1)
        clip.cueFrames = [0, 96]

        #expect(throws: ToolFailure.self) { try BatchSplitPlan.make(.cues, clip: clip) }
    }

    @Test(arguments: [(0.1, 330), (0.029, 300), (Double.greatestFiniteMagnitude, 330)])
    func snappingUsesTheNearestEligibleFrameInsideTheShiftLimit(seconds: Double, cut: Int) throws {
        let clip = try AudioClip(samples: [signal(frames: 600, quiet: [180..<281, 305..<420])], sampleRate: 1_000)

        let plan = try BatchSplitPlan.make(.pieceCount(2), silence: .init(searchSeconds: seconds), clip: clip)

        #expect(Array(plan) == [0..<cut, cut..<600])
    }

    @Test func silenceInOnlyOneChannelKeepsTheOriginalFrame() throws {
        let left = signal(frames: 600, quiet: [344..<412])
        let right = signal(frames: 600, quiet: [])
        let clip = try AudioClip(samples: [left, right], sampleRate: 1_000)

        let plan = try BatchSplitPlan.make(.pieceCount(2), silence: .init(searchSeconds: 2), clip: clip)

        #expect(Array(plan) == [0..<300, 300..<600])
    }

    @Test func aGapShorterThanFiftyMillisecondsKeepsTheOriginalFrame() throws {
        let clip = try AudioClip(samples: [signal(frames: 600, quiet: [344..<393])], sampleRate: 1_000)

        let plan = try BatchSplitPlan.make(.pieceCount(2), silence: .init(searchSeconds: 2), clip: clip)

        #expect(Array(plan) == [0..<300, 300..<600])
    }

    @Test func neighbouringCutsStayDistinctWhenOnlyOneQuietFrameCouldServeBoth() throws {
        let clip = try AudioClip(samples: [signal(frames: 1_200, quiet: [575..<625])], sampleRate: 1_000)

        let plan = try BatchSplitPlan.make(.duration(seconds: 0.4), silence: .init(searchSeconds: 2), clip: clip)

        #expect(Array(plan) == [0..<600, 600..<800, 800..<1_200])
    }

    @Test func manualCutAdjustmentsKeepBothAdjacentPiecesNonempty() throws {
        let clip = try AudioClip.silence(frames: 21, sampleRate: 48_000, channels: 1)
        let plan = try BatchSplitPlan.make(.pieceCount(4), clip: clip)
        #expect(plan.allowedFrames(forCut: 0) == nil)
        #expect(plan.allowedFrames(forCut: 4) == nil)
        #expect(plan.allowedFrames(forCut: 1) == 1...10)

        let moved = try plan.movingCut(1, toFrame: 9)

        #expect(Array(plan) == [0..<6, 6..<11, 11..<16, 16..<21])
        #expect(Array(moved) == [0..<9, 9..<11, 11..<16, 16..<21])
        #expect(moved.allowedFrames(forCut: 2) == 10...15)
        #expect(throws: ToolFailure.self) { try moved.movingCut(2, toFrame: 9) }
        #expect(throws: ToolFailure.self) { try moved.movingCut(2, toFrame: 16) }
    }

    @Test func returningToTheSnappedFrameClearsTheManualAdjustment() throws {
        let clip = try AudioClip(samples: [signal(frames: 600, quiet: [305..<420])], sampleRate: 1_000)
        let snapped = try BatchSplitPlan.make(.pieceCount(2), silence: .init(searchSeconds: 0.1), clip: clip)

        let adjusted = try snapped.movingCut(1, toFrame: 312)
        let restored = try adjusted.movingCut(1, toFrame: 330)

        #expect(!snapped.hasUserAdjustments)
        #expect(adjusted[0].upperBound == 312 && adjusted.hasUserAdjustments)
        #expect(!restored.hasUserAdjustments)
        #expect(restored == snapped)
    }

    private func signal(frames: Int, quiet: [Range<Int>]) -> [Float] {
        var samples = Array(repeating: Float(0.5), count: frames)
        for gap in quiet { samples.replaceSubrange(gap, with: repeatElement(0, count: gap.count)) }
        return samples
    }
}
