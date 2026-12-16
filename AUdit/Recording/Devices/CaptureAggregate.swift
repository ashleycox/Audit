import CoreAudio
import Foundation

/// The capture actor owns this private device and releases it after stopping its audio unit.
final class CaptureAggregate {
    private(set) var device = AudioDeviceID(kAudioObjectUnknown)
    private var ownsDevice = false
    private var taps: [AudioObjectID] = []
    private var clockLease: CaptureClockLease?
    private var clockRates: [AudioDeviceID: Double] = [:]
    private var processGroups: [[AudioObjectID]] = []
    private(set) var offsets: [CaptureSource: Int] = [:]
    private(set) var channels: [CaptureSource: Int] = [:]
    private(set) var names: [CaptureSource: String] = [:]

    init(routes: [RecordingRoute], preferredRate: Double) throws {
        let sources = routes.map(\.source).reduce(into: [CaptureSource]()) { result, source in
            if !result.contains(source) { result.append(source) }
        }
        guard !sources.isEmpty else { throw TimelineFailure.invalid("Arm a track and choose a recording input.") }
        let available = try CaptureHardware.objects(CaptureHardware.system, kAudioHardwarePropertyDevices)
        var hardware: [(source: CaptureSource, uid: String, device: AudioDeviceID)] = []
        var tapSources: [CaptureSource] = []
        for source in sources {
            switch source {
            case .device(let uid):
                guard let device = available.first(where: { (try? CaptureHardware.string($0, kAudioDevicePropertyDeviceUID)) == uid }) else {
                    throw TimelineFailure.invalid("The recording device “\(uid)” is disconnected.")
                }
                hardware.append((source, uid, device))
            case .system, .application: tapSources.append(source)
            case .role: throw TimelineFailure.invalid("Map the project input role to an interface on this Mac.")
            }
        }
        let hardwareInputs = hardware.map(\.device)
        clockLease = try CaptureClockLease(devices: hardwareInputs, preferredRate: preferredRate)
        for device in hardwareInputs { clockRates[device] = try CaptureHardware.rate(device) }
        var total = 0
        for item in hardware {
            let count = try CaptureHardware.channelCount(item.device)
            offsets[item.source] = total
            channels[item.source] = count
            names[item.source] = (try? CaptureHardware.string(item.device, kAudioObjectPropertyName)) ?? item.uid
            total += count
        }
        // Use the existing device directly for one hardware source. Multiple devices or process
        // taps need an aggregate with stable channel offsets.
        if hardware.count == 1 && tapSources.isEmpty {
            device = hardware[0].device
        } else {
            var tapEntries: [[String: Any]] = []
            let processes = try CaptureHardware.objects(CaptureHardware.system, kAudioHardwarePropertyProcessObjectList)
            do {
                for source in tapSources {
                    let description: CATapDescription
                    switch source {
                    case .system:
                        let own = processes.filter { (try? CaptureHardware.uint32($0, kAudioProcessPropertyPID)) == UInt32(getpid()) }
                        description = CATapDescription(stereoGlobalTapButExcludeProcesses: own)
                    case .application(let bundle):
                        guard bundle != Bundle.main.bundleIdentifier else {
                            throw TimelineFailure.invalid("Choose another application's audio to avoid feeding the monitor back into itself.")
                        }
                        let targets = processes.filter { (try? CaptureHardware.string($0, kAudioProcessPropertyBundleID)) == bundle }
                        guard !targets.isEmpty else { throw TimelineFailure.invalid("The selected application “\(bundle)” has no available audio process.") }
                        processGroups.append(targets)
                        description = CATapDescription(stereoMixdownOfProcesses: targets)
                    case .device, .role: continue
                    }
                    description.isPrivate = true
                    description.name = "AUdit recording"
                    var tap = AudioObjectID(kAudioObjectUnknown)
                    try TimelinePCM.check(AudioHardwareCreateProcessTap(description, &tap))
                    taps.append(tap)
                    guard let uid = try CaptureHardware.string(tap, kAudioTapPropertyUID) else {
                        throw TimelineFailure.invalid("The selected system-audio source could not be opened.")
                    }
                    tapEntries.append([kAudioSubTapUIDKey: uid, kAudioSubTapDriftCompensationKey: total > 0])
                    offsets[source] = total
                    channels[source] = 2
                    total += 2
                }
                // The first hardware device provides the main clock. Enable drift compensation for
                // the secondary hardware inputs.
                let subdevices = hardware.enumerated().map { index, item -> [String: Any] in
                    [kAudioSubDeviceUIDKey: item.uid, kAudioSubDeviceDriftCompensationKey: index > 0]
                }
                var settings: [String: Any] = [
                    kAudioAggregateDeviceNameKey: "AUdit recording", kAudioAggregateDeviceUIDKey: UUID().uuidString,
                    kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceSubDeviceListKey: subdevices,
                    kAudioAggregateDeviceTapListKey: tapEntries, kAudioAggregateDeviceTapAutoStartKey: false
                ]
                if let main = hardware.first { settings[kAudioAggregateDeviceMainSubDeviceKey] = main.uid }
                try TimelinePCM.check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device))
                ownsDevice = true
                guard try CaptureHardware.channelCount(device) == total else {
                    throw TimelineFailure.invalid("The recording device did not expose the requested input channels.")
                }
            } catch {
                close()
                throw error
            }
        }
        for route in routes {
            guard let count = channels[route.source], route.firstChannel >= 0, route.channels > 0,
                  route.channels <= count, route.firstChannel <= count - route.channels else {
                close()
                throw TimelineFailure.invalid("A recording route refers to unavailable channels.")
            }
        }
    }

    func isAvailable() -> Bool {
        for (device, rate) in clockRates {
            if (try? CaptureHardware.uint32(device, kAudioDevicePropertyDeviceIsAlive)) != 1 ||
                (try? CaptureHardware.rate(device)) != rate { return false }
        }
        if !processGroups.isEmpty {
            guard let active = try? CaptureHardware.objects(CaptureHardware.system, kAudioHardwarePropertyProcessObjectList) else { return false }
            if processGroups.contains(where: { group in !active.contains(where: group.contains) }) { return false }
        }
        return true
    }

    deinit { close() }

    @discardableResult func close() -> String? {
        if ownsDevice { _ = AudioHardwareDestroyAggregateDevice(device); ownsDevice = false }
        for tap in taps { _ = AudioHardwareDestroyProcessTap(tap) }
        taps.removeAll()
        let warning = clockLease?.close()
        clockLease = nil
        return warning
    }
}
