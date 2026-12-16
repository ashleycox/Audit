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

    /// Device presence is checked on the recording Mac. A missing interface
    /// must retain its identity, but the stored channel span must be safe.
    var validConfiguration: Bool {
        guard (1...2).contains(channels), firstChannel >= 0, firstChannel <= Int.max - channels else { return false }
        switch source {
        case .device(let id), .application(let id):
            return !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && id.rangeOfCharacter(from: .controlCharacters) == nil
        case .system, .role: return true
        }
    }
}

struct InputChoice: Identifiable, Hashable, Sendable {
    var id: CaptureSource
    var name: String
    var channels: Int
    var rate: Double?
    var buffer: UInt32?
    var latency: UInt32?
}
