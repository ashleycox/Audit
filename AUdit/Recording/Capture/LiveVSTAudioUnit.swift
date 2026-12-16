import AVFAudio
import AudioToolbox

/// Presents the isolated effect as a stereo node within an AVAudioEngine graph,
/// so AU and VST3 inserts can be freely interleaved on a monitored track.
final class LiveVSTAudioUnit: AUAudioUnit, @unchecked Sendable {
    private static let descriptor = AudioComponentDescription(componentType: kAudioUnitType_Effect,
        componentSubType: 0x4C565354, componentManufacturer: 0x41446974, componentFlags: 0, componentFlagsMask: 0)
    static func isMonitorComponent(_ candidate: AudioComponentDescription) -> Bool {
        candidate.componentType == descriptor.componentType && candidate.componentManufacturer == descriptor.componentManufacturer
            && candidate.componentSubType == descriptor.componentSubType
    }

    private static let registration: Void = {
        AUAudioUnit.registerSubclass(LiveVSTAudioUnit.self, as: descriptor, name: "AUdit: Live VST3", version: 1)
    }()

    private var inputBus: AUAudioUnitBusArray!
    private var outputBus: AUAudioUnitBusArray!
    // Set during graph construction, before resource allocation. The render
    // block captures its immutable bridge. Disposal follows engine shutdown.
    private enum Kernel: Sendable {
        case plugin(LiveVSTBridge)
        case position(TrackPan, TrackDepth?)
        case mono(Float)
        case isolate(MonitorChannelRoute)
        case reunite(MonitorChannelRoute)
    }
    private var kernel: Kernel?

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { throw AudioEditError.invalidFormat }
        let input = try AUAudioUnitBus(format: format)
        let output = try AUAudioUnitBus(format: format)
        input.maximumChannelCount = 2
        output.maximumChannelCount = 2
        inputBus = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
        outputBus = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])
    }

    override var inputBusses: AUAudioUnitBusArray { inputBus }
    override var outputBusses: AUAudioUnitBusArray { outputBus }
    override var latency: TimeInterval {
        guard case .plugin(let bridge) = kernel else { return 0 }
        return bridge.latencySeconds
    }

    override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool {
        format.channelCount == 2 && format.commonFormat == .pcmFormatFloat32 && !format.isInterleaved
    }

    override func allocateRenderResources() throws {
        guard inputBus[0].format == outputBus[0].format, kernel != nil else { throw AudioEditError.invalidFormat }
        try super.allocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        // Snapshot the prepared kernel into the render block. Its immutable configuration stays
        // valid until engine shutdown.
        let kernel = kernel
        return { flags, timestamp, frames, _, data, _, pullInput in
            guard let kernel, let pullInput else { return kAudioUnitErr_NoConnection }
            let status = pullInput(flags, timestamp, frames, 0, data)
            guard status == noErr else { return status }
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            // A failed or truncated pull cannot be treated as two full
            // Float32 planes. Validate both before any in-place processing.
            guard buffers.count == 2, buffers[0].mNumberChannels == 1, buffers[1].mNumberChannels == 1,
                  Int(frames) <= Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.stride,
                  Int(frames) <= Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.stride,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return kAudioUnitErr_FormatNotSupported }
            switch kernel {
            case .plugin(let bridge):
                bridge.process(left, right, frames: Int(frames))
                flags.pointee.remove(.unitRenderAction_OutputIsSilence)
            case .position(let pan, let depth):
                if let depth {
                    depth.apply(left, right, frames: Int(frames))
                    flags.pointee.remove(.unitRenderAction_OutputIsSilence)
                }
                for frame in 0..<Int(frames) {
                    (left[frame], right[frame]) = pan.apply(left[frame], right[frame])
                }
            case .isolate(let route): route.isolate(left, right, frames: Int(frames))
            case .reunite(let route):
                route.reunite(left, right, frames: Int(frames))
                flags.pointee.remove(.unitRenderAction_OutputIsSilence)
            case .mono(let leftWeight):
                for frame in 0..<Int(frames) {
                    let value = left[frame] * leftWeight + right[frame] * (1 - leftWeight)
                    left[frame] = value
                    right[frame] = value
                }
            }
            return noErr
        }
    }

    static func node(for bridge: LiveVSTBridge) async throws -> AVAudioUnit {
        try await node(.plugin(bridge))
    }

    static func balance(gainDB: Double, pan: Double, stereo: Bool = false, depth: Double = 0, rate: Double = 48_000) async throws -> AVAudioUnit {
        try await node(.position(TrackPan(gainDB: gainDB, pan: pan, stereo: stereo),
                                 depth > 0 ? TrackDepth(distance: depth, rate: rate) : nil))
    }

    static func mono(channels: Int) async throws -> AVAudioUnit {
        try await node(.mono(Float((channels + 1) / 2) / Float(channels)))
    }

    static func channelRoute(_ route: MonitorChannelRoute, before: Bool) async throws -> AVAudioUnit {
        try await node(before ? .isolate(route) : .reunite(route))
    }

    private static func node(_ kernel: Kernel) async throws -> AVAudioUnit {
        _ = registration
        let node = try await AVAudioUnit.instantiate(with: descriptor, options: [.loadInProcess])
        guard let live = node.auAudioUnit as? LiveVSTAudioUnit else { throw PluginError.failed("Cannot open the live effect node.") }
        live.kernel = kernel
        return node
    }
}
