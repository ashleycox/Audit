import AVFAudio
import CoreAudio

struct OutputDevice: Identifiable, Sendable {
    let id: String
    let device: AudioDeviceID
    let name: String
    let channels: Int
    let rate: Double
    let buffer: UInt32
    let latency: UInt32?
}

enum OutputRouting {
    static func devices() throws -> [OutputDevice] {
        try CaptureHardware.objects(CaptureHardware.system, kAudioHardwarePropertyDevices).compactMap { device in
            guard let channels = try? CaptureHardware.channelCount(device, scope: kAudioObjectPropertyScopeOutput), channels > 0,
                  let uid = try? CaptureHardware.string(device, kAudioDevicePropertyDeviceUID),
                  let name = try? CaptureHardware.string(device, kAudioObjectPropertyName),
                  let rate = try? CaptureHardware.rate(device),
                  let buffer = try? CaptureHardware.uint32(device, kAudioDevicePropertyBufferFrameSize) else { return nil }
            return OutputDevice(id: uid, device: device, name: name, channels: channels, rate: rate, buffer: buffer,
                                latency: try? CaptureHardware.uint32(device, kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeOutput))
        }
    }

    static func choose(_ uid: String, from devices: [OutputDevice], system: AudioDeviceID, fallback: Bool) throws -> OutputDevice {
        if let preferred = devices.first(where: { $0.id == uid }) { return preferred }
        guard uid.isEmpty || fallback else { throw TimelineFailure.invalid("The chosen audio output disconnected. Reconnect it or choose another output in Settings → Audio.") }
        guard let output = devices.first(where: { $0.device == system }) else { throw TimelineFailure.invalid("No audio output is available. Connect an output device and try again.") }
        return output
    }

    /// A nil device leaves AVAudioEngine attached to the Mac's current default.
    struct Route: Equatable, Sendable {
        var channels: String {
            pair > 0 && pair < Int.max ? "Channels \(pair) and \(pair + 1)" : "Device layout"
        }
        var device: AudioDeviceID?
        var pair = 0
        var buffer: UInt32 = 0
    }

    /// Read the entire requested route at one boundary. The panel and the
    /// transport use the same rule when a saved device is absent. Never carry
    /// channel numbers across to unrelated hardware on a fallback.
    struct Request: Equatable, Sendable {
        let uid: String
        let pair: Int
        let buffer: UInt32
        let fallback: Bool
        let role: String?
        let unresolved: Bool

        init(monitoring: Bool = false, defaults: UserDefaults) {
            let prefix = monitoring ? "monitor" : "playback"
            let choice = defaults.string(forKey: prefix + "Role") ?? ""
            buffer = UInt32(exactly: defaults.integer(forKey: "outputBufferFrames")) ?? 0
            fallback = !monitoring && defaults.bool(forKey: "fallbackToSystemOutput")
            if choice.isEmpty {
                uid = defaults.string(forKey: prefix + "Device") ?? ""
                pair = max(0, defaults.integer(forKey: prefix + "Pair"))
                role = nil
                unresolved = false
            } else {
                let kind: EquipmentRole.Kind = monitoring ? .monitor : .playback
                let selected = EquipmentRole.library(defaults).first { $0.id.uuidString == choice && $0.kind == kind }
                let binding = selected.flatMap { EquipmentRole.bindings(defaults).routes[$0.id] }
                role = selected?.name ?? "Missing role"
                uid = binding?.uid ?? ""
                let first = binding?.first ?? -1
                unresolved = uid.isEmpty || !(0...254).contains(first)
                pair = unresolved ? 0 : first + 1
            }
        }

        func resolve(_ lookup: (String) throws -> AudioDeviceID?) throws -> Route {
            if unresolved && !fallback {
                throw TimelineFailure.invalid("Map “\(role ?? "Output")” on this Mac in Audio.")
            }
            guard !uid.isEmpty else { return Route(pair: pair, buffer: buffer) }
            if let device = try lookup(uid) { return Route(device: device, pair: pair, buffer: buffer) }
            guard fallback else {
                throw TimelineFailure.invalid("The chosen audio output disconnected. Reconnect it or choose another output in Settings → Audio.")
            }
            return Route(buffer: buffer)
        }

        func description(devices: [OutputDevice], system: AudioDeviceID) -> String {
            do {
                let route = try resolve { uid in devices.first { $0.id == uid }?.device }
                let device = try OutputRouting.choose(uid, from: devices, system: system, fallback: fallback)
                guard route.pair == 0 || route.pair < device.channels else {
                    return device.name + " · Saved channel pair unavailable"
                }
                let status = uid.isEmpty ? "Mac output · " : route.device == nil ? "Mac fallback · " : ""
                let prefix = role.map { $0 + " · " } ?? ""
                return prefix + (unresolved ? "Mac fallback · " : status) + device.name + " · " + route.channels
            } catch { return error.localizedDescription }
        }
    }

    static func route(monitoring: Bool, defaults: UserDefaults = .standard,
                      resolve: (String) throws -> AudioDeviceID? = deviceID(for:)) throws -> Route {
        try Request(monitoring: monitoring, defaults: defaults).resolve(resolve)
    }

    /// Never let the engine follow a system-default switch with a live mic.
    /// The physical output and selected pair have to match the local choice.
    static func liveRoute(defaults: UserDefaults, devices: [OutputDevice], system: AudioDeviceID) throws -> Route {
        let request = Request(monitoring: true, defaults: defaults)
        let selected = try request.resolve { uid in devices.first { $0.id == uid }?.device }
        guard let device = devices.first(where: { $0.device == (selected.device ?? system) }),
              selected.pair == 0 || selected.pair < device.channels,
              EquipmentRole.bindings(defaults).verifiedMonitor == .init(uid: device.id, first: selected.pair) else {
            throw TimelineFailure.invalid("Confirm the live monitoring output and channels in Audio before enabling an input monitor.")
        }
        return Route(device: device.device, pair: selected.pair, buffer: selected.buffer)
    }

    private static func deviceID(for uid: String) throws -> AudioDeviceID? {
        var address = CaptureHardware.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var key = uid as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        let keySize = UInt32(MemoryLayout.size(ofValue: key))
        let status = withUnsafePointer(to: &key) { key in
            AudioObjectGetPropertyData(CaptureHardware.system, &address, keySize, key, &size, &id)
        }
        try TimelinePCM.check(status)
        guard id != kAudioObjectUnknown,
              (try? CaptureHardware.uint32(id, kAudioDevicePropertyDeviceIsAlive)) == 1,
              (try? CaptureHardware.channelCount(id, scope: kAudioObjectPropertyScopeOutput)) ?? 0 > 0 else { return nil }
        return id
    }

    /// Called on a stopped engine. The system-default path requires no enumeration or HAL configuration.
    static func apply(_ route: Route, to engine: AVAudioEngine, selectDevice: Bool = true) throws {
        guard !engine.isInManualRenderingMode, route != Route() else { return }
        let node = engine.outputNode
        if let id = route.device, selectDevice || node.auAudioUnit.deviceID != id {
            try node.auAudioUnit.setDeviceID(id)
        }
        let device = node.auAudioUnit.deviceID
        if route.buffer > 0, try CaptureHardware.uint32(device, kAudioDevicePropertyBufferFrameSize) != route.buffer {
            var size = route.buffer
            var property = CaptureHardware.address(kAudioDevicePropertyBufferFrameSize)
            try TimelinePCM.check(AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: size)), &size))
        }
        guard route.pair > 0 else { return }
        let channels = try CaptureHardware.channelCount(device, scope: kAudioObjectPropertyScopeOutput)
        guard route.pair < channels else { throw TimelineFailure.invalid("The chosen output channels are unavailable. Choose a connected pair in Settings → Audio.") }
        guard let unit = node.audioUnit else { throw AudioEditError.invalidFormat }
        // Unused hardware outputs remain muted. Map only the requested pair back to the engine's
        // left and right channels.
        var map = [Int32](repeating: -1, count: channels)
        map[route.pair - 1] = 0
        map[route.pair] = 1
        try map.withUnsafeBytes { bytes in
            try TimelinePCM.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, bytes.baseAddress, UInt32(bytes.count)))
        }
    }
}
