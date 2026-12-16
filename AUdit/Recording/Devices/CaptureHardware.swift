import AppKit
import CoreAudio
import Foundation

enum CaptureHardware {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    /// Read the Mac's current input without enumerating running applications.
    /// A disconnected default is an error. The first device in the hardware
    /// list could be a different microphone or a loopback interface.
    @concurrent static func defaultRecordingInput() async throws -> InputChoice {
        let device = try uint32(system, kAudioHardwarePropertyDefaultInputDevice)
        guard device != kAudioObjectUnknown, let uid = try string(device, kAudioDevicePropertyDeviceUID) else {
            throw TimelineFailure.invalid("Choose an input in System Settings → Sound, then try Quick Record again.")
        }
        return InputChoice(id: .device(uid),
                           name: try string(device, kAudioObjectPropertyName) ?? "Mac input",
                           channels: try channelCount(device), rate: try rate(device))
    }

    static func hardwareInputs() throws -> [InputChoice] {
        try objects(system, kAudioHardwarePropertyDevices).compactMap { device in
            guard let count = try? channelCount(device), count > 0,
                  let uid = try? string(device, kAudioDevicePropertyDeviceUID),
                  let name = try? string(device, kAudioObjectPropertyName) else { return nil }
            return InputChoice(id: .device(uid), name: name, channels: count,
                               rate: try? rate(device), buffer: try? uint32(device, kAudioDevicePropertyBufferFrameSize),
                               latency: try? uint32(device, kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeInput))
        }
    }

    /// Keep the device list current for the lifetime of the document view.
    /// Register before scanning so a hot plug during discovery is not lost.
    /// Core Audio delivers notifications on the main queue. Coalesce bursts
    /// while the previous inventory is being read away from that queue.
    @MainActor static func watchInputChanges(refresh: @MainActor () async -> Void) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let changed: AudioObjectPropertyListenerBlock = { _, _ in continuation.yield(()) }
        var devices = address(kAudioHardwarePropertyDevices)
        let registered = AudioObjectAddPropertyListenerBlock(system, &devices, .main, changed) == noErr
        defer {
            if registered { AudioObjectRemovePropertyListenerBlock(system, &devices, .main, changed) }
            continuation.finish()
        }
        // Even if observation is unavailable, show the current inventory
        // and retain the explicit Refresh Inputs command.
        await refresh()
        guard registered else { return }
        for await _ in changes {
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    static func sources() throws -> [InputChoice] {
        var sources = [InputChoice(id: .system, name: "Mac audio", channels: 2)]
        sources += try hardwareInputs()
        let processes = try objects(system, kAudioHardwarePropertyProcessObjectList)
        var bundles = Set<String>()
        for process in processes {
            guard let bundle = try? string(process, kAudioProcessPropertyBundleID),
                  !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier,
                  let running = try? uint32(process, kAudioProcessPropertyIsRunningOutput), running != 0,
                  bundles.insert(bundle).inserted else { continue }
            let label = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName ?? bundle
            sources.append(InputChoice(id: .application(bundle), name: label, channels: 2))
        }
        return sources
    }

    static func channelCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeInput) throws -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        try TimelinePCM.check(AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size))
        guard size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        // HAL reports a variable-length AudioBufferList. Use the reported byte count to reserve
        // space for every stream.
        let capacity = Int(size)
        let data = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { data.deallocate() }
        try TimelinePCM.check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, data))
        guard Int(size) <= capacity else { throw AudioEditError.invalidFormat }
        return try channelCount(in: UnsafeRawBufferPointer(start: data, count: Int(size)))
    }

    /// Devices can disappear or change stream configurations between the
    /// size query and the read. Never trust the embedded count until every
    /// advertised AudioBuffer fits in the bytes HAL actually returned.
    static func channelCount(in data: UnsafeRawBufferPointer) throws -> Int {
        guard data.count >= MemoryLayout<UInt32>.size else { throw AudioEditError.invalidFormat }
        let count = Int(data.loadUnaligned(as: UInt32.self))
        guard count > 0 else { return 0 }
        let stride = MemoryLayout<AudioBuffer>.stride
        let header = MemoryLayout<AudioBufferList>.size - stride
        guard data.count >= header, count <= (data.count - header) / stride else { throw AudioEditError.invalidFormat }
        var total = 0
        for index in 0..<count {
            // mNumberChannels is the first UInt32 in each stream descriptor.
            let offset = header + index * stride
            total += Int(data.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
        return total
    }

    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        try TimelinePCM.check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size))
        let stride = MemoryLayout<AudioObjectID>.stride
        guard Int(size).isMultiple(of: stride) else { throw AudioEditError.invalidFormat }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        if !objects.isEmpty {
            try objects.withUnsafeMutableBytes { try TimelinePCM.check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)) }
        }
        guard Int(size).isMultiple(of: stride), Int(size) / stride <= objects.count else { throw AudioEditError.invalidFormat }
        return Array(objects.prefix(Int(size) / stride))
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        try TimelinePCM.check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value))
        return value?.takeRetainedValue() as String?
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> UInt32 {
        var address = address(selector, scope: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        try TimelinePCM.check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value))
        return value
    }

    static func rate(_ device: AudioObjectID) throws -> Double {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var rate = 0.0
        var size = UInt32(MemoryLayout.size(ofValue: rate))
        try TimelinePCM.check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate))
        return rate
    }

    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
