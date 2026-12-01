import Foundation
import Testing
@testable import AUdit

struct SpeedMeasurementTests {
    @Test(arguments: [44_100.0, 48_000.0, 96_000.0])
    func aSteadyToneReportsItsMeasuredFrequencyAndSignedSpeedError(sampleRate: Double) throws {
        // A steady carrier 15 Hz above the 10 kHz reference implies positive 0.15 percent speed error and
        // essentially no modulation. Use several sample rates to exercise that conversion.
        let samples = tone(carrier: 10_015, sampleRate: sampleRate, duration: 1)
        let live = try SpeedMeasurement.liveFrequency(samples: Array(samples.suffix(Int(sampleRate / 2))),
                                                       sampleRate: sampleRate, referenceFrequency: 10_000)
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: sampleRate,
                                                    referenceFrequency: 10_000, weighting: .unweighted)
        #expect(abs(live - 10_015) < 0.01)
        #expect(abs(measured.frequency - 10_015) < 0.01)
        #expect(abs(measured.speedErrorPercent - 0.15) < 0.0001)
        #expect(measured.rmsPercent < 0.00001)
        #expect(measured.weightedJISPercent == nil)
        #expect(measured.weightedNABPercent == nil)
        #expect(measured.weightedTwoSigmaPercent == nil)
        #expect((measured.readings.first?.time ?? 0) > 0)
        #expect((measured.readings.last?.time ?? 1) < 1)
    }

    @Test func fourHertzModulationUsesUnityWeightingAndTheMeasuredCarrier() throws {
        let samples = tone(carrier: 3_465, sampleRate: 48_000, duration: 12, modulation: 4, depth: 0.001)
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_150, weighting: .standard)
        #expect(abs(measured.speedErrorPercent - 10) < 0.002)
        #expect(abs(measured.weightedRMSPercent - 0.1 / sqrt(2.0)) < 0.0008)
        #expect(abs(measured.weightedAveragePercent - 0.1 / sqrt(2.0)) < 0.0008)
        #expect(abs(measured.weightedQuasiPeakPercent - 0.1) < 0.002)
        #expect(abs((try #require(measured.weightedTwoSigmaPercent)) - 0.1) < 0.001)
        // The VU needle retains some 8 Hz ripple on a full-wave-rectified 4 Hz sine.
        #expect(abs((try #require(measured.weightedNABPercent)) - 0.07403) < 0.0008)
        #expect(abs((try #require(measured.weightedJISPercent)) - 0.1 / sqrt(2.0)) < 0.0008)
    }

    @Test func twoSigmaRetainsRepeatedLargerSpeedExcursions() throws {
        let low = tone(carrier: 3_150, sampleRate: 48_000, duration: 2, modulation: 4, depth: 0.001)
        let high = tone(carrier: 3_150, sampleRate: 48_000, duration: 2, modulation: 4, depth: 0.004)
        let samples = low + high + low + high + low
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_150, weighting: .standard)
        #expect(abs((try #require(measured.weightedTwoSigmaPercent)) - 0.4) < 0.013)
    }

    @Test func twoSigmaRejectsAnIsolatedSpeedExcursionThatChangesThePeak() throws {
        var samples = tone(carrier: 3_150, sampleRate: 48_000, duration: 40, modulation: 4, depth: 0.001)
        let excursion = tone(carrier: 3_150, sampleRate: 48_000, duration: 0.25, modulation: 4, depth: 0.008)
        samples.replaceSubrange(384_000..<(384_000 + excursion.count), with: excursion)
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_150, weighting: .standard)
        #expect(measured.weightedQuasiPeakPercent > 0.4)
        #expect(abs((try #require(measured.weightedTwoSigmaPercent)) - 0.1) < 0.015)
    }

    @Test(arguments: [(40.0, -10.4), (100.0, -17.3), (200.0, -23.0)])
    func weightedFlutterMatchesPublishedResponseWithoutAnEdgePeak(rate: Double, decibels: Double) throws {
        let samples = tone(carrier: 3_150, sampleRate: 48_000, duration: 4, modulation: rate, depth: 0.001)
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_150, weighting: .standard)
        let expectedPeak = 0.1 * pow(10, decibels / 20)
        #expect(abs(measured.weightedRMSPercent / (expectedPeak / sqrt(2.0)) - 1) < 0.025)
        #expect(abs(measured.weightedPeakPercent / expectedPeak - 1) < 0.07)
        #expect(measured.flutterRMSPercent > measured.wowRMSPercent * 20)
    }

    @Test func wowWeightingRetainsThePlatterRotationRate() throws {
        let samples = tone(carrier: 3_000, sampleRate: 48_000, duration: 10, modulation: 33.333333333 / 60, depth: 0.001)
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_000, weighting: .wow)
        #expect(abs(measured.weightedRMSPercent - 0.1 / sqrt(2.0)) < 0.002)
        #expect(measured.weightedRMSPercent == measured.wowRMSPercent)
        #expect(measured.flutterRMSPercent < 0.0001)
    }

    @Test func aSustainedDropoutInvalidatesTheCapture() {
        var samples = tone(carrier: 3_150, sampleRate: 48_000, duration: 3)
        samples.replaceSubrange(96_000..<100_800, with: repeatElement(0, count: 4_800))
        #expect(throws: SpeedMeasurement.Failure.interruptedTone) {
            try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                         referenceFrequency: 3_150, weighting: .standard)
        }
    }

    @Test func anUnrelatedLouderToneInvalidatesTheReferenceHarmonic() {
        let wanted = tone(carrier: 3_000, sampleRate: 48_000, duration: 1, amplitude: 0.05)
        let other = tone(carrier: 1_000, sampleRate: 48_000, duration: 1, amplitude: 0.5)
        let samples = zip(wanted, other).map(+)
        #expect(throws: SpeedMeasurement.Failure.noTone) {
            try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                         referenceFrequency: 3_000, weighting: .standard)
        }
    }

    @Test func clippingIsReportedOnAnOtherwiseTrackableTone() throws {
        let samples = tone(carrier: 3_150, sampleRate: 48_000, duration: 1, amplitude: 1.1).map { max(-1, min(1, $0)) }
        let measured = try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                                    referenceFrequency: 3_150, weighting: .standard)
        #expect(measured.clippedSampleCount > 0)
        #expect(abs(measured.frequency - 3_150) < 0.01)
    }

    @Test func referenceTooCloseToNyquistIsRejected() {
        let samples = tone(carrier: 3_150, sampleRate: 48_000, duration: 1)
        #expect(throws: SpeedMeasurement.Failure.invalidReference) {
            try SpeedMeasurement.analyze(samples: samples, sampleRate: 48_000,
                                         referenceFrequency: 24_000, weighting: .standard)
        }
    }

    private func tone(carrier: Double, sampleRate: Double, duration: Double, modulation: Double = 0,
                      depth: Double = 0, amplitude: Double = 0.5) -> [Float] {
        (0..<Int(sampleRate * duration)).map { frame in
            let time = Double(frame) / sampleRate
            let phaseModulation = modulation > 0 ? carrier * depth / modulation * sin(2 * .pi * modulation * time) : 0
            return Float(amplitude * sin(2 * .pi * carrier * time + phaseModulation))
        }
    }
}
