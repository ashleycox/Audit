import Foundation

enum SpeedReference: String, CaseIterable, Identifiable {
    case oneKHz = "1 kHz"
    case threeKHz = "3 kHz"
    case threePointOneFiveKHz = "3.15 kHz"
    case sixKHz = "6 kHz"
    case tenKHz = "10 kHz"
    case custom = "Custom"

    var id: Self { self }
    var hertz: Double? {
        switch self {
        case .oneKHz: 1_000
        case .threeKHz: 3_000
        case .threePointOneFiveKHz: 3_150
        case .sixKHz: 6_000
        case .tenKHz: 10_000
        case .custom: nil
        }
    }
}

enum SpeedDetector: String, CaseIterable, Identifiable, Sendable {
    case rms = "RMS"
    case peak = "Peak"
    case peakToPeak = "Peak-to-peak"
    case quasiPeak = "IEC / DIN / CCIR quasi-peak"
    case twoSigma = "AES6 / IEC 2-sigma"
    case nab = "NAB average-responding RMS"
    case jis = "JIS square-law RMS"

    var id: Self { self }
    var reference: SpeedReference? {
        switch self {
        case .rms, .peak, .peakToPeak: nil
        case .quasiPeak, .twoSigma: .threePointOneFiveKHz
        case .nab, .jis: .threeKHz
        }
    }

    // Each detector needs a minimum observation interval for its measurement. The tool uses these
    // values to validate the capture duration.
    var minimumDuration: Double {
        switch self {
        case .nab: 10
        case .twoSigma: 5
        case .jis: 2
        default: 1
        }
    }

    func reading(_ result: SpeedMeasurement.Result) -> Double? {
        switch self {
        case .rms: result.weightedRMSPercent
        case .peak: result.weightedPeakPercent
        case .peakToPeak: result.weightedPeakToPeakPercent
        case .quasiPeak: result.weightedQuasiPeakPercent
        case .twoSigma: result.weightedTwoSigmaPercent
        case .nab: result.weightedNABPercent
        case .jis: result.weightedJISPercent
        }
    }

    func usesSuggestedSettings(referenceFrequency: Double, weighting: SpeedMeasurement.Weighting) -> Bool {
        reference?.hertz == referenceFrequency && (weighting == .standard || (self == .nab && weighting == .unweighted))
    }
}

extension SpeedMeasurement.Weighting {
    var title: String {
        switch self {
        case .standard: "Standard 4 Hz weighting"
        case .unweighted: "Unweighted"
        case .wow: "Wow only"
        case .flutter: "Flutter only"
        }
    }
}

enum SpeedReportFormat: String, CaseIterable, Identifiable {
    case html = "HTML"
    case csv = "CSV"

    var id: Self { self }
}
