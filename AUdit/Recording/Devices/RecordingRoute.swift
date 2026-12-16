import Foundation

enum CaptureSource: Hashable, Codable, Sendable {
    case device(String)
    case role(UUID)
    case application(String)
    case system
}

struct RecordingRoute: Codable, Hashable, Sendable {
    var source: CaptureSource
    // Store a zero-based offset relative to the chosen source. The capture session adds that
    // source's aggregate offset when assembling a take.
    var firstChannel: Int
    var channels: Int
}

struct InputChoice: Identifiable, Hashable, Sendable {
    var id: CaptureSource
    var name: String
    var channels: Int
    var rate: Double?
    var buffer: UInt32?
    var latency: UInt32?
}
