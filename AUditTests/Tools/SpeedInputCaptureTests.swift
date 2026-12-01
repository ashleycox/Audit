import Testing
@testable import AUdit

struct SpeedInputCaptureTests {
    @Test func ringSelectsOneChannelAndPreservesOrderAcrossWrap() throws {
        let input = SpeedSampleRing(capacity: 4, channel: 1)
        input.receive([10, 1, 20, 2, 30, 3], 3, 2)
        #expect(try input.drain() == [1, 2, 3])
        // After draining three frames, fill all four slots again to force wraparound. The distinct first
        // input lane must never appear in the captured second lane.
        input.receive([40, 4, 50, 5, 60, 6, 70, 7], 4, 2)
        #expect(try input.drain() == [4, 5, 6, 7])
        #expect(try input.drain().isEmpty)
    }

    @Test func ringRejectsCaptureWithMissingFramesAfterOverflow() throws {
        let input = SpeedSampleRing(capacity: 3, channel: 0)
        input.receive([1, 2, 3], 3, 1)
        input.receive([4], 1, 1)
        #expect(throws: TimelineFailure.self) { try input.drain() }
    }

    @Test func invalidTrackChannelIsRejectedBeforeResolvingSource() async throws {
        let capture = SpeedInputCapture()
        let route = RecordingRoute(source: .application("invalid.au-dit-test-source"), firstChannel: 1, channels: 2)
        do {
            _ = try await capture.run(route: route, channelOffset: 2, duration: 1, onProgress: { _ in })
            Issue.record("The capture accepted an input outside the configured track channel range.")
        } catch TimelineFailure.invalid(let reason) {
            #expect(reason == "Choose an available input channel for the measurement.")
        }
    }
}
