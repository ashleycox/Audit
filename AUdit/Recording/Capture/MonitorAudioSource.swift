import AVFAudio
import Foundation

/// Capture prepares the first buffers before opening the input gate. Replenishment
/// runs on the playback producer, independently of both hardware callbacks.
enum MonitorAudioSource: Sendable {
    case clip(AudioClip)
    case timeline(TimelinePlaybackSource)
    case processing(TimelineForwardPlayback, rate: Double)

    @concurrent static func prepare(_ project: TimelineProject) async throws -> Self {
        if let forward = try await TimelineForwardPlayback.prepare(project, metering: false) {
            return .processing(forward, rate: project.sampleRate)
        }
        return .timeline(try await TimelinePlaybackSource.prepare(project))
    }

    var sampleRate: Double {
        switch self {
        case .clip(let clip): clip.sampleRate
        case .timeline(let source): source.project.sampleRate
        case .processing(_, let rate): rate
        }
    }
    var channels: Int { if case .clip(let clip) = self { clip.channelCount } else { 2 } }
    var end: Int {
        switch self {
        case .clip(let clip): clip.frameCount
        case .timeline(let source): source.frameCount
        case .processing: Int.max
        }
    }

    func cancel() {
        if case .processing(let source, _) = self { source.cancel() }
    }

    private func fill(_ buffer: AVAudioPCMBuffer, within range: Range<Int>) throws -> Bool {
        switch self {
        case .clip(let clip):
            guard range.lowerBound >= 0, range.upperBound <= clip.frameCount,
                  range.count == Int(buffer.frameLength), !buffer.format.isInterleaved,
                  buffer.format.channelCount == channels, let data = buffer.floatChannelData else { return false }
            for channel in 0..<channels { clip.copySamples(channel: channel, in: range, to: data[channel]) }
            return true
        case .timeline(let source): return try source.fill(buffer, within: range)
        case .processing(let source, _): return try source.fill(buffer, within: range)
        }
    }

    @concurrent func excerpt(_ range: Range<Int>) async throws -> AudioClip {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= end else { throw AudioEditError.invalidRange }
        if case .processing(let source, let rate) = self { return try await source.render(at: rate, within: range) }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: UInt32(channels)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw AudioEditError.invalidRange }
        return try await withTaskCancellationHandler {
            try AudioClip.make(frames: range.count, sampleRate: sampleRate, channels: channels) { block in
                try Task.checkCancellation()
                guard block.count <= Int(buffer.frameCapacity) else { throw AudioEditError.invalidRange }
                let start = range.lowerBound + block.lowerBound
                buffer.frameLength = UInt32(block.count)
                guard try fill(buffer, within: start..<(start + block.count)), buffer.frameLength == block.count,
                      let data = buffer.floatChannelData else { throw AudioEditError.unreadableAudio }
                return (0..<channels).map { Array(UnsafeBufferPointer(start: data[$0], count: block.count)) }
            }
        } onCancel: { cancel() }
    }

    func prime(_ queue: PlaybackQueue, format: AVAudioFormat, from frame: Int) async throws {
        guard frame >= 0, frame < end else { throw AudioEditError.invalidRange }
        // The producer writes one Float plane per source channel at the
        // source rate. The audio graph handles any later rate conversion.
        guard !format.isInterleaved, format.commonFormat == .pcmFormatFloat32,
              format.sampleRate == sampleRate, format.channelCount == channels else { throw AudioEditError.invalidFormat }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                queue.feed(format: format, blockSize: 4096, total: end - frame, frame: frame, direction: 1, sequence: false,
                           // Prepare playback buffers while keeping the player stopped. The
                           // recording cue scheduler decides when to start them on the host clock.
                           startAutomatically: false, ready: { continuation.resume(with: $0) }) { buffer, range, _ in
                    try self.fill(buffer, within: range)
                }
            }
            try Task.checkCancellation()
        } onCancel: {
            cancel()
            queue.stop()
        }
    }
}
