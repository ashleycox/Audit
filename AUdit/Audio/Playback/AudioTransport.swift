import Accelerate
import AVFAudio
import CoreAudio
import Foundation
import Synchronization

@MainActor
protocol PlaybackClock: AnyObject {
    var currentFrame: Int { get }
    var interrupted: Bool { get }
    var isRunning: Bool { get }
    func frame(atHostTime time: UInt64) -> Int
    func stop()
}

protocol WaveformPlayback: PlaybackClock {
    var elapsedFrames: Int { get }
    func start(_ clip: AudioClip, at frame: Int, rate: Double, until boundary: Int, selectedChannels: IndexSet?, sequence: PlaybackSequence?) throws
}

protocol TimelinePlayback: PlaybackClock {
    var interruptionMessage: String? { get }
    func start(sampleRate: Double, channels: Int, at frame: Int, rate: Double, until boundary: Int,
               sequence: PlaybackSequence?, fill: @escaping @Sendable (AVAudioPCMBuffer, Range<Int>, Int) throws -> Bool) throws
}

@MainActor
final class AudioTransport: WaveformPlayback, TimelinePlayback {
    private lazy var engine = AVAudioEngine()
    private var appliedRoute: OutputRouting.Route?
    private let defaults: UserDefaults
    private let monitoring: Bool
    private let usesListeningMode: Bool
    private lazy var listeningMode = ListeningModePreferences(defaults: defaults)

    init(monitoring: Bool = false, defaults: UserDefaults = .standard, usesListeningMode: Bool = true) {
        self.monitoring = monitoring
        self.defaults = defaults
        self.usesListeningMode = usesListeningMode
    }
    private var player: AVAudioPlayerNode?
    var preserveSpeechPitch = false
    private var correction: AVAudioUnitTimePitch?
    private var varispeed: AVAudioUnitVarispeed?
    private var scrub: ScrubGesture.Plan?

    /// Apply feedback gain and speed to one start only. Shared output
    /// balance, normal playback and rendered samples remain unchanged.
    func prepareScrub(_ plan: ScrubGesture.Plan) { scrub = plan }

    func adjustScrub(_ plan: ScrubGesture.Plan, tolerance: Int) -> Bool {
        guard let varispeed, isRunning, plan.continuous, direction == (plan.speed < 0 ? -1 : 1),
              abs(currentFrame - plan.start) <= tolerance else { return false }
        varispeed.rate = Float(abs(plan.speed))
        return true
    }

    /// The player still queues one frame per source frame at the chosen clock
    /// rate. Only the pitch changes downstream. Using the unit's rate control
    /// instead would separate event-time bracket positions from the queue clock.
    nonisolated static func correctionCents(for rate: Double) -> Float {
        guard (0.5...2).contains(rate), rate != 1 else { return 0 }
        return Float(-1200 * log2(rate))
    }
    private var anchor = 0
    private var boundary = 0
    private var direction = 1
    private var sequence: PlaybackSequence?
    private var queue: PlaybackQueue?
    private var live: LiveWaveform?

    /// Translate the sample origin without resetting the player's render time.
    /// The first unscheduled block picks up the new audio.
    func updateWaveform(_ clip: AudioClip, shift: Int, until end: Int, channels: IndexSet?) -> Bool {
        let next = anchor + shift
        guard isRunning, let live, live.replace(.init(audio: clip, anchor: next, end: end, channels: channels)) else { return false }
        anchor = next
        boundary = end
        return true
    }

    var elapsedFrames: Int { elapsedFrame(at: AudioGetCurrentHostTime()) }
    var currentFrame: Int { frame(atHostTime: AudioGetCurrentHostTime()) }

    var interrupted: Bool { player != nil && (queue?.failed.load(ordering: .acquiring) == true || !engine.isRunning) }

    var interruptionMessage: String? { queue?.message.withLock { $0 } }

    var isRunning: Bool {
        guard player != nil, queue?.failed.load(ordering: .acquiring) != true, engine.isRunning else { return false }
        let end = queue?.finishedAt.load(ordering: .acquiring) ?? -1
        return elapsedFrame(at: AudioGetCurrentHostTime()) < (end >= 0 ? end : sequence?.streamLength ?? abs(boundary - anchor))
    }

    /// Translate an input event's host time through the player's render clock and
    /// downstream presentation latency. The bound is the audio actually queued.
    func frame(atHostTime time: UInt64) -> Int {
        let offset = elapsedFrame(at: time)
        // A cut before the audible frame can move the new anchor before
        // zero. An older input event must still resolve to a valid frame.
        return sequence?.segment(at: offset).lowerBound ?? max(0, anchor + direction * offset)
    }

    private func elapsedFrame(at time: UInt64) -> Int {
        guard let player, let nodeTime = player.lastRenderTime, nodeTime.isHostTimeValid,
              let audioTime = player.playerTime(forNodeTime: nodeTime), audioTime.isSampleTimeValid else { return 0 }
        let forward = time >= nodeTime.hostTime
        let delta = forward ? time - nodeTime.hostTime : nodeTime.hostTime - time
        let seconds = AVAudioTime.seconds(forHostTime: delta) * (forward ? 1 : -1)
        let samples = Double(audioTime.sampleTime) + (seconds - player.outputPresentationLatency) * audioTime.sampleRate
        // Bound the latency-adjusted clock by the number of frames accepted by the player.
        // Event-time selection marks stay within the scheduled audio.
        let audible = Int(max(0, min(Double(queue?.scheduled.load(ordering: .acquiring) ?? 0), samples)).rounded(.down))
        return audible
    }

    func start(_ clip: AudioClip, at frame: Int, rate: Double, until boundary: Int, selectedChannels: IndexSet? = nil, sequence: PlaybackSequence? = nil) throws {
        guard rate.isFinite, rate != 0, (0...clip.frameCount).contains(frame), (0...clip.frameCount).contains(boundary),
              (sequence != nil || (rate > 0 ? boundary >= frame : boundary <= frame)) else { throw AudioEditError.invalidRange }
        if let selectedChannels,
           selectedChannels.isEmpty || !IndexSet(integersIn: 0..<clip.channelCount).isSuperset(of: selectedChannels) {
            throw AudioEditError.invalidRange
        }
        if let sequence {
            guard rate > 0, sequence.length > 0, sequence.segment(at: 0).lowerBound == frame,
                  sequence.ranges.last?.upperBound == boundary, sequence.ranges.allSatisfy({ $0.upperBound <= clip.frameCount }) else {
                throw AudioEditError.invalidRange
            }
        }
        if sequence == nil, rate > 0, frame < boundary {
            let stream = LiveWaveform(.init(audio: clip, anchor: frame, end: boundary, channels: selectedChannels))
            try startProducer(sampleRate: clip.sampleRate, channels: clip.channelCount, at: frame, rate: rate,
                              until: boundary, sequence: nil, editable: true) { buffer, _, offset in
                guard let block = stream.read(offset: offset, count: Int(buffer.frameLength)) else {
                    buffer.frameLength = 0
                    return true
                }
                buffer.frameLength = UInt32(block.range.count)
                return Self.fill(buffer, clip: block.audio, range: block.range, selectedChannels: block.channels)
            }
            live = stream
            return
        }
        try start(sampleRate: clip.sampleRate, channels: clip.channelCount, at: frame, rate: rate,
                  until: boundary, sequence: sequence) { buffer, range, offset in
            if let sequence {
                return Self.fill(buffer, clip: clip, sequence: sequence, offset: offset, selectedChannels: selectedChannels)
            }
            return Self.fill(buffer, clip: clip, range: range, selectedChannels: selectedChannels)
        }
    }

    /// The producer owns each buffer until it schedules it. A slot returns to the
    /// producer only when the player reports that its samples have been rendered.
    func start(sampleRate: Double, channels: Int, at frame: Int, rate: Double, until boundary: Int,
               sequence: PlaybackSequence? = nil,
               fill: @escaping @Sendable (AVAudioPCMBuffer, Range<Int>, Int) throws -> Bool) throws {
        try startProducer(sampleRate: sampleRate, channels: channels, at: frame, rate: rate, until: boundary,
                          sequence: sequence, editable: false, fill: fill)
    }

    private func startProducer(sampleRate: Double, channels: Int, at frame: Int, rate: Double, until boundary: Int,
                               sequence: PlaybackSequence?, editable: Bool,
                               fill: @escaping @Sendable (AVAudioPCMBuffer, Range<Int>, Int) throws -> Bool) throws {
        guard sampleRate.isFinite, sampleRate > 0, rate.isFinite, rate != 0,
              let channelCount = UInt32(exactly: channels), channelCount > 0, frame >= 0, boundary >= 0,
              sequence != nil || (rate > 0 ? boundary >= frame : boundary <= frame) else { throw AudioEditError.invalidFormat }
        let audition = scrub
        scrub = nil
        stop()
        self.sequence = sequence
        self.anchor = frame
        self.boundary = boundary
        self.direction = rate < 0 ? -1 : 1
        guard sequence != nil || boundary != frame else { return }
        let clockRate = sampleRate * (audition?.continuous == true ? 1 : abs(rate))
        guard clockRate.isFinite, let format = AVAudioFormat(standardFormatWithSampleRate: clockRate, channels: channelCount) else {
            throw AudioEditError.invalidFormat
        }
        let route = try OutputRouting.route(monitoring: monitoring, defaults: defaults)
        let changed = route != appliedRoute
        if changed, appliedRoute != nil { engine = AVAudioEngine() }
        do {
            try OutputRouting.apply(route, to: engine, selectDevice: changed)
            appliedRoute = route
        } catch {
            engine = AVAudioEngine()
            appliedRoute = nil
            throw error
        }
        guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0 else {
            throw TimelineFailure.invalid("No audio output is available. Connect an output device and try again.")
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        do {
            let cents = preserveSpeechPitch ? Self.correctionCents(for: rate) : 0
            if let audition, audition.continuous {
                let unit = AVAudioUnitVarispeed()
                unit.rate = Float(abs(audition.speed))
                engine.attach(unit)
                varispeed = unit
                try engine.connectForProcessing(player, to: unit, format: format)
                try engine.connectForProcessing(unit, to: engine.mainMixerNode, format: format)
            } else if cents == 0 {
                try engine.connectForProcessing(player, to: engine.mainMixerNode, format: format)
            } else {
                let unit = AVAudioUnitTimePitch()
                unit.pitch = cents
                unit.rate = 1
                engine.attach(unit)
                correction = unit
                try engine.connectForProcessing(player, to: unit, format: format)
                try engine.connectForProcessing(unit, to: engine.mainMixerNode, format: format)
            }
            engine.prepare()
            try engine.start()
        } catch {
            engine.detach(player)
            if let correction { engine.detach(correction); self.correction = nil }
            if let varispeed { engine.detach(varispeed); self.varispeed = nil }
            throw error
        }
        let output = PlaybackOutput.shared
        var actual = route
        actual.device = engine.outputNode.auAudioUnit.deviceID
        output.attach(player, defaults: defaults, route: monitoring || !usesListeningMode ? nil : actual)
        output.refreshChannelMode()
        // Volume and balance are shared. A project can audition a different
        // channel pair or fold-down without changing another window's output.
        let listening = usesListeningMode
            ? (defaults === UserDefaults.standard ? output.channelRouting : listeningMode.routing) : nil
        self.player = player
        let queue = PlaybackQueue(player: player)
        self.queue = queue
        // Keep interactive edits within four short buffers. The live source
        // determines EOF, since pastes and cuts can change it while playing.
        let period = editable ? 0.012 : 0.08
        let blockSize = min(16_384, max(512, Int(min(clockRate * period, 16_384))))
        let total = editable ? Int.max : sequence?.streamLength ?? abs(boundary - frame)
        let direction = self.direction
        queue.feed(format: format, blockSize: blockSize, total: total, frame: frame, direction: direction,
                   sequence: editable || sequence != nil, startAutomatically: true) { buffer, range, offset in
            guard try fill(buffer, range, offset) else { return false }
            if let audition, audition.gain < 1, let planes = buffer.floatChannelData {
                var scale = audition.gain
                for channel in 0..<Int(buffer.format.channelCount) {
                    vDSP_vsmul(planes[channel], 1, &scale, planes[channel], 1, vDSP_Length(buffer.frameLength))
                }
            }
            listening?.mode.apply(to: buffer)
            return true
        }

    }

    private nonisolated static func fill(_ buffer: AVAudioPCMBuffer, clip: AudioClip, sequence: PlaybackSequence,
                                        offset: Int, selectedChannels: IndexSet?) -> Bool {
        let length = Int(buffer.frameLength)
        guard offset >= 0, length > 0, length <= sequence.streamLength - offset else { return false }
        var written = 0
        while written < length {
            let chunk = sequence.chunk(at: offset + written)
            if chunk.silence > 0 {
                let count = min(length - written, chunk.silence)
                guard !buffer.format.isInterleaved, let planes = buffer.floatChannelData else { return false }
                for channel in 0..<Int(buffer.format.channelCount) {
                    planes[channel].advanced(by: written).update(repeating: 0, count: count)
                }
                written += count
                continue
            }
            let segment = chunk.audio
            // A queued audio buffer can straddle a sequence join. Keep filling from successive
            // source ranges until its requested length is reached.
            let count = min(length - written, segment.count)
            guard count > 0, segment.upperBound <= clip.frameCount,
                  fill(buffer, clip: clip, range: segment.lowerBound..<(segment.lowerBound + count),
                       at: written, selectedChannels: selectedChannels) else { return false }
            written += count
        }
        return true
    }

    private nonisolated static func fill(_ buffer: AVAudioPCMBuffer, clip: AudioClip, range: Range<Int>,
                                         at offset: Int = 0, selectedChannels: IndexSet?) -> Bool {
        guard range.lowerBound >= 0, range.upperBound <= clip.frameCount, !range.isEmpty,
              offset >= 0, range.count <= Int(buffer.frameLength) - offset,
              buffer.format.channelCount == clip.channelCount, !buffer.format.isInterleaved,
              let planes = buffer.floatChannelData else { return false }
        for channel in 0..<clip.channelCount {
            let destination = planes[channel].advanced(by: offset)
            // Silence unselected outputs in place and retain the complete channel layout. A left-
            // only audition stays on the left output.
            if selectedChannels?.contains(channel) == false { destination.update(repeating: 0, count: range.count) }
            else { clip.copySamples(channel: channel, in: range, to: destination) }
        }
        return true
    }

    nonisolated static func buffer(clip: AudioClip, sequence: PlaybackSequence, offset: Int, length: Int,
                                   format: AVAudioFormat, selectedChannels: IndexSet?) -> AVAudioPCMBuffer? {
        guard let frames = UInt32(exactly: length), frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        return fill(buffer, clip: clip, sequence: sequence, offset: offset, selectedChannels: selectedChannels) ? buffer : nil
    }

    nonisolated static func buffer(clip: AudioClip, range: Range<Int>, reverse: Bool,
                                   format: AVAudioFormat, selectedChannels: IndexSet? = nil) -> AVAudioPCMBuffer? {
        guard let frames = UInt32(exactly: range.count), frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        guard fill(buffer, clip: clip, range: range, selectedChannels: selectedChannels), let planes = buffer.floatChannelData else { return nil }
        if reverse { for channel in 0..<clip.channelCount { vDSP_vrvrs(planes[channel], 1, vDSP_Length(frames)) } }
        return buffer
    }

    func stop() {
        let last = currentFrame
        queue?.stop()
        queue = nil
        live = nil
        if let player {
            PlaybackOutput.shared.detach(player)
            engine.stop()
            engine.detach(player)
        }
        if let correction { engine.detach(correction); self.correction = nil }
        if let varispeed { engine.detach(varispeed); self.varispeed = nil }
        scrub = nil
        player = nil
        sequence = nil
        anchor = last
        boundary = last
    }

    deinit {
        queue?.stop()
    }
}

final class PlaybackSlot: Sendable {
    let available = Atomic(true)
}

// A late enqueue and stop are serialised. The audio callback only returns
// ownership of its slot and signals the off-device producer.
final class PlaybackQueue: Sendable {
    static let capacity = 4
    private let freeSlots = DispatchSemaphore(value: 0)
    let scheduled = Atomic(0)
    let failed = Atomic(false)
    let finishedAt = Atomic(-1)
    let message = Mutex<String?>(nil)
    private let active = Mutex(true)
    private let player: AVAudioPlayerNode

    init(player: AVAudioPlayerNode) {
        self.player = player
        // Available slots are notifications. Cancellation or a measured EOF can
        // abandon an acquired slot without scheduling a completion for it.
        for _ in 0..<Self.capacity { freeSlots.signal() }
    }

    func feed(format: AVAudioFormat, blockSize: Int, total: Int, frame: Int, direction: Int, sequence: Bool,
              startAutomatically: Bool, ready: (@Sendable (Result<Void, Error>) -> Void)? = nil,
              fill: @escaping @Sendable (AVAudioPCMBuffer, Range<Int>, Int) throws -> Bool) {
        // A dedicated producer may sleep waiting for a completed buffer. The
        // device thread never waits, touches source pages or allocates PCM.
        DispatchQueue(label: "audio.playback.producer", qos: .userInitiated).async { [self] in
            var notified = false
            func notify(_ result: Result<Void, Error>) {
                guard !notified else { return }
                notified = true
                ready?(result)
            }
            func fail(_ error: any Error) {
                // Publish the reason before waking a caller that may inspect
                // the queue immediately on returning from preparation.
                message.withLock { $0 = error.localizedDescription }
                failed.store(true, ordering: .releasing)
                notify(.failure(error))
            }
            defer { notify(.failure(CancellationError())) }
            guard blockSize > 0, total > 0, let capacity = UInt32(exactly: min(blockSize, total)),
                  direction == 1 || direction == -1, frame >= 0,
                  sequence || total <= (direction == 1 ? Int.max - frame : frame),
                  !format.isInterleaved, format.commonFormat == .pcmFormatFloat32 else {
                fail(AudioEditError.invalidFormat)
                return
            }
            var slots: [(buffer: AVAudioPCMBuffer, token: PlaybackSlot)] = []
            for _ in 0..<PlaybackQueue.capacity {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                    fail(AudioEditError.invalidFormat)
                    return
                }
                slots.append((buffer, PlaybackSlot()))
            }
            var submitted = 0
            while submitted < total {
                guard acquire(), let slot = slots.first(where: { $0.token.available.load(ordering: .acquiring) }) else { return }
                slot.token.available.store(false, ordering: .relaxed)
                let count = min(blockSize, total - submitted)
                let range: Range<Int>
                if sequence {
                    range = 0..<count
                } else {
                    let next = frame + direction * submitted
                    let end = next + direction * count
                    range = min(next, end)..<max(next, end)
                }
                let buffer = slot.buffer
                buffer.frameLength = UInt32(count)
                let filled: Int
                do {
                    guard try fill(buffer, range, submitted) else { throw AudioEditError.unreadableAudio }
                    filled = Int(buffer.frameLength)
                    guard filled <= count else { throw AudioEditError.invalidFormat }
                    if direction < 0, filled > 0 {
                        guard let planes = buffer.floatChannelData else { throw AudioEditError.invalidFormat }
                        // A short final read leaves old data at the end of a
                        // recycled slot. Reverse only the freshly filled frames.
                        for channel in 0..<Int(format.channelCount) { vDSP_vrvrs(planes[channel], 1, vDSP_Length(filled)) }
                    }
                } catch {
                    fail(error)
                    return
                }
                if filled > 0 {
                    guard enqueue(buffer, slot: slot.token) else { return }
                    submitted += filled
                }
                if filled < count { finishedAt.store(submitted, ordering: .releasing) }
                // A second block gives the producer time to prepare the next
                // interval when playback begins. Short auditions start immediately.
                if submitted > blockSize || submitted == total || filled < count {
                    if startAutomatically, !startIfNeeded() { return }
                    notify(.success(()))
                }
                if filled < count { return }
            }
        }
    }

    func acquire() -> Bool {
        freeSlots.wait()
        return active.withLock { $0 }
    }

    // Serialize enqueue with stop. The producer can finish filling a slot just as the controller
    // cancels playback.
    func enqueue(_ buffer: AVAudioPCMBuffer, slot: PlaybackSlot) -> Bool {
        active.withLock { active in
            guard active else { return false }
            let free = freeSlots
            player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { _ in
                slot.available.store(true, ordering: .releasing)
                free.signal()
            }
            scheduled.wrappingAdd(Int(buffer.frameLength), ordering: .releasing)
            return true
        }
    }

    func startIfNeeded(at time: AVAudioTime? = nil) -> Bool {
        active.withLock { active in
            guard active else { return false }
            if scheduled.load(ordering: .relaxed) == 0 { return true }
            if !player.isPlaying {
                if #available(macOS 27.0, *) {
                    do { try player.playAudio(at: time) } catch {
                        message.withLock { $0 = error.localizedDescription }
                        failed.store(true, ordering: .releasing)
                        active = false
                        // A primed backing queue may already be waiting for a
                        // completion that cannot arrive after a failed start.
                        freeSlots.signal()
                        return false
                    }
                } else {
                    player.play(at: time)
                }
            }
            return true
        }
    }

    func stop() {
        active.withLock { active in
            guard active else { return }
            active = false
            freeSlots.signal()
            player.stop()
        }
    }
}
