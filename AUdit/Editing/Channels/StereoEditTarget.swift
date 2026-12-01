import Foundation

enum StereoEditTarget: String, CaseIterable, Codable, Sendable {
    case both, left, right

    var title: String {
        switch self {
        case .both: "Both Channels"
        case .left: "Left Only"
        case .right: "Right Only"
        }
    }

    var index: Int? {
        switch self {
        // A nil index represents all available channels. A concrete index identifies the zero-based
        // channel the editor should isolate.
        case .both: nil
        case .left: 0
        case .right: 1
        }
    }

    var command: EditorCommand {
        switch self {
        case .both: .allChannels
        case .left: .editLeftChannel
        case .right: .editRightChannel
        }
    }
}
