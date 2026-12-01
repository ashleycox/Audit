import AVFAudio
import Testing
@testable import AUdit

struct PlaybackQueueTests {
    @Test func lateProducerAccessAfterDetach() async throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let queue = PlaybackQueue(player: player)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128))
        buffer.frameLength = 128

        queue.stop()
        engine.detach(player)
        // A cancelled feeder can already have passed its loop's cancellation check.
        // Scheduling must not touch the retired player.
        // Detach before delivering the late enqueue so the test exercises the retired-player path without
        // relying on the timing of a real feeder.
        #expect(!queue.enqueue(buffer, slot: PlaybackSlot()))
        queue.stop()
    }

    @Test func stoppingReleasesAProducerWithAllFourBuffersInUse() async throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let queue = PlaybackQueue(player: player)
        for _ in 0..<PlaybackQueue.capacity { #expect(queue.acquire()) }
        let nextSlot = Task.detached { queue.acquire() }
        queue.stop()
        #expect(await nextSlot.value == false)
    }
}
