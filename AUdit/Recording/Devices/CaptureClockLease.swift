import CoreAudio
import Foundation
import Synchronization

/// Device reads and writes run on the recording actor, never in a render
/// callback. Retain the persistent UID alongside the transient HAL object ID
/// so a replacement interface cannot inherit the previous device's settings.
protocol CaptureClockDevice {
    var id: AudioDeviceID { get }
    var name: String { get }
    func rate() throws -> Double
    func channelCount() throws -> Int
    func availableRates(current: Double) throws -> [ClosedRange<Double>]
    func setRate(_ rate: Double) throws
}

struct HardwareCaptureClock: CaptureClockDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String

    func rate() throws -> Double {
        guard try CaptureHardware.string(id, kAudioDevicePropertyDeviceUID) == uid,
              try CaptureHardware.uint32(id, kAudioDevicePropertyDeviceIsAlive) == 1 else {
            throw TimelineFailure.invalid("The recording input disconnected. Reconnect it or choose another input before recording.")
        }
        return try CaptureHardware.rate(id)
    }

    func channelCount() throws -> Int { try CaptureHardware.channelCount(id) }

    func availableRates(current: Double) throws -> [ClosedRange<Double>] {
        var property = CaptureHardware.address(kAudioDevicePropertyNominalSampleRate)
        var settable = DarwinBoolean(false)
        if AudioObjectIsPropertySettable(id, &property, &settable) != noErr || !settable.boolValue ||
            (try? CaptureHardware.uint32(id, kAudioDevicePropertyDeviceIsRunningSomewhere)) != 0 {
            return [current...current]
        }
        property = CaptureHardware.address(kAudioDevicePropertyAvailableNominalSampleRates)
        var bytes: UInt32 = 0
        try TimelinePCM.check(AudioObjectGetPropertyDataSize(id, &property, 0, nil, &bytes))
        let stride = MemoryLayout<AudioValueRange>.stride
        guard bytes > 0, Int(bytes).isMultiple(of: stride) else { return [] }
        var rates = [AudioValueRange](repeating: AudioValueRange(), count: Int(bytes) / stride)
        try rates.withUnsafeMutableBytes {
            try TimelinePCM.check(AudioObjectGetPropertyData(id, &property, 0, nil, &bytes, $0.baseAddress!))
        }
        guard Int(bytes).isMultiple(of: stride), Int(bytes) / stride <= rates.count else { return [] }
        return rates.prefix(Int(bytes) / stride).compactMap {
            guard $0.mMinimum.isFinite, $0.mMaximum.isFinite, $0.mMinimum > 0, $0.mMinimum <= $0.mMaximum else { return nil }
            return $0.mMinimum...$0.mMaximum
        }
    }

    func setRate(_ rate: Double) throws {
        var property = CaptureHardware.address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        try TimelinePCM.check(AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value))
        let deadline = ContinuousClock.now + .seconds(2)
        while try self.rate() != rate {
            guard ContinuousClock.now < deadline else { throw TimelineFailure.invalid("The interface did not switch to the selected clock rate.") }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

/// Owns the nominal rates for a capture. A second AUdit take cannot change a
/// device's clock mid-recording. Capture the channel layout *after* switching
/// rates because some interfaces expose fewer inputs at higher sample rates.
final class CaptureClockLease {
    private static let reserved = Mutex<Set<AudioDeviceID>>([])
    private var ids: Set<AudioDeviceID> = []
    private var changes: [(device: any CaptureClockDevice, original: Double, selected: Double)] = []
    private var devices: [any CaptureClockDevice] = []
    private var selectedRate: Double?
    private(set) var channels: [AudioDeviceID: Int] = [:]

    init(devices: [any CaptureClockDevice], preferredRate: Double) throws {
        let requested = Set(devices.map(\.id))
        guard requested.count == devices.count, Self.reserved.withLock({ reserved in
            guard reserved.isDisjoint(with: requested) else { return false }
            reserved.formUnion(requested)
            return true
        }) else { throw TimelineFailure.invalid("A selected interface is in use by another AUdit recording.") }
        ids = requested
        self.devices = devices
        do {
            let rates = try devices.map { try $0.rate() }
            guard let primary = rates.first else { return } // Process taps only.
            guard rates.allSatisfy({ (1...768_000).contains($0) }) else { throw AudioEditError.invalidFormat }
            var selected = primary
            if rates.contains(where: { $0 != primary }) {
                let supported = try zip(devices, rates).map { try $0.availableRates(current: $1) }
                guard let rate = Self.commonRate(current: rates, supported: supported, preferred: preferredRate) else {
                    throw TimelineFailure.invalid("These interfaces have no common available clock rate. Stop other audio clients or choose compatible inputs.")
                }
                selected = rate
                for (device, original) in zip(devices, rates) where selected != original {
                    try Task.checkCancellation()
                    // Recheck the UID and rate after negotiating. A separate
                    // client can change either before the first write.
                    guard try device.rate() == original else { throw AudioEditError.invalidFormat }
                    changes.append((device, original, selected))
                    try device.setRate(selected)
                }
            }
            for device in devices {
                guard try device.rate() == selected else { throw AudioEditError.invalidFormat }
                let count = try device.channelCount()
                guard (1...256).contains(count) else { throw AudioEditError.invalidFormat }
                channels[device.id] = count
            }
            selectedRate = selected
        } catch {
            close()
            throw error
        }
    }

    static func commonRate(current: [Double], supported: [[ClosedRange<Double>]], preferred: Double) -> Double? {
        guard let primary = current.first, current.count == supported.count else { return nil }
        var candidates = [primary, preferred]
        candidates.append(contentsOf: current.dropFirst())
        candidates.append(contentsOf: [48_000, 44_100])
        for ranges in supported { candidates.append(contentsOf: ranges.map(\.lowerBound)) }
        return candidates.first { candidate in
            (1...768_000).contains(candidate) && supported.allSatisfy { ranges in ranges.contains { $0.contains(candidate) } }
        }
    }

    /// A changed channel count would shift later devices in the aggregate
    /// even if the old aggregate format still appears readable.
    func isAvailable() -> Bool {
        for device in devices {
            guard let rate = try? device.rate(), rate == selectedRate,
                  let count = try? device.channelCount(), count == channels[device.id] else { return false }
        }
        return true
    }

    @discardableResult func close() -> String? {
        var unrestored: [String] = []
        for change in changes.reversed() {
            do {
                // Preserve a separate rate change. If the old interface
                // disappeared, report the failed restore and never write to
                // a different device that happened to reuse the object ID.
                guard try change.device.rate() == change.selected else { continue }
                try change.device.setRate(change.original)
            } catch {
                unrestored.append(change.device.name + " (" + change.original.formatted() + " Hz)")
            }
        }
        changes.removeAll()
        devices.removeAll()
        Self.reserved.withLock { $0.subtract(ids) }
        ids.removeAll()
        return unrestored.isEmpty ? nil : "Could not restore the original clock rate for " + unrestored.joined(separator: ", ") + "."
    }

    deinit { close() }
}
