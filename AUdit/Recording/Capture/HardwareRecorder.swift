import AudioToolbox
import Foundation
import Synchronization

/// Consumes a borrowed interleaved PCM block on the real-time HAL input thread.
/// Implementations must do bounded work without allocating or blocking.
typealias HardwareSampleSink = (UnsafePointer<Float>, Int, Int) -> Void

/// The HAL input thread exclusively mutates the sample buffer. The control actor
/// stops and uninitializes the unit before it disposes the writer or its storage.
private final class CaptureBuffers {
    let unit: AudioUnit
    let file: ExtAudioFileRef?
    let captions: RecordingCaptionFeed?
    let signals: [RecordingSignalWarnings]
    let pipes: [MonitorPipe]
    let buffers: UnsafeMutableAudioBufferListPointer
    private let storage: UnsafeMutableRawPointer
    let capacity: Int
    let channelCount: Int
    let gate: CaptureWriteGate
    let sampleSink: HardwareSampleSink?
    var armed: ArmedCapture?
    let written = Atomic<Int64>(0)
    let firstHostTime = Atomic<UInt64>(0)
    let latestHostTime = Atomic<UInt64>(0)
    // Accessed exclusively by the serial HAL input callback.
    private var expectedSampleTime: Double?
    let failure = Atomic<Int32>(0)

    init(unit: AudioUnit, file: ExtAudioFileRef?, capacity: Int, channels: Int, pipes: [MonitorPipe], gate: CaptureWriteGate,
         captions: RecordingCaptionFeed?, signals: [RecordingSignalWarnings], sampleSink: HardwareSampleSink?) {
        self.captions = captions
        self.signals = signals
        self.gate = gate
        self.unit = unit
        self.file = file
        self.pipes = pipes
        self.capacity = capacity
        self.channelCount = channels
        self.sampleSink = sampleSink
        let sampleCount = capacity * channels
        let bytes = sampleCount * MemoryLayout<Float>.size
        storage = .allocate(byteCount: bytes, alignment: 64)
        storage.bindMemory(to: Float.self, capacity: sampleCount).initialize(repeating: 0, count: sampleCount)
        buffers = AudioBufferList.allocate(maximumBuffers: 1)
        buffers[0] = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes), mData: storage)
    }

    deinit {
        storage.assumingMemoryBound(to: Float.self).deinitialize(count: capacity * channelCount)
        storage.deallocate()
        UnsafeMutableRawPointer(buffers.unsafeMutablePointer).deallocate()
    }

    func receive(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, time: UnsafePointer<AudioTimeStamp>,
                 bus: UInt32, frames: UInt32) -> OSStatus {
        if failure.load(ordering: .relaxed) != noErr { return noErr }
        guard frames > 0 else { return noErr }
        guard Int(frames) <= capacity else {
            failure.store(kAudioUnitErr_TooManyFramesToProcess, ordering: .relaxed)
            return kAudioUnitErr_TooManyFramesToProcess
        }
        let timestamp = time.pointee
        if sampleSink != nil {
            if timestamp.mFlags.contains(.sampleTimeValid) {
                let expected = expectedSampleTime ?? timestamp.mSampleTime
                guard abs(timestamp.mSampleTime - expected) <= 0.5 else {
                    failure.store(kAudioUnitErr_CannotDoInCurrentContext, ordering: .relaxed)
                    return kAudioUnitErr_CannotDoInCurrentContext
                }
                expectedSampleTime = timestamp.mSampleTime + Double(frames)
            } else {
                expectedSampleTime = expectedSampleTime.map { $0 + Double(frames) }
            }
        }
        let byteCount = frames * UInt32(channelCount * MemoryLayout<Float>.size)
        buffers[0] = AudioBuffer(mNumberChannels: UInt32(channelCount), mDataByteSize: byteCount, mData: storage)
        let renderStatus = AudioUnitRender(unit, flags, time, bus, frames, buffers.unsafeMutablePointer)
        guard renderStatus == noErr else {
            failure.store(renderStatus, ordering: .relaxed)
            return renderStatus
        }
        guard buffers.count == 1, buffers[0].mNumberChannels == UInt32(channelCount), buffers[0].mDataByteSize >= byteCount,
              let values = buffers[0].mData?.assumingMemoryBound(to: Float.self) else {
            failure.store(kAudio_ParamError, ordering: .relaxed)
            return kAudio_ParamError
        }
        let prior = written.load(ordering: .relaxed)
        let hostTime = timestamp.mFlags.contains(.hostTimeValid) ? timestamp.mHostTime : nil
        if let hostTime { latestHostTime.store(hostTime, ordering: .releasing) }
        if let armed {
            // For split takes the worker receives exactly the same punched
            // interval as the ordinary async writer. Keep the host-time origin
            // of the first accepted frame for overdub alignment.
            let prefix = gate.prefixBeforePunch(frames, hostTime: hostTime)
            let paused = gate.isPaused
            if armed.immediate, armed.frameCount == 0, prefix < frames, !paused, let hostTime {
                firstHostTime.store(gate.hostTime(atOffset: prefix, from: hostTime), ordering: .releasing)
            }
            let start = values.advanced(by: Int(prefix) * channelCount)
            let result = armed.receive(UnsafePointer(start), frames: Int(frames - prefix), paused: paused)
            if result != noErr { failure.store(result, ordering: .releasing) }
            for pipe in pipes { pipe.receive(values, frames: Int(frames), inputChannels: channelCount) }
            return result
        }
        let prefix = gate.prefixBeforePunch(frames, hostTime: hostTime)
        // Apply both punch and duration limits to take audio. The monitor still consumes the full
        // callback, including input heard during a pause or count-in.
        let accepted = gate.accepted(frames - prefix, written: prior)
        if accepted > 0 {
            if let file {
                let status = HardwareRecorder.write(buffers, from: prefix, count: accepted, to: file)
                guard status == noErr else {
                    failure.store(status, ordering: .relaxed)
                    return status
                }
            }
            if prior == 0, let hostTime {
                firstHostTime.store(gate.hostTime(atOffset: prefix, from: hostTime), ordering: .releasing)
            }
            let start = values.advanced(by: Int(prefix) * channelCount)
            for signal in signals { signal.measure(start, frames: Int(accepted), stride: channelCount, at: Int(prior)) }
            captions?.receive(start, frames: Int(accepted), channels: channelCount)
            sampleSink?(start, Int(accepted), channelCount)
            written.wrappingAdd(Int64(accepted), ordering: .releasing)
        } else if gate.isPaused {
            for signal in signals { signal.resetRun() }
        }
        for pipe in pipes { pipe.receive(values, frames: Int(frames), inputChannels: channelCount) }
        return noErr
    }
}

private let captureCallback: AURenderCallback = { context, flags, time, bus, frames, _ in
    Unmanaged<CaptureBuffers>.fromOpaque(context).takeUnretainedValue().receive(flags, time: time, bus: bus, frames: frames)
}

final class HardwareRecorder {
    private var unit: AudioUnit?
    private var file: ExtAudioFileRef?
    private var segments: TakeSegmentWriter?
    private var buffers: CaptureBuffers?
    private var initialized = false
    private var started = false
    let sampleRate: Double
    let gate: CaptureWriteGate

    /// Write the accepted portion of an interleaved HAL buffer and restore its full view for monitoring.
    static func write(_ buffers: UnsafeMutableAudioBufferListPointer, from offset: UInt32, count: UInt32,
                      to file: ExtAudioFileRef) -> OSStatus {
        guard buffers.count == 1, let base = buffers[0].mData else { return kAudio_ParamError }
        let available = Int(buffers[0].mDataByteSize)
        let stride = Int(buffers[0].mNumberChannels) * MemoryLayout<Float>.size
        guard stride > 0, Int(offset) + Int(count) <= available / stride else { return kAudio_ParamError }
        buffers[0].mData = base.advanced(by: Int(offset) * stride)
        buffers[0].mDataByteSize = UInt32(Int(count) * stride)
        defer {
            buffers[0].mData = base
            buffers[0].mDataByteSize = UInt32(available)
        }
        return ExtAudioFileWriteAsync(file, count, buffers.unsafePointer)
    }

    var latestHostTime: UInt64 { buffers?.latestHostTime.load(ordering: .acquiring) ?? 0 }
    var firstHostTime: UInt64 { buffers?.firstHostTime.load(ordering: .acquiring) ?? 0 }
    private var completedFrames: Int64 = 0
    var waitingForTrigger: Bool { buffers?.armed?.immediate == false && buffers?.armed?.frameCount == 0 }
    var storedFrames: Int64 { buffers?.armed?.storedFrames ?? frameCount }
    var receivedFrames: Int64 { buffers?.armed?.received ?? frameCount }
    func trigger() { buffers?.armed?.trigger() }
    var frameCount: Int64 { buffers?.armed?.frameCount ?? buffers?.written.load(ordering: .acquiring) ?? completedFrames }
    var status: OSStatus {
        let input = buffers?.failure.load(ordering: .acquiring) ?? noErr
        return input == noErr ? buffers?.armed?.status ?? noErr : input
    }

    init(device: AudioDeviceID, channels: Int, output: URL?, pipes: [MonitorPipe], maximumDuration: Double? = nil,
         waitsForCue: Bool = false, captions: RecordingCaptionFeed? = nil, signals: [RecordingSignalWarnings] = [],
         sampleSink: HardwareSampleSink? = nil, plan: CapturePlan? = nil, triggerRoute: Range<Int>? = nil,
         splitFrames: Int? = nil) throws {
        sampleRate = try CaptureHardware.rate(device)
        gate = try CaptureWriteGate(maximumDuration: maximumDuration, sampleRate: sampleRate, waitsForCue: waitsForCue)
        guard sampleRate.isFinite, sampleRate > 0, (1...256).contains(channels) else {
            throw TimelineFailure.invalid("The recording input format is unsupported.")
        }
        do {
            var component = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                                      componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
            guard let instance = AudioComponentFindNext(nil, &component) else { throw TimelineFailure.invalid("Core Audio input is unavailable.") }
            try TimelinePCM.check(AudioComponentInstanceNew(instance, &unit))
            guard let unit else { throw TimelineFailure.invalid("Cannot open the recording device.") }
            var enabled: UInt32 = 1
            var disabled: UInt32 = 0
            var identifier = device
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enabled, 4))
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disabled, 4))
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &identifier, 4))
            var stream = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: UInt32(channels * 4), mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(channels * 4), mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
            let formatSize = UInt32(MemoryLayout.size(ofValue: stream))
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &stream, formatSize))
            if let output, let splitFrames {
                segments = try TakeSegmentWriter(folder: output.deletingLastPathComponent(), frames: splitFrames,
                                                 rate: sampleRate, channels: channels)
            } else if let output {
                try TimelinePCM.check(ExtAudioFileCreateWithURL(output as CFURL, kAudioFileCAFType, &stream, nil, 0, &file))
                guard let file else { throw TimelineFailure.invalid("Cannot create the recording file.") }
                try TimelinePCM.check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, formatSize, &stream))
                if plan == nil { try TimelinePCM.check(ExtAudioFileWriteAsync(file, 0, nil)) }
            }
            var maxFrames: UInt32 = 0
            var size: UInt32 = 4
            try TimelinePCM.check(AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, &size))
            guard maxFrames > 0, maxFrames <= 65_536 else { throw TimelineFailure.invalid("The recording buffer size is invalid.") }
            let storage = CaptureBuffers(unit: unit, file: file, capacity: Int(maxFrames), channels: channels, pipes: pipes,
                                         gate: gate, captions: captions, signals: signals, sampleSink: sampleSink)
            buffers = storage
            if plan != nil || segments != nil {
                let file = file, segments = segments
                let plan = plan ?? CapturePlan()
                guard file != nil || segments != nil, let triggerRoute, !waitsForCue || plan.trigger == .immediate,
                      sampleSink == nil else { throw AudioEditError.invalidParameter }
                // Only the serial writer touches this file. Signal and caption
                // timestamps follow the accepted frames, including pre-roll.
                let armed = try ArmedCapture(plan: plan, rate: sampleRate, channels: channels, route: triggerRoute,
                                             limit: gate.frameLimit) { samples, count, position in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(channels), mDataByteSize: UInt32(count * channels * MemoryLayout<Float>.stride),
                        mData: UnsafeMutableRawPointer(mutating: samples)))
                    let result: OSStatus
                    if let segments { result = segments.write(samples, count: count) }
                    else if let file { result = ExtAudioFileWrite(file, UInt32(count), &list) }
                    else { return kAudio_ParamError }
                    guard result == noErr else { return result }
                    for signal in signals { signal.measure(samples, frames: count, stride: channels, at: position) }
                    captions?.receive(samples, frames: count, channels: channels)
                    return noErr
                }
                storage.armed = armed
                armed.startWriter()
            }
            var callback = AURenderCallbackStruct(inputProc: captureCallback, inputProcRefCon: Unmanaged.passUnretained(storage).toOpaque())
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                                       &callback, UInt32(MemoryLayout.size(ofValue: callback))))
            try TimelinePCM.check(AudioUnitInitialize(unit))
            initialized = true
            try TimelinePCM.check(AudioOutputUnitStart(unit))
            started = true
        } catch {
            _ = close()
            throw error
        }
    }

    @discardableResult
    func close() -> OSStatus {
        if let unit {
            if started { AudioOutputUnitStop(unit); started = false }
            if initialized { AudioUnitUninitialize(unit); initialized = false }
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        buffers?.armed?.finish()
        completedFrames = segments.map { Int64($0.written) } ?? buffers?.armed.map { Int64($0.written) } ?? frameCount
        let renderStatus = status
        buffers = nil
        // Close the writer only after stopping the HAL unit so it can flush accepted frames without
        // racing a final callback.
        let writeStatus = segments?.close() ?? file.map(ExtAudioFileDispose) ?? noErr
        segments = nil
        file = nil
        return renderStatus == noErr ? writeStatus : renderStatus
    }

    deinit { close() }
}
