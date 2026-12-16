import Foundation

/// Store a navigation destination with each diagnostic. Neither search
/// nor routing needs to parse the wording of a translated message.
enum ExportCorrection: String, CaseIterable, Sendable {
    case rate = "Sample Rate"
    case channels = "Channels"
    case clock = "Broadcast WAV Clock"
    case markers = "Include Markers"
    case peak = "True Peak Limit"
    case loudness = "Loudness Target"
    case range = "Time Range"
    case location = "Output Directory"
    case names = "Conflicting Names"
    case metadata = "Metadata Rules"
    case format = "Output Formats"

    var field: String {
        switch self {
        case .rate: "encoder.sampleRate"
        case .channels: "encoder.channels"
        case .clock: "encoder.broadcastClock"
        case .markers: "encoder.includeCues"
        case .peak: "export.delivery.peak"
        case .loudness: "export.delivery.loudness"
        case .range: "export.timeRange"
        case .location: "export.chooseFolder"
        case .names: "export.conflicts"
        case .metadata: "export.delivery.metadata"
        case .format: "export.formats"
        }
    }
}
