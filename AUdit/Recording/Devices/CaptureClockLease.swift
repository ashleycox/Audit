import CoreAudio
import Foundation
import Synchronization

/// Owns the nominal rates for a capture. A second AUdit take cannot change a device's clock mid-recording.
final class CaptureClockLease {
    private static let reserved = Mutex<Set<AudioDeviceID>>([])
    private var devices: [AudioDeviceID] = []
    private var changes: [(device: AudioDeviceID, original: Double, selected: Double)] = []

    init(devices: [AudioDeviceID], preferredRate: Double) throws {
        guard Self.reserved.withLock({ reserved in
            guard reserved.isDisjoint(with: devices) else { return false }
            reserved.formUnion(devices)
            return true
        }) else { throw TimelineFailure.invalid("A selected interface is in use by another AUdit recording.") }
        self.devices = devices
        do {
            let rates = try devices.map(CaptureHardware.rate)
            guard let primary = rates.first, rates.contains(where: { $0 != primary }) else { return }
            let supported = try zip(devices, rates).map { device, current in
                var property = CaptureHardware.address(kAudioDevicePropertyNominalSampleRate)
                var settable = DarwinBoolean(false)
                if AudioObjectIsPropertySettable(device, &property, &settable) != noErr || !settable.boolValue ||
                    (try? CaptureHardware.uint32(device, kAudioDevicePropertyDeviceIsRunningSomewhere)) != 0 {
                    return [current...current]
                }
                return try Self.availableRates(device)
            }
            guard let rate = Self.commonRate(current: rates, supported: supported, preferred: preferredRate) else {
                throw TimelineFailure.invalid("These interfaces have no common available clock rate. Stop other audio clients or choose compatible inputs.")
            }
            for (device, original) in zip(devices, rates) where rate != original {
                try Task.checkCancellation()
                changes.append((device, original, rate))
                try Self.setRate(rate, on: device)
            }
        } catch {
            close()
            throw error
        }
    }

    static func commonRate(current: [Double], supported: [[ClosedRange<Double>]], preferred: Double) -> Double? {
        guard let primary = current.first, !supported.isEmpty else { return nil }
        var candidates = [primary, preferred]
        candidates.append(contentsOf: current.dropFirst())
        candidates.append(contentsOf: [48_000, 44_100])
        for ranges in supported { candidates.append(contentsOf: ranges.map(\.lowerBound)) }
        return candidates.first { candidate in
            candidate.isFinite && candidate > 0 && supported.allSatisfy { ranges in ranges.contains { $0.contains(candidate) } }
        }
    }

    private static func availableRates(_ device: AudioDeviceID) throws -> [ClosedRange<Double>] {
        var property = CaptureHardware.address(kAudioDevicePropertyAvailableNominalSampleRates)
        var bytes: UInt32 = 0
        try TimelinePCM.check(AudioObjectGetPropertyDataSize(device, &property, 0, nil, &bytes))
        var rates = [AudioValueRange](repeating: AudioValueRange(), count: Int(bytes) / MemoryLayout<AudioValueRange>.stride)
        guard rates.count > 0, Int(bytes).isMultiple(of: MemoryLayout<AudioValueRange>.stride) else { return [] }
        try rates.withUnsafeMutableBytes {
            try TimelinePCM.check(AudioObjectGetPropertyData(device, &property, 0, nil, &bytes, $0.baseAddress!))
        }
        return rates.prefix(Int(bytes) / MemoryLayout<AudioValueRange>.stride).compactMap {
            guard $0.mMinimum.isFinite, $0.mMaximum.isFinite, $0.mMinimum > 0, $0.mMinimum <= $0.mMaximum else { return nil }
            return $0.mMinimum...$0.mMaximum
        }
    }

    private static func setRate(_ rate: Double, on device: AudioDeviceID) throws {
        var property = CaptureHardware.address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        try TimelinePCM.check(AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value))
        let deadline = ContinuousClock.now + .seconds(2)
        while try CaptureHardware.rate(device) != rate {
            guard ContinuousClock.now < deadline else { throw TimelineFailure.invalid("The interface did not switch to the selected clock rate.") }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    @discardableResult func close() -> String? {
        var unrestored: [String] = []
        // Restore a clock only if it still has the rate selected by this lease. A separate change
        // during the take takes precedence.
        for change in changes.reversed() where (try? CaptureHardware.rate(change.device)) == change.selected {
            do { try Self.setRate(change.original, on: change.device) }
            catch {
                let name = (try? CaptureHardware.string(change.device, kAudioObjectPropertyName)) ?? "Audio interface"
                unrestored.append(name + " (" + change.original.formatted() + " Hz)")
            }
        }
        changes.removeAll()
        Self.reserved.withLock { $0.subtract(devices) }
        devices.removeAll()
        return unrestored.isEmpty ? nil : "Could not restore the original clock rate for " + unrestored.joined(separator: ", ") + "."
    }

    deinit { close() }
}
