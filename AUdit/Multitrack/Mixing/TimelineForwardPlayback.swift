import Accelerate
import AVFAudio
import Synchronization

/// A forward pass keeps each processor's history in its own offline graph. The
/// transport reads this graph on its producer queue, outside the device callback.
final class TimelineForwardPlayback: Sendable {
    typealias Levels = TimelinePlaybackSource.Levels
    private let state: Mutex<State>
    private let meters: MeterHistory?
    private let cancelled: Atomic<Bool>
    private let workers: [VSTOfflineCancellation]

    private init(_ state: sending State, meters: MeterHistory?, workers: [VSTOfflineCancellation]) {
        self.workers = workers
        self.state = Mutex(state)
        self.meters = meters
        cancelled = Atomic(false)
    }

    @concurrent static func prepare(_ project: TimelineProject, metering: Bool = true, profiles: TimelineMeterProfiles = .init()) async throws -> TimelineForwardPlayback? {
        // Automation and bus summing must use the same absolute frame
        // clock on both sides of a seek, including stateful insert tails.
        guard !project.automatedMix else { return nil }
        let tracks = project.audibleTracks
        let inserts = (tracks.flatMap(\.inserts) + project.masterInserts).filter { !$0.bypassed }
        // | tracks.contains(where: { $0.depth > 0 })|Allocate the stateful forward renderer only
        // when inserts or depth processing need history across blocks.
        guard !inserts.isEmpty || tracks.contains(where: { $0.depth > 0 }) else { return nil }
        try project.validate()
        let meters = metering ? MeterHistory(rate: project.sampleRate, profiles: profiles, tracks: tracks.map(\.id)) : nil
        var streams: [TrackStream] = []
        var workers: [VSTOfflineCancellation] = []
        for track in tracks {
            try Task.checkCancellation()
            let regions = TimelineRegionIndex(track.regions)
            let end = track.regions.map(\.end).max() ?? 0
            var next = 0
            var source: Reader = { count in
                let stop = next + min(count, end - next)
                defer { next = stop }
                return try TimelineMixer.renderTrack(track, in: project, within: next..<stop, regions: regions.overlapping(next..<stop))
            }
            if end > 0 {
                source = try await PluginRenderer.reader(for: track.inserts, owner: track.name, source: source, rate: project.sampleRate, channels: 2, includeTails: true, workers: &workers)
                if track.depth > 0 {
                    let depth = DepthReader(source, distance: track.depth, rate: project.sampleRate)
                    source = depth.read
                }
            }
            streams.append(TrackStream(id: track.id, pan: TrackPan(gainDB: track.gainDB, pan: track.pan, stereo: track.usesStereoPan),
                                       read: source))
        }
        let mix = MixReader(tracks: streams, gain: Float(pow(10, project.masterGainDB / 20)), duration: project.duration, meters: meters)
        let master = try await PluginRenderer.reader(for: project.masterInserts, owner: "Master", source: mix.read, rate: project.sampleRate, channels: 2, includeTails: true, workers: &workers)
        // Retain worker ownership for the life of the renderer so the processing states remain
        // available across reads.
        return TimelineForwardPlayback(State(read: master), meters: meters, workers: workers)
    }

    func cachedLevels(at frame: Int) -> Levels { meters?.values(at: frame) ?? Levels() }

    func cancel() {
        cancelled.store(true, ordering: .releasing)
        for worker in workers { worker.cancel() }
        // Releasing the offline graphs stops their engines and may communicate
        // with hosted plug-ins. Keep that work off the document's main actor.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            state.withLock { $0.read = { _ in [[], []] } }
        }
    }

    /// A short buffer signals a measured end-of-stream to the transport. Seek
    /// through preceding blocks to reconstruct filters and plug-in delay lines.
    func fill(_ buffer: AVAudioPCMBuffer, within range: Range<Int>) throws -> Bool {
        guard !buffer.format.isInterleaved, buffer.format.channelCount == 2,
              Int(buffer.frameLength) == range.count, let planes = buffer.floatChannelData else { return false }
        return try state.withLock { state in
            guard state.position <= range.lowerBound else { return false }
            var written = 0
            while state.position < range.upperBound {
                if cancelled.load(ordering: .acquiring) { throw CancellationError() }
                // A forward seek still runs earlier input through the graph to warm its history.
                // Deliver only frames at or after the requested start.
                let skipping = state.position < range.lowerBound
                let count = min(4096, (skipping ? range.lowerBound : range.upperBound) - state.position)
                let audio = try state.read(count)
                let received = audio[0].count
                guard received <= count, audio[1].count == received else { throw AudioEditError.invalidFormat }
                // A seek still has to prime the loudness and RMS windows.
                if received > 0 { meters?.addMaster(audio, at: state.position) }
                if !skipping && received > 0 {
                    for side in 0..<2 {
                        audio[side].withUnsafeBufferPointer { planes[side].advanced(by: written).update(from: $0.baseAddress!, count: received) }
                    }
                    written += received
                }
                state.position += received
                if received < count { break }
            }
            buffer.frameLength = UInt32(written)
            return true
        }
    }

    /// Materialise only the requested output. The graph runs the necessary input
    /// history into bounded buffers, and appends each finished output block once.
    @concurrent func render(at rate: Double, within range: Range<Int>?, allowShortRead: Bool = false) async throws -> AudioClip {
        let blockSize = 4096
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(blockSize)),
              let planes = buffer.floatChannelData else { throw AudioEditError.invalidFormat }
        return try await withTaskCancellationHandler {
            let output = try AudioSpool(sampleRate: rate, channels: 2)
            var packed = [Double](repeating: 0, count: blockSize * 2)
            var frame = range?.lowerBound ?? 0
            let end = range?.upperBound ?? Int.max
            while frame < end {
                try Task.checkCancellation()
                let count = min(blockSize, end - frame)
                buffer.frameLength = UInt32(count)
                guard try fill(buffer, within: frame..<(frame + count)) else { throw AudioEditError.unreadableAudio }
                let n = Int(buffer.frameLength)
                if n > 0 {
                    try packed.withUnsafeMutableBufferPointer { storage in
                        let dest = storage.baseAddress!
                        for side in 0..<2 { vDSP_vspdp(planes[side], 1, dest + side, 2, vDSP_Length(n)) }
                        try output.append(UnsafeRawBufferPointer(start: dest, count: n * 2 * MemoryLayout<Double>.stride))
                    }
                    frame += n
                }
                // The read length carries measured end-of-stream to render callers. A bounded
                // request ordinarily needs the complete range, while an unbounded render can stop
                // at the first short read.
                if n < count {
                    if range != nil, !allowShortRead { throw TimelineFailure.invalid("An effect shortened the requested mix.") }
                    break
                }
            }
            return try output.finish()
        } onCancel: { cancel() }
    }

    @concurrent func levels(at frame: Int, in project: TimelineProject) async throws -> Levels {
        let stride = max(1, Int(project.sampleRate / 20))
        let start = frame - frame % stride
        let count = min(stride, project.duration - start)
        guard count > 0, let format = AVAudioFormat(standardFormatWithSampleRate: project.sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count)) else { return Levels() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            buffer.frameLength = UInt32(count)
            guard try fill(buffer, within: start..<(start + count)) else { throw AudioEditError.unreadableAudio }
            return cachedLevels(at: frame)
        } onCancel: { cancel() }
    }

    private typealias Reader = (_ maximumFrames: Int) throws -> [[Float]]
    private struct State {
        var position = 0
        var read: Reader
    }

    private struct TrackStream {
        let id: UUID
        let pan: TrackPan
        let read: Reader
    }

    private final class MixReader {
        let tracks: [TrackStream]
        let gain: Float
        let duration: Int
        let meters: MeterHistory?
        var frame = 0

        init(tracks: [TrackStream], gain: Float, duration: Int, meters: MeterHistory?) {
            self.tracks = tracks; self.gain = gain; self.duration = duration; self.meters = meters
        }

        func read(_ count: Int) throws -> [[Float]] {
            var sum = Array(repeating: [Float](repeating: 0, count: count), count: 2)
            // Keep streaming timeline silence through the project duration. Track tails may extend
            // a block beyond that point.
            var length = max(0, min(count, duration - frame))
            for track in tracks {
                let input = try track.read(count)
                guard !input[0].isEmpty else { continue }
                length = max(length, input[0].count)
                if let meters {
                    track.pan.mix(input, into: &sum) { side, values in meters.addTrack(track.id, side: side, channel: values, at: self.frame) }
                } else { track.pan.mix(input, into: &sum) }
            }
            for side in 0..<2 {
                if length < count { sum[side].removeLast(count - length) }
                if gain != 1, length > 0 {
                    var scale = gain
                    sum[side].withUnsafeMutableBufferPointer { vDSP_vsmul($0.baseAddress!, 1, &scale, $0.baseAddress!, 1, vDSP_Length(length)) }
                }
            }
            frame += length
            return sum
        }
    }

    private final class DepthReader {
        let source: Reader
        let depth: TrackDepth
        var ended = false
        var tail = PendingAudioSamples(channels: 2)

        init(_ source: @escaping Reader, distance: Double, rate: Double) {
            self.source = source; depth = TrackDepth(distance: distance, rate: rate)
        }
        func read(_ count: Int) throws -> [[Float]] {
            if ended { return tail.take(count) }
            var audio = try source(count)
            let dry = audio[0].count
            if dry < count {
                ended = true
                for side in 0..<2 { audio[side] += repeatElement(0, count: depth.tailFrames) }
            }
            for i in audio[0].indices {
                var l = audio[0][i], r = audio[1][i]
                depth.apply(left: &l, right: &r)
                audio[0][i] = l; audio[1][i] = r
            }
            guard ended else { return audio }
            var keep = audio[0].count
            while keep > dry && max(abs(audio[0][keep - 1]), abs(audio[1][keep - 1])) < 0.0000001 { keep -= 1 }
            tail.append(audio, range: 0..<keep)
            return tail.take(count)
        }
    }

    /// Collect per-channel windows only on the offline producer. Publish
    /// compact bin summaries for the transport's audible clock.
    private final class MeterHistory: Sendable {
        private struct Channel: Hashable, Sendable {
            let track: UUID?
            let side: Int
        }
        private struct Bin: Sendable {
            var channels: [Channel: Float] = [:]
            var overloads: Set<Channel> = []
        }
        private let bins = Mutex<[Int: Bin]>([:])
        private let streams = Mutex<[Channel: MeterStream]>([:])
        private let stride: Int
        private let rate: Double
        private let profiles: TimelineMeterProfiles
        private let silent: [UUID: Float]

        init(rate: Double, profiles: TimelineMeterProfiles, tracks: [UUID]) {
            self.rate = rate
            self.profiles = profiles
            stride = max(1, Int(rate / 20))
            silent = Dictionary(uniqueKeysWithValues: tracks.map { ($0, 0) })
        }

        func addTrack(_ id: UUID, side: Int, channel: [Float], at frame: Int) {
            accumulate(channel, at: frame, channel: Channel(track: id, side: side), profile: profiles.track)
        }

        func addMaster(_ audio: [[Float]], at frame: Int) {
            for side in 0..<2 {
                accumulate(audio[side], at: frame, channel: Channel(track: nil, side: side), profile: profiles.master)
            }
        }

        private func accumulate(_ samples: [Float], at frame: Int, channel: Channel, profile: MeterProfile) {
            var offset = 0
            while offset < samples.count {
                let start = frame + offset, index = start / stride
                let count = min(stride - start % stride, samples.count - offset)
                let part = samples[offset..<(offset + count)]
                let peak = vDSP.maximumMagnitude(part)
                let value = profile.style == .peak ? peak : streams.withLock {
                    $0[channel, default: MeterStream()].append(part, at: start, rate: rate, profile: profile)
                }
                bins.withLock { values in
                    if profile.style == .peak || profile.style == .truePeak {
                        let previous = values[index]?.channels[channel] ?? 0
                        values[index, default: Bin()].channels[channel] = max(value, previous)
                    } else {
                        // The last partial write owns the trailing average.
                        values[index, default: Bin()].channels[channel] = value
                    }
                    if peak >= 1 || (profile.style == .truePeak && value >= 1) {
                        values[index, default: Bin()].overloads.insert(channel)
                    }
                    if values.count > 256 { values = values.filter { $0.key >= index - 192 } }
                }
                offset += count
            }
        }

        func values(at frame: Int) -> Levels {
            let bin = bins.withLock { $0[max(0, frame) / stride] ?? Bin() }
            var result = Levels(tracks: silent)
            for (channel, value) in bin.channels {
                result.set(value, overloaded: bin.overloads.contains(channel), track: channel.track, side: channel.side)
            }
            return result
        }
    }
}
