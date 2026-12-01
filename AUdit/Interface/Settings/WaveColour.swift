import SwiftUI

enum WaveColour: String, CaseIterable {
    case jade, blue, amber, monochrome
    // Raw values are stored in preferences and saved layouts. Keep the stored names stable
    // when changing the displayed title or color.
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .jade: Color(red: 0.41, green: 0.88, blue: 0.72)
        case .blue: Color(red: 0.46, green: 0.76, blue: 1.0)
        case .amber: Color(red: 1.0, green: 0.77, blue: 0.33)
        case .monochrome: .white
        }
    }
}
