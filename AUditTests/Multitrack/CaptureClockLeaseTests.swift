import CoreAudio
import Testing
@testable import AUdit

/// The clock lease owns its test interfaces synchronously. Tests never
/// enumerate, open or write a physical device. Each uses distinct IDs since
/// the lease intentionally excludes concurrent takes on the same interface.
struct CaptureClockLeaseTests {
    private final class Clock: CaptureClockDevice {
        let id: AudioDeviceID
        var name: String { "Test input \(id)" }
        var sampleRate: Double
        var channels = 2
        var connected = true
        var writes = [Double]()
        var reject: Double?

        init(_ id: AudioDeviceID, rate: Double) {
            self.id = id
            sampleRate = rate
        }

        func rate() throws -> Double {
            guard connected else { throw AudioEditError.invalidFormat }
            return sampleRate
        }

        func channelCount() -> Int { channels }

        func availableRates(current: Double) -> [ClosedRange<Double>] {
            [current...current, 48_000...48_000]
        }

        func setRate(_ rate: Double) throws {
            writes.append(rate)
            guard rate != reject else { throw AudioEditError.invalidFormat }
            sampleRate = rate
        }
    }

    @Test func failedStartRollsBackEarlierClocksAndReleasesBothDevices() throws {
        let a = Clock(1001, rate: 44_100), b = Clock(1002, rate: 96_000)
        b.reject = 48_000
        #expect(throws: AudioEditError.self) {
            try CaptureClockLease(devices: [a, b], preferredRate: 48_000)
        }
        #expect(a.writes == [48_000, 44_100])
        #expect(b.writes == [48_000])
        b.reject = nil
        let retry = try CaptureClockLease(devices: [a, b], preferredRate: 48_000)
        #expect(retry.isAvailable())
        #expect(retry.close() == nil)
        #expect(a.sampleRate == 44_100 && b.sampleRate == 96_000)
    }

    @Test func changingChannelCountsInvalidatesTheAggregateEvenAtTheSameRate() throws {
        let a = Clock(1011, rate: 48_000), b = Clock(1012, rate: 48_000)
        let lease = try CaptureClockLease(devices: [a, b], preferredRate: 48_000)
        defer { lease.close() }
        #expect(lease.isAvailable())
        // Keeping the same total width still moves the second interface.
        a.channels = 1
        b.channels = 3
        #expect(!lease.isAvailable())
    }

    @Test func disconnectedInterfaceDoesNotReceiveARestoreWrite() throws {
        let a = Clock(1021, rate: 48_000), b = Clock(1022, rate: 44_100)
        let lease = try CaptureClockLease(devices: [a, b], preferredRate: 48_000)
        b.connected = false
        #expect(!lease.isAvailable())
        #expect(lease.close()?.contains(b.name) == true)
        #expect(b.writes == [48_000])
        #expect(lease.close() == nil)
    }

    @Test func anotherClientsRateChangeWinsAndConcurrentTakesAreExcluded() throws {
        let a = Clock(1031, rate: 48_000), b = Clock(1032, rate: 44_100)
        let lease = try CaptureClockLease(devices: [a, b], preferredRate: 48_000)
        #expect(throws: TimelineFailure.self) {
            try CaptureClockLease(devices: [b], preferredRate: 48_000)
        }
        b.sampleRate = 96_000
        #expect(!lease.isAvailable())
        #expect(lease.close() == nil)
        #expect(b.sampleRate == 96_000 && b.writes == [48_000])
    }
}
