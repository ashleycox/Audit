import AppKit
import CoreAudio
import Foundation

enum CaptureHardware {
    static let system = AudioObjectID(kAudioObjectSystemObject)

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
        let data = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { data.deallocate() }
        try TimelinePCM.check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, data))
        let buffers = UnsafeMutableAudioBufferListPointer(data.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        try TimelinePCM.check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size))
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        if !objects.isEmpty {
            try objects.withUnsafeMutableBytes { try TimelinePCM.check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)) }
        }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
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
