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

    /// Project tracks can use wider spans than the waveform recorder. Validate
    /// against this input without adding possibly corrupt channel offsets.
    func isAvailable(in input: InputChoice) -> Bool {
        input.id == source && firstChannel >= 0 && channels > 0 &&
            channels <= input.channels && firstChannel <= input.channels - channels
    }

    /// Device presence is checked on the recording Mac. A missing interface
    /// must retain its identity, but the stored channel span must be safe.
    var validConfiguration: Bool {
        (1...2).contains(channels) && firstChannel >= 0 && firstChannel <= Int.max - channels && validSource
    }

    /// A project take stores the entire span in the capture file, even
    /// on a stereo mix strip. Match the recorder's 256-channel limit.
    var validProjectConfiguration: Bool {
        (1...256).contains(channels) && firstChannel >= 0 && firstChannel <= 256 - channels && validSource
    }

    private var validSource: Bool {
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
