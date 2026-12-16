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

extension PlaybackQueueTests {
    /// Rendering faster than wall time must not turn host scheduling into an
    /// artificial underrun. Keep at least one block queued ahead of the
    /// request so the player can prime its next buffer before crossing a join.
    private func waitForFrames(_ end: Int, in queue: PlaybackQueue) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while queue.scheduled.load(ordering: .acquiring) < end {
            try Task.checkCancellation()
            guard !queue.failed.load(ordering: .acquiring), ContinuousClock.now < deadline else {
                throw AudioEditError.unreadableAudio
            }
            await Task.yield()
        }
    }

    /// Use AVAudioEngine's manual renderer so the real player returns
    /// buffers through its completion callback without opening an output.
    private func graph() throws -> (AVAudioEngine, PlaybackQueue, AVAudioFormat) {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        engine.attach(player)
        try engine.connectForProcessing(player, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        return (engine, PlaybackQueue(player: player), format)
    }

    @Test func overdubBackingRecyclesAllSlotsWithoutSkippingOrRepeatingAudio() async throws {
        let (engine, queue, format) = try graph()
        defer { queue.stop(); engine.stop() }
        // An odd start and final buffer make a one-frame error observable
        // even if it occurs exactly at the end of a 4096-frame producer block.
        let start = 127, count = 48_000 * 10 + 17
        let channel = (0..<(start + count)).map { Float(($0 % 8191) - 4095) / 8192 }
        let clip = try AudioClip(samples: [channel, channel.map { -$0 }], sampleRate: 48_000)
        try await MonitorAudioSource.clip(clip).prime(queue, format: format, from: start)
        try engine.start()
        try #require(queue.startIfNeeded())
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 997))
        for frame in stride(from: 0, to: count, by: 997) {
            let n = min(997, count - frame)
            try await waitForFrames(min(count, frame + n + 4096), in: queue)
            try #require(try engine.renderOffline(UInt32(n), to: output) == .success)
            try #require(Int(output.frameLength) == n)
            let planes = try #require(output.floatChannelData)
            for i in 0..<n {
                let sample = channel[start + frame + i]
                guard planes[0][i] == sample && planes[1][i] == -sample else {
                    Issue.record("Backing frame \(frame + i) was \(planes[0][i]), \(planes[1][i]), expected \(sample), \(-sample).")
                    return
                }
            }
        }
        #expect(queue.scheduled.load(ordering: .acquiring) == count)
        #expect(queue.failed.load(ordering: .acquiring) == false)
    }

    @Test func loopHasOneLeadInAndNoGapAtTheEndOfEachPass() async throws {
        let (engine, queue, format) = try graph()
        defer { queue.stop(); engine.stop() }
        let period = 251, lead = 13
        let samples = (0..<(period + lead)).map { Float($0 - 120) / 512 }
        let clip = try AudioClip(samples: [samples, samples], sampleRate: 48_000)
        let asset = UUID()
        let track = TimelineTrack(name: "Loop", regions: [
            .init(asset: asset, name: "Source", start: 0, source: 0..<clip.frameCount)
        ])
        let source = try await TimelinePlaybackSource.prepare(.init(tracks: [track], assets: [asset: clip]))
        let sequence = try PlaybackSequence.repeating([lead..<clip.frameCount], count: 0, pauseFrames: 0, intro: 0..<lead)
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            queue.feed(format: format, blockSize: 1024, total: sequence.streamLength, frame: 0, direction: 1,
                       sequence: true, startAutomatically: false, ready: { ready.resume(with: $0) }) { buffer, _, offset in
                try source.fill(buffer, sequence: sequence, offset: offset)
            }
        }
        try engine.start()
        try #require(queue.startIfNeeded())
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 503))
        // Cross a thousand loop points, slot boundaries and render quanta.
        var cursor = 0
        while cursor < lead + 1000 * period {
            try await waitForFrames(cursor + 503 + 1024, in: queue)
            try #require(try engine.renderOffline(503, to: output) == .success)
            try #require(output.frameLength == 503)
            let planes = try #require(output.floatChannelData)
            for i in 0..<503 {
                let position = cursor + i
                let sourceFrame = position < lead ? position : lead + (position - lead) % period
                let expected = samples[sourceFrame]
                guard planes[0][i] == expected && planes[1][i] == expected else {
                    Issue.record("Loop frame \(position) was \(planes[0][i]), \(planes[1][i]), expected \(expected) on both.")
                    return
                }
            }
            cursor += 503
        }
    }

    @Test func playbackPreparationRejectsAnIncompatibleBackingLayout() async throws {
        let (engine, queue, format) = try graph()
        defer { queue.stop(); engine.stop() }
        let mono = try AudioClip.silence(frames: 300, sampleRate: 48_000, channels: 1)
        await #expect(throws: AudioEditError.self) {
            try await MonitorAudioSource.clip(mono).prime(queue, format: format, from: 0)
        }
        #expect(queue.scheduled.load(ordering: .acquiring) == 0)
    }

    @Test func reversePlaybackDoesNotReadBeyondTheActualEndOfAShortBlock() async throws {
        let (engine, queue, format) = try graph()
        defer { queue.stop(); engine.stop() }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            queue.feed(format: format, blockSize: 5, total: 5, frame: 5, direction: -1,
                       sequence: false, startAutomatically: false, ready: { ready.resume(with: $0) }) { buffer, _, _ in
                guard let data = buffer.floatChannelData else { return false }
                // The last two frames in a recycled slot belong to an older
                // block and must never leak into this shorter final read.
                for side in 0..<2 {
                    data[side].update(repeating: 0.75, count: 5)
                    for index in 0..<3 { data[side][index] = Float(index + 1) / 8 }
                }
                buffer.frameLength = 3
                return true
            }
        }
        #expect(queue.finishedAt.load(ordering: .acquiring) == 3)
        try engine.start()
        try #require(queue.startIfNeeded())
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3))
        try #require(try engine.renderOffline(3, to: output) == .success)
        try #require(output.frameLength == 3)
        let planes = try #require(output.floatChannelData)
        for side in 0..<2 {
            #expect(Array(UnsafeBufferPointer(start: planes[side], count: 3)) == [0.375, 0.25, 0.125])
        }
    }

    @Test func invalidReverseRangeFailsBeforePreparingAnyAudio() async throws {
        let (engine, queue, format) = try graph()
        defer { queue.stop(); engine.stop() }
        await #expect(throws: AudioEditError.self) {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                queue.feed(format: format, blockSize: 512, total: 12, frame: 11, direction: -1,
                           sequence: false, startAutomatically: false, ready: { ready.resume(with: $0) }) { _, _, _ in
                    Issue.record("The source should not receive a negative range.")
                    return false
                }
            }
        }
        #expect(queue.failed.load(ordering: .acquiring) == true)
        #expect(queue.message.withLock { $0 } != nil)
        #expect(queue.scheduled.load(ordering: .acquiring) == 0)
    }
}
