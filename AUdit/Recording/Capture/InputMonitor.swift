import AVFAudio
import CoreAudio
import Foundation
import Synchronization

/// Single producer (HAL) and single consumer (source-node render thread). Each
/// side publishes its cursor only after finishing all reads/writes for a block.
final class MonitorPipe: @unchecked Sendable {
    let track: UUID
    let monitored: Bool
    let first: Int
    let count: Int
    let peak = Atomic<UInt32>(0)
    let meter: InputMeterTap?
    let dropped = Atomic<Int>(0)
    // Only the render consumer accesses this flag.
    private var hasReceivedAudio = false
    private let capacity = 8192
    private let storage: UnsafeMutablePointer<Float>
    private let readIndex = Atomic<Int>(0)
    private let writeIndex = Atomic<Int>(0)

    init(track: UUID, first: Int, count: Int, monitored: Bool, meter: InputMeterTap? = nil) {
        self.meter = meter
        self.track = track
        self.first = first
        self.count = count
        self.monitored = monitored
        storage = .allocate(capacity: monitored ? capacity * 2 : 1)
    }

    deinit { storage.deallocate() }

    func receive(_ input: UnsafePointer<Float>, frames: Int, inputChannels: Int) {
        // Reject a stale channel map before reading even the first frame.
        // No malformed block may enter the meter or the output ring.
        guard frames > 0, first >= 0, count > 0, inputChannels >= count, first <= inputChannels - count else { return }
        let written = writeIndex.load(ordering: .relaxed)
        let consumed = readIndex.load(ordering: .acquiring)
        let free = max(0, capacity - (written - consumed))
        // Never overwrite a slot still owned by the render consumer. Metering can inspect input
        // even when live monitoring is disabled.
        let toCopy = monitored ? min(free, frames) : 0
        if monitored, toCopy < frames { dropped.wrappingAdd(frames - toCopy, ordering: .relaxed) }
        var maximum: Float = 0
        for frame in 0..<frames {
            let start = frame * inputChannels + first
            var left: Float = 0, right: Float = 0
            for channel in 0..<count {
                let sample = input[start + channel]
                maximum = max(maximum, abs(sample))
                if channel.isMultiple(of: 2) { left += sample } else { right += sample }
            }
            if frame < toCopy {
                let index = ((written + frame) % capacity) * 2
                storage[index] = left / Float((count + 1) / 2)
                storage[index + 1] = count == 1 ? left : right / Float(count / 2)
            }
        }
        if toCopy > 0 { writeIndex.store(written + toCopy, ordering: .releasing) }
        _ = peak.max(maximum.bitPattern, ordering: .relaxed)
        meter?.receive(input + first, frames: frames, stride: inputChannels)
    }

    func supply(_ frames: Int, to list: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let outputs = UnsafeMutableAudioBufferListPointer(list)
        guard outputs.count == 2 else { return kAudioUnitErr_FormatNotSupported }
        // Check both noninterleaved planes before writing either one or
        // advancing the read cursor. A retry must receive the same samples.
        guard frames >= 0 else { return kAudio_ParamError }
        for channel in 0..<2 {
            let output = outputs[channel]
            guard output.mNumberChannels == 1, output.mData != nil,
                  frames <= Int(output.mDataByteSize) / MemoryLayout<Float>.stride else { return kAudio_ParamError }
        }
        let cursor = readIndex.load(ordering: .relaxed)
        let available = min(frames, writeIndex.load(ordering: .acquiring) - cursor)
        // Startup silence is expected while the input starts delivering samples. Count a shortage
        // as a dropout only after the first audio arrives.
        if available < frames, hasReceivedAudio { dropped.wrappingAdd(frames - available, ordering: .relaxed) }
        if available > 0 { hasReceivedAudio = true }
        for channel in 0..<2 {
            guard let pointer = outputs[channel].mData?.assumingMemoryBound(to: Float.self) else { return kAudio_ParamError }
            for frame in 0..<available { pointer[frame] = storage[((cursor + frame) % capacity) * 2 + channel] }
            if available < frames { pointer.advanced(by: available).update(repeating: 0, count: frames - available) }
        }
        readIndex.store(cursor + available, ordering: .releasing)
        return noErr
    }
}

struct RecordingCueTimes {
    let audible: UInt64
    let cue: UInt64
    let backing: UInt64
    let punch: UInt64
    init(now: UInt64, duration: Double, cueLatency: Double, backingLatency: Double) throws {
        guard duration.isFinite, duration > 0, cueLatency.isFinite, cueLatency >= 0,
              backingLatency.isFinite, backingLatency >= 0 else { throw AudioEditError.invalidParameter }
        let leadTime = max(cueLatency, backingLatency) + 0.1
        audible = now + AVAudioTime.hostTime(forSeconds: leadTime)
        punch = audible + AVAudioTime.hostTime(forSeconds: duration)
        cue = audible - AVAudioTime.hostTime(forSeconds: cueLatency)
        backing = punch - AVAudioTime.hostTime(forSeconds: backingLatency)
    }
}

/// The capture actor owns and mutates the engine graph away from either render callback.
final class InputMonitor {
    let engine = AVAudioEngine()
    private(set) var units: [UUID: AVAudioUnit] = [:]
    private(set) var vst: [UUID: LiveVSTBridge] = [:]
    private(set) var savedVST: [UUID: PluginInsert] = [:]

    private var trackLatencyPaths = [[AVAudioUnit]]()
    private var masterLatencyPath = [AVAudioUnit]()
    private var prepared = false

    var outputStopped: Bool {
        prepared && (!engine.isRunning || cueQueue?.failed.load(ordering: .acquiring) == true || backingQueue?.failed.load(ordering: .acquiring) == true)
    }

    /// Tracks run in parallel and the master follows their sum. AUAudioUnit.latency
    /// on a hosted VST includes its buffering and the plug-in's reported delay.
    var pluginLatencyMS: Double? {
        guard !masterLatencyPath.isEmpty || trackLatencyPaths.contains(where: { !$0.isEmpty }) else { return nil }
        func total(_ path: [AVAudioUnit]) -> Double {
            path.reduce(0) { seconds, unit in
                let latency = unit.auAudioUnit.latency
                return seconds + (latency.isFinite ? max(0, latency) : 0)
            }
        }
        return ((trackLatencyPaths.map(total).max() ?? 0) + total(masterLatencyPath)) * 1000
    }
    private var cuePlayer: AVAudioPlayerNode?
    private var cueQueue: PlaybackQueue?
    private var cueDuration = 0.0
    private var backingPlayer: AVAudioPlayerNode?
    private var backingQueue: PlaybackQueue?
    private var backingSource: MonitorAudioSource?
    private var backingStart = 0

    func prepare(_ inputs: [ArmedInput], pipes: [MonitorPipe], rate: Double, mix: MonitorMix = MonitorMix(), cue: AudioClip? = nil,
                 projectDomain: ProjectPreferences.Domain? = nil, liveOutput: OutputRouting.Route? = nil, backingOnly: Bool = false,
                 isolation: isolated (any Actor)? = #isolation) async throws {
        let backing = mix.backingSource ?? mix.backing.map(MonitorAudioSource.clip)
        guard pipes.contains(where: \.monitored) || backing != nil || cue != nil else { return }
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let format = AVAudioFormat(standardFormatWithSampleRate: mix.sampleRate ?? rate, channels: 2) else { throw AudioEditError.invalidFormat }
        if !engine.isInManualRenderingMode {
            let defaults = projectDomain?.open() ?? .standard
            if pipes.contains(where: \.monitored), liveOutput == nil {
                throw TimelineFailure.invalid("Confirm the output before monitoring live inputs.")
            }
            // The user may allow recording without a missing monitor. Only
            // cue and backing audio may use playback in that situation.
            let route = try liveOutput ?? OutputRouting.route(monitoring: !backingOnly, defaults: defaults)
            try OutputRouting.apply(route, to: engine)
        }
        if let cue, cue.frameCount > 0 {
            let source = MonitorAudioSource.clip(cue)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: cue.sampleRate, channels: UInt32(cue.channelCount)) else {
                throw AudioEditError.invalidFormat
            }
            let player = AVAudioPlayerNode()
            engine.attach(player)
            try engine.connectForProcessing(player, to: engine.mainMixerNode, format: format)
            let queue = PlaybackQueue(player: player)
            cueQueue = queue
            cuePlayer = player
            try await source.prime(queue, format: format, from: 0)
            cueDuration = Double(cue.frameCount) / cue.sampleRate
        }
        if !pipes.contains(where: \.monitored), backing == nil {
            engine.prepare()
            prepared = true
            return
        }
        let sum = AVAudioMixerNode()
        engine.attach(sum)
        for (input, pipe) in zip(inputs, pipes) where pipe.monitored {
            let source = AVAudioSourceNode(format: inputFormat) { _, _, frames, list in
                pipe.supply(Int(frames), to: list)
            }
            engine.attach(source)
            let inputNode: AVAudioNode
            if inputFormat.sampleRate != format.sampleRate {
                let converter = AVAudioMixerNode()
                engine.attach(converter)
                try engine.connectForProcessing(source, to: converter, format: inputFormat)
                inputNode = converter
            } else { inputNode = source }
            var trackNode = inputNode
            if input.format == .mono, input.route.channels > 1 {
                let mono = try await LiveVSTAudioUnit.mono(channels: input.route.channels)
                engine.attach(mono)
                try engine.connectForProcessing(trackNode, to: mono, format: format)
                trackNode = mono
            }
            let (processed, effects) = try await append(input.inserts, after: trackNode, format: format, isolation: isolation)
            trackLatencyPaths.append(effects)
            let balance = try await LiveVSTAudioUnit.balance(gainDB: input.gainDB, pan: input.pan, stereo: input.stereoPanning ?? false,
                                                             depth: input.depth ?? 0, rate: format.sampleRate)
            engine.attach(balance)
            try engine.connectForProcessing(processed, to: balance, format: format)
            try engine.connectForProcessing(balance, to: sum, format: format)
        }
        if let backing, mix.start < backing.end {
            guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: backing.sampleRate, channels: UInt32(backing.channels)) else {
                throw AudioEditError.invalidFormat
            }
            let player = AVAudioPlayerNode()
            engine.attach(player)
            try engine.connectForProcessing(player, to: sum, format: sourceFormat)
            let queue = PlaybackQueue(player: player)
            backingQueue = queue
            backingSource = backing
            backingStart = mix.start
            backingPlayer = player
            try await backing.prime(queue, format: sourceFormat, from: mix.start)
        }
        let gain = try await LiveVSTAudioUnit.balance(gainDB: mix.gainDB, pan: 0)
        engine.attach(gain)
        try engine.connectForProcessing(sum, to: gain, format: format)
        let (master, effects) = try await append(mix.inserts, after: gain, format: format, isolation: isolation)
        masterLatencyPath = effects
        try engine.connectForProcessing(master, to: engine.mainMixerNode, format: format)
        engine.prepare()
        prepared = true
    }

    /// Express the output buffer in processing frames before choosing the
    /// worker's lead time. A project and its monitor can use different rates.
    private func renderFrames(at rate: Double) throws -> Int {
        let size: UInt32
        let outputRate: Double
        if engine.isInManualRenderingMode {
            size = engine.manualRenderingMaximumFrameCount
            outputRate = engine.manualRenderingFormat.sampleRate
        } else {
            let device = engine.outputNode.auAudioUnit.deviceID
            size = try CaptureHardware.uint32(device, kAudioDevicePropertyBufferFrameSize)
            outputRate = try CaptureHardware.rate(device)
        }
        guard outputRate.isFinite, outputRate > 0,
              let count = Int(exactly: (Double(size) * rate / outputRate).rounded(.up)),
              (1...65_536).contains(count) else { throw AudioEditError.invalidFormat }
        return count
    }

    private func append(_ chain: [PluginInsert], after input: AVAudioNode, format: AVAudioFormat,
                        isolation: isolated (any Actor)?) async throws -> (AVAudioNode, [AVAudioUnit]) {
        var last = input
        var effects = [AVAudioUnit]()
        for insert in chain where !insert.bypassed {
            try Task.checkCancellation()
            let unit: AVAudioUnit
            if insert.descriptor.vstPath != nil {
                let frames = try renderFrames(at: format.sampleRate)
                let bridge = try await LiveVSTBridge.open(insert, rate: format.sampleRate, renderFrames: frames)
                vst[insert.id] = bridge
                unit = try await LiveVSTAudioUnit.node(for: bridge)
            } else {
                unit = try await PluginRenderer.instantiate(insert)
                units[insert.id] = unit
            }
            engine.attach(unit)
            effects.append(unit)
            if let side = insert.channelTarget?.index {
                let latency = unit.auAudioUnit.latency
                let route = try MonitorChannelRoute(side: side, latency: latency, rate: format.sampleRate,
                                                    maxFrames: Int(unit.auAudioUnit.maximumFramesToRender))
                let before = try await LiveVSTAudioUnit.channelRoute(route, before: true)
                let after = try await LiveVSTAudioUnit.channelRoute(route, before: false)
                engine.attach(before)
                engine.attach(after)
                try engine.connectForProcessing(last, to: before, format: format)
                try engine.connectForProcessing(before, to: unit, format: format)
                try engine.connectForProcessing(unit, to: after, format: format)
                last = after
            } else {
                try engine.connectForProcessing(last, to: unit, format: format)
                last = unit
            }
        }
        return (last, effects)
    }

    /// The HAL gate and both players use the same mach host-time epoch.
    func startCue() throws -> RecordingCueTimes {
        guard let cuePlayer else { throw AudioEditError.invalidFormat }
        try engine.start()
        let times = try RecordingCueTimes(now: AudioGetCurrentHostTime(), duration: cueDuration,
                                          cueLatency: cuePlayer.outputPresentationLatency,
                                          backingLatency: backingPlayer?.outputPresentationLatency ?? 0)
        guard cueQueue?.startIfNeeded(at: AVAudioTime(hostTime: times.cue)) == true,
              backingQueue?.startIfNeeded(at: AVAudioTime(hostTime: times.backing)) != false else {
            throw TimelineFailure.invalid("The count-in or backing audio could not start.")
        }
        return times
    }

    func start() throws {
        if prepared {
            try engine.start()
            if backingQueue?.startIfNeeded() == false { throw TimelineFailure.invalid("The backing audio could not start.") }
        }
    }

    /// Map the first captured sample, including one preceding playback, to the backing timeline.
    func position(atHostTime time: UInt64) -> Int? {
        guard time != 0, let player = backingPlayer, let render = player.lastRenderTime, render.isHostTimeValid,
              let audio = player.playerTime(forNodeTime: render), audio.isSampleTimeValid else { return nil }
        let offset = time >= render.hostTime ? AVAudioTime.seconds(forHostTime: time - render.hostTime)
            : -AVAudioTime.seconds(forHostTime: render.hostTime - time)
        let elapsed = Double(audio.sampleTime) + (offset - player.outputPresentationLatency) * audio.sampleRate
        guard let frames = Int(exactly: elapsed.rounded()), !backingStart.addingReportingOverflow(frames).overflow else { return nil }
        return backingStart + frames
    }
    func stop() {
        backingSource?.cancel()
        backingQueue?.stop()
        cueQueue?.stop()
        engine.stop()
        cuePlayer = nil
        cueQueue = nil
        prepared = false
        backingPlayer = nil
        backingQueue = nil
        backingSource = nil
        for bridge in vst.values { bridge.requestStop() }
        for (id, bridge) in vst { savedVST[id] = bridge.stop() }
        vst.removeAll()
    }
}
